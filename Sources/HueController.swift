import Foundation

enum HueSettings {
    private static let defaults = UserDefaults.standard

    static var bridgeIP: String {
        get { (defaults.string(forKey: "hue_bridge_ip") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "hue_bridge_ip") }
    }

    static var appKey: String {
        get { (defaults.string(forKey: "hue_app_key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "hue_app_key") }
    }

    static var isConfigured: Bool {
        !bridgeIP.isEmpty && !appKey.isEmpty
    }
}

struct HueRoom: Identifiable, Equatable {
    let id: String
    let name: String
    let groupedLightID: String
    var isOn: Bool
    var brightness: Double // 0...100
}

private struct HueRoomsResponse: Decodable {
    let data: [HueRoomResource]
}

private struct HueRoomResource: Decodable {
    let id: String
    let metadata: HueMetadata
    let children: [HueResourceRef]?
    let services: [HueResourceRef]?
}

private struct HueMetadata: Decodable {
    let name: String
}

private struct HueResourceRef: Decodable {
    let rid: String
    let rtype: String
}

private struct HueGroupedLightsResponse: Decodable {
    let data: [HueGroupedLightResource]
}

private struct HueGroupedLightResource: Decodable {
    let id: String
    let on: HueOnState?
    let dimming: HueDimmingState?
}

private struct HueOnState: Decodable {
    let on: Bool
}

private struct HueDimmingState: Decodable {
    let brightness: Double?
}

private final class HueInsecureSessionDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

final class HueController {
    static let shared = HueController()

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 4.0
        return URLSession(configuration: config, delegate: HueInsecureSessionDelegate(), delegateQueue: nil)
    }()

    func fetchRooms() async throws -> [HueRoom] {
        guard HueSettings.isConfigured else {
            throw NSError(domain: "HueController", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Set Hue Bridge IP and App Key in Settings first."
            ])
        }

        let roomsData = try await request(path: "/clip/v2/resource/room", method: "GET", body: nil)
        let roomsDecoded = try JSONDecoder().decode(HueRoomsResponse.self, from: roomsData)

        let lightsData = try await request(path: "/clip/v2/resource/grouped_light", method: "GET", body: nil)
        let lightsDecoded = try JSONDecoder().decode(HueGroupedLightsResponse.self, from: lightsData)
        let lightMap = Dictionary(uniqueKeysWithValues: lightsDecoded.data.map { ($0.id, $0) })

        var result: [HueRoom] = []
        for room in roomsDecoded.data {
            let refs = (room.services ?? []) + (room.children ?? [])
            guard let groupedRef = refs.first(where: { $0.rtype == "grouped_light" }) else { continue }
            let light = lightMap[groupedRef.rid]
            let isOn = light?.on?.on ?? false
            let brightness = light?.dimming?.brightness ?? (isOn ? 100.0 : 0.0)
            result.append(
                HueRoom(
                    id: room.id,
                    name: room.metadata.name,
                    groupedLightID: groupedRef.rid,
                    isOn: isOn,
                    brightness: brightness
                )
            )
        }

        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setPower(room: HueRoom, on: Bool) async throws -> HueRoom {
        let payload: [String: Any] = [
            "on": ["on": on]
        ]
        _ = try await request(path: "/clip/v2/resource/grouped_light/\(room.groupedLightID)", method: "PUT", body: payload)
        var updated = room
        updated.isOn = on
        if on && updated.brightness <= 1 {
            updated.brightness = 100
        }
        return updated
    }

    func adjustBrightness(room: HueRoom, delta: Double) async throws -> HueRoom {
        let baseBrightness = room.isOn ? room.brightness : (delta > 0 ? 25.0 : 50.0)
        let target = max(1.0, min(100.0, baseBrightness + delta))
        let payload: [String: Any] = [
            "on": ["on": true],
            "dimming": ["brightness": target]
        ]
        _ = try await request(path: "/clip/v2/resource/grouped_light/\(room.groupedLightID)", method: "PUT", body: payload)
        var updated = room
        updated.isOn = true
        updated.brightness = target
        return updated
    }

    private func request(path: String, method: String, body: [String: Any]?) async throws -> Data {
        let ip = HueSettings.bridgeIP
        guard let url = URL(string: "https://\(ip)\(path)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(HueSettings.appKey, forHTTPHeaderField: "hue-application-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
