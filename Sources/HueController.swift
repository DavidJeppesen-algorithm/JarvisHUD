import Foundation

enum HueSettings {
    private static let defaults = UserDefaults.standard

    static var bridgeIP: String {
        get { defaults.string(forKey: "hue_bridge_ip") ?? "" }
        set { defaults.set(newValue, forKey: "hue_bridge_ip") }
    }

    static var appKey: String {
        get { defaults.string(forKey: "hue_app_key") ?? "" }
        set { defaults.set(newValue, forKey: "hue_app_key") }
    }

    static var isConfigured: Bool {
        !bridgeIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct HueRoom: Identifiable, Hashable {
    let id: String
    let name: String
    let groupedLightID: String
    var isOn: Bool
    var brightness: Double
}

struct HueScene: Identifiable, Hashable {
    let id: String
    let name: String
    let roomID: String
}

final class InsecureHueSessionDelegate: NSObject, URLSessionDelegate {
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

    private enum ExecuteAction {
        case turnOn
        case turnOff
        case brighten
        case dim
    }

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10.0
        config.timeoutIntervalForResource = 12.0
        return URLSession(configuration: config, delegate: InsecureHueSessionDelegate(), delegateQueue: nil)
    }()

    func execute(command: String) async -> String? {
        let lower = command.lowercased()
        let mentionsLights = lower.contains("light") || lower.contains("lights")
            || lower.contains("lamp") || lower.contains("hue")
            || lower.contains("lys") || lower.contains("lyset") || lower.contains("lampe")
        guard mentionsLights else { return nil }

        let action: ExecuteAction
        if lower.contains("turn off") || lower.contains("switch off")
            || lower.contains("lights off") || lower.contains("sluk") {
            action = .turnOff
        } else if lower.contains("turn on") || lower.contains("switch on")
            || lower.contains("lights on") || lower.contains("tænd") {
            action = .turnOn
        } else if lower.contains("dim") || lower.contains("lower") || lower.contains("darker")
            || lower.contains("dæmp") || lower.contains("skru ned") {
            action = .dim
        } else if lower.contains("brighter") || lower.contains("brighten") || lower.contains("higher")
            || lower.contains("skru op") || lower.contains("lysere") {
            action = .brighten
        } else {
            return nil
        }

        guard HueSettings.isConfigured else {
            return "Please configure your Hue Bridge IP and App Key first."
        }

        do {
            let rooms = try await fetchRooms()
            guard let room = rooms.first(where: { lower.contains($0.name.lowercased()) }) ?? rooms.first else {
                return "I couldn't find any Hue rooms."
            }

            switch action {
            case .turnOff:
                let updated = try await setPower(room: room, on: false)
                return "Turned off the lights in \(updated.name)."
            case .turnOn:
                let updated = try await setPower(room: room, on: true)
                return "Turned on the lights in \(updated.name)."
            case .dim:
                let updated = try await adjustBrightness(room: room, delta: -15)
                return "Dimmed \(updated.name) to \(Int(round(updated.brightness))) percent."
            case .brighten:
                let updated = try await adjustBrightness(room: room, delta: 15)
                return "Brightened \(updated.name) to \(Int(round(updated.brightness))) percent."
            }
        } catch {
            return "Hue error: \(error.localizedDescription)"
        }
    }

    private func makeRequest(path: String, method: String = "GET", body: [String: Any]? = nil) throws -> URLRequest {
        let ip = HueSettings.bridgeIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = HueSettings.appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ip.isEmpty, !key.isEmpty else {
            throw NSError(domain: "HueError", code: -1, userInfo: [NSLocalizedDescriptionKey: "Hue Bridge IP or App Key is missing."])
        }
        guard let url = URL(string: "https://\(ip)\(path)") else {
            throw NSError(domain: "HueError", code: -2, userInfo: [NSLocalizedDescriptionKey: "Invalid Hue Bridge URL."])
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 10.0
        request.setValue(key, forHTTPHeaderField: "hue-application-key")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    func fetchRooms() async throws -> [HueRoom] {
        let roomsReq = try makeRequest(path: "/clip/v2/resource/room")
        let (roomsData, roomsResp) = try await session.data(for: roomsReq)
        guard let http = roomsResp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "HueError", code: -3, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch Hue rooms."])
        }

        let groupedReq = try makeRequest(path: "/clip/v2/resource/grouped_light")
        let (groupedData, groupedResp) = try await session.data(for: groupedReq)
        guard let gHttp = groupedResp as? HTTPURLResponse, (200..<300).contains(gHttp.statusCode) else {
            throw NSError(domain: "HueError", code: -4, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch Hue grouped lights."])
        }

        var groupedStates: [String: (isOn: Bool, brightness: Double)] = [:]
        if let gJson = try JSONSerialization.jsonObject(with: groupedData) as? [String: Any],
           let gItems = gJson["data"] as? [[String: Any]] {
            for item in gItems {
                guard let id = item["id"] as? String else { continue }
                let onDict = item["on"] as? [String: Any]
                let isOn = (onDict?["on"] as? Bool) ?? false
                let dimmingDict = item["dimming"] as? [String: Any]
                let brightness = (dimmingDict?["brightness"] as? Double) ?? (isOn ? 100.0 : 0.0)
                groupedStates[id] = (isOn, brightness)
            }
        }

        guard let rJson = try JSONSerialization.jsonObject(with: roomsData) as? [String: Any],
              let rItems = rJson["data"] as? [[String: Any]] else {
            return []
        }

        var rooms: [HueRoom] = []
        for item in rItems {
            guard let id = item["id"] as? String,
                  let metadata = item["metadata"] as? [String: Any],
                  let name = (metadata["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let services = item["services"] as? [[String: Any]],
                  let groupedService = services.first(where: { ($0["rtype"] as? String) == "grouped_light" }),
                  let groupedLightID = groupedService["rid"] as? String else {
                continue
            }

            let state = groupedStates[groupedLightID] ?? (false, 0.0)
            rooms.append(
                HueRoom(
                    id: id,
                    name: name,
                    groupedLightID: groupedLightID,
                    isOn: state.isOn,
                    brightness: state.brightness
                )
            )
        }

        return rooms.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func setPower(room: HueRoom, on: Bool) async throws -> HueRoom {
        let req = try makeRequest(
            path: "/clip/v2/resource/grouped_light/\(room.groupedLightID)",
            method: "PUT",
            body: ["on": ["on": on]]
        )
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "HueError", code: -5, userInfo: [NSLocalizedDescriptionKey: "Failed to set power for \(room.name)."])
        }
        var updated = room
        updated.isOn = on
        return updated
    }

    func adjustBrightness(room: HueRoom, delta: Double) async throws -> HueRoom {
        let next = min(100.0, max(1.0, room.brightness + delta))
        let req = try makeRequest(
            path: "/clip/v2/resource/grouped_light/\(room.groupedLightID)",
            method: "PUT",
            body: [
                "on": ["on": true],
                "dimming": ["brightness": next]
            ]
        )
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "HueError", code: -6, userInfo: [NSLocalizedDescriptionKey: "Failed to adjust brightness for \(room.name)."])
        }
        var updated = room
        updated.isOn = true
        updated.brightness = next
        return updated
    }

    func fetchScenes() async throws -> [HueScene] {
        guard HueSettings.isConfigured else { return [] }
        let req = try makeRequest(path: "/clip/v2/resource/scene")
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return []
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            return []
        }

        var result: [HueScene] = []
        for item in items {
            guard let id = item["id"] as? String,
                  let metadata = item["metadata"] as? [String: Any],
                  let name = (metadata["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let group = item["group"] as? [String: Any],
                  let roomID = group["rid"] as? String else {
                continue
            }
            result.append(HueScene(id: id, name: name, roomID: roomID))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func activateScene(_ scene: HueScene) async throws {
        guard HueSettings.isConfigured else { return }
        let req = try makeRequest(
            path: "/clip/v2/resource/scene/\(scene.id)",
            method: "PUT",
            body: ["recall": ["action": "active"]]
        )
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "HueSceneError", code: -7, userInfo: [NSLocalizedDescriptionKey: "Failed to recall scene \(scene.name)."])
        }
    }
}
