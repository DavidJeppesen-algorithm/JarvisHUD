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

private struct HueScenesResponse: Decodable {
    let data: [HueSceneResource]
}

private struct HueSceneResource: Decodable {
    let id: String
    let metadata: HueMetadata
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
        return try await setBrightness(room: room, brightness: target)
    }

    func execute(command: String) async -> String? {
        let normalized = normalize(command)
        let action = lightAction(in: normalized)
        let requestedScene = sceneRequest(in: normalized)
        guard action != nil || requestedScene != nil else { return nil }

        guard HueSettings.isConfigured else {
            return "Philips Hue isn't configured. Set the Hue bridge IP and application key in Settings first."
        }

        do {
            if let requestedScene {
                return try await activateScene(named: requestedScene)
            }
            guard let action else { return nil }

            let rooms = try await fetchRooms()
            guard let room = findTarget(in: rooms, command: normalized) else {
                return "I couldn't find a matching Hue light or room, sir."
            }

            switch action {
            case .power(let on):
                _ = try await setPower(room: room, on: on)
            case .brightness(let value):
                _ = try await setBrightness(room: room, brightness: value)
            case .brightnessDelta(let delta):
                _ = try await adjustBrightness(room: room, delta: delta)
            case .color(let name, let x, let y):
                _ = try await setColor(room: room, name: name, x: x, y: y)
            }

            return "\(action.confirmation) \(room.name), sir."
        } catch {
            return "Philips Hue couldn't complete that request: \(error.localizedDescription), sir."
        }
    }

    private enum HueLightAction {
        case power(Bool)
        case brightness(Double)
        case brightnessDelta(Double)
        case color(String, Double, Double)

        var confirmation: String {
            switch self {
            case .power(let on):
                return on ? "Turned on" : "Turned off"
            case .brightness(let value):
                return "Set brightness to \(Int(value)) percent for"
            case .brightnessDelta(let delta):
                return delta > 0 ? "Brightened" : "Dimmed"
            case .color(let name, _, _):
                return "Changed the color to \(name) for"
            }
        }
    }

    private func normalize(_ text: String) -> String {
        String(
            text.lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
                .map { ($0.isLetter || $0.isNumber || $0.isWhitespace) ? $0 : " " }
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        )
    }

    private func lightAction(in command: String) -> HueLightAction? {
        if command.contains("turn off") || command.contains("switch off") || command.contains("lights off")
            || command.contains("lamp off") {
            return .power(false)
        }
        if command.contains("turn on") || command.contains("switch on") || command.contains("lights on")
            || command.contains("lamp on") {
            return .power(true)
        }
        if let match = command.range(
            of: #"(?:brightness|bright|dim)(?:\s+to)?\s+(\d{1,3})|(\d{1,3})\s*(?:percent|%)?\s*(?:brightness|bright)"#,
            options: .regularExpression
        ) {
            let value = Int(command[match].split(whereSeparator: { !$0.isNumber }).last ?? "50") ?? 50
            return .brightness(Double(max(1, min(100, value))))
        }
        if command.contains("brighten") || command.contains("make it brighter") {
            return .brightnessDelta(20)
        }
        if command.contains("dim") || command.contains("make it darker") {
            return .brightnessDelta(-20)
        }
        if let color = colorValue(in: command) {
            return .color(color.name, color.x, color.y)
        }
        return nil
    }

    private func sceneRequest(in command: String) -> String? {
        guard command.contains("scene") else { return nil }
        let ignoredWords: Set<String> = ["please", "activate", "set", "start", "recall", "scene", "the", "lights", "light"]
        let cleaned = command.split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !ignoredWords.contains($0) }
            .joined(separator: " ")
        return cleaned.isEmpty ? nil : cleaned
    }

    private func colorValue(in command: String) -> (name: String, x: Double, y: Double)? {
        let colors: [(String, [String], Double, Double)] = [
            ("red", ["red"], 0.675, 0.322),
            ("orange", ["orange"], 0.611, 0.375),
            ("yellow", ["yellow", "warm white"], 0.443, 0.515),
            ("green", ["green"], 0.409, 0.518),
            ("cyan", ["cyan", "turquoise", "teal"], 0.17, 0.34),
            ("blue", ["blue"], 0.167, 0.04),
            ("purple", ["purple", "violet"], 0.272, 0.109),
            ("pink", ["pink"], 0.382, 0.16),
            ("white", ["white", "cool white"], 0.3227, 0.329)
        ]
        for (name, aliases, x, y) in colors where aliases.contains(where: { command.contains($0) }) {
            return (name, x, y)
        }
        return nil
    }

    private func findTarget(in rooms: [HueRoom], command: String) -> HueRoom? {
        if let room = rooms.sorted(by: { $0.name.count > $1.name.count })
            .first(where: { command.contains(normalize($0.name)) }) {
            return room
        }
        return rooms.first
    }

    private func setBrightness(room: HueRoom, brightness: Double) async throws -> HueRoom {
        let target = max(1.0, min(100.0, brightness))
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

    private func setColor(room: HueRoom, name: String, x: Double, y: Double) async throws -> HueRoom {
        let payload: [String: Any] = [
            "on": ["on": true],
            "color": ["xy": ["x": x, "y": y]]
        ]
        _ = try await request(path: "/clip/v2/resource/grouped_light/\(room.groupedLightID)", method: "PUT", body: payload)
        var updated = room
        updated.isOn = true
        return updated
    }

    private func activateScene(named name: String) async throws -> String {
        let scenesData = try await request(path: "/clip/v2/resource/scene", method: "GET", body: nil)
        let scenesDecoded = try JSONDecoder().decode(HueScenesResponse.self, from: scenesData)
        guard let scene = scenesDecoded.data.first(where: {
            $0.metadata.name.localizedCaseInsensitiveContains(name)
        }) else {
            return "I couldn't find the Hue scene \u{201C}\(name)\u{201D}, sir."
        }
        let payload: [String: Any] = [
            "recall": ["action": "active"]
        ]
        _ = try await request(path: "/clip/v2/resource/scene/\(scene.id)/recall", method: "PUT", body: payload)
        return "Activated the \(scene.metadata.name) Hue scene, sir."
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
