import Foundation
import CryptoKit
import Security

struct HueResource {
    let id: String
    let name: String
    let type: String
    let services: [[String: String]]
}

final class HueController {
    static let shared = HueController()

    private let defaults = UserDefaults.standard

    var bridgeIP: String {
        get { defaults.string(forKey: "hue_bridge_ip") ?? "" }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if defaults.string(forKey: "hue_bridge_ip") != value {
                defaults.removeObject(forKey: "hue_bridge_certificate_sha256")
            }
            defaults.set(value, forKey: "hue_bridge_ip")
        }
    }

    var applicationKey: String {
        get { defaults.string(forKey: "hue_application_key") ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "hue_application_key") }
    }

    func normalize(_ text: String) -> String {
        String(
            text.lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
                .map { ($0.isLetter || $0.isNumber || $0.isWhitespace) ? $0 : " " }
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        )
    }

    func execute(command: String) async -> String? {
        let normalized = normalize(command)
        let action = lightAction(in: normalized)
        let requestedScene = sceneRequest(in: normalized)
        guard action != nil || requestedScene != nil else { return nil }

        guard !bridgeIP.isEmpty, !applicationKey.isEmpty else {
            return "Philips Hue isn't configured. Set the Hue bridge IP and application key in UserDefaults, sir."
        }

        do {
            if let requestedScene {
                return try await activateScene(named: requestedScene)
            }

            guard let action else { return nil }
            let resources = try await fetchResources()
            guard let target = findTarget(in: resources, command: normalized) else {
                return "I couldn't find a matching Hue light or room, sir."
            }
            try await update(target: target, action: action)
            return "\(action.confirmation) \(target.name), sir."
        } catch {
            return "Philips Hue couldn't complete that request: \(error.localizedDescription), sir."
        }
    }

    private struct LightAction {
        let payload: [String: Any]
        let confirmation: String
    }

    private func lightAction(in command: String) -> LightAction? {
        if command.contains("turn off") || command.contains("switch off") || command.contains("lights off")
            || command.contains("lamp off") {
            return LightAction(payload: ["on": ["on": false]], confirmation: "Turned off")
        }
        if command.contains("turn on") || command.contains("switch on") || command.contains("lights on")
            || command.contains("lamp on") {
            return LightAction(payload: ["on": ["on": true]], confirmation: "Turned on")
        }
        if let match = command.range(
            of: #"(?:brightness|bright|dim)(?:\s+to)?\s+(\d{1,3})|(\d{1,3})\s*(?:percent|%)?\s*(?:brightness|bright)"#,
            options: .regularExpression
        ) {
            let value = Int(command[match].split(whereSeparator: { !$0.isNumber }).last ?? "50") ?? 50
            let brightness = max(1, min(100, value))
            return LightAction(payload: ["dimming": ["brightness": brightness]], confirmation: "Set brightness to \(brightness) percent for")
        }
        if command.contains("brighten") || command.contains("make it brighter") {
            return LightAction(payload: ["dimming": ["brightness_delta": 20]], confirmation: "Brightened")
        }
        if command.contains("dim") || command.contains("make it darker") {
            return LightAction(payload: ["dimming": ["brightness_delta": -20]], confirmation: "Dimmed")
        }
        if let color = colorValue(in: command) {
            return LightAction(payload: ["color": ["xy": color.xy]], confirmation: "Changed the color to \(color.name) for")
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

    private func colorValue(in command: String) -> (name: String, xy: [String: Double])? {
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
            return (name, ["x": x, "y": y])
        }
        return nil
    }

    private func fetchResources() async throws -> [HueResource] {
        async let rooms = fetchCollection("room")
        async let groupedLights = fetchCollection("grouped_light")
        async let lights = fetchCollection("light")
        let roomResources = try await rooms
        let groupResources = try await groupedLights
        let lightResources = try await lights
        return roomResources + groupResources + lightResources
    }

    private func fetchCollection(_ type: String) async throws -> [HueResource] {
        let json = try await request(path: "/clip/v2/resource/\(type)", method: "GET", payload: nil)
        guard let data = json["data"] as? [[String: Any]] else {
            throw HueError.invalidResponse
        }
        return data.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let metadata = item["metadata"] as? [String: Any]
            let name = (metadata?["name"] as? String) ?? (item["name"] as? String) ?? type
            let services = (item["services"] as? [[String: String]]) ?? []
            return HueResource(id: id, name: name, type: type, services: services)
        }
    }

    private func findTarget(in resources: [HueResource], command: String) -> HueResource? {
        let rooms = resources.filter { $0.type == "room" }
        for room in rooms.sorted(by: { $0.name.count > $1.name.count }) where command.contains(normalize(room.name)) {
            if let groupedID = room.services.first(where: { $0["rtype"] == "grouped_light" })?["rid"],
               let group = resources.first(where: { $0.id == groupedID }) {
                return group
            }
            return room
        }

        let namedLights = resources.filter { $0.type == "light" }
        if let light = namedLights.sorted(by: { $0.name.count > $1.name.count })
            .first(where: { command.contains(normalize($0.name)) }) {
            return light
        }
        if let group = resources.first(where: { $0.type == "grouped_light" }) {
            return group
        }
        return nil
    }

    private func update(target: HueResource, action: LightAction) async throws {
        guard target.type != "room" else { throw HueError.invalidResponse }
        _ = try await request(path: "/clip/v2/resource/\(target.type)/\(target.id)", method: "PUT", payload: action.payload)
    }

    private func activateScene(named name: String) async throws -> String {
        let allScenes = try await fetchCollection("scene")
        let scenes = allScenes.filter { $0.name.localizedCaseInsensitiveContains(name) }
        guard let scene = scenes.first else { return "I couldn't find the Hue scene “\(name)”, sir." }
        _ = try await request(
            path: "/clip/v2/resource/scene/\(scene.id)/recall",
            method: "PUT",
            payload: ["recall": ["action": "active"]]
        )
        return "Activated the \(scene.name) Hue scene, sir."
    }

    private func request(path: String, method: String, payload: [String: Any]?) async throws -> [String: Any] {
        let host = bridgeIP.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "https://\(host)\(path)") else { throw HueError.invalidBridge }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 5
        request.setValue(applicationKey, forHTTPHeaderField: "hue-application-key")
        if let payload {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        }

        let session = URLSession(
            configuration: .ephemeral,
            delegate: HueSessionDelegate(bridgeHost: host, defaults: defaults),
            delegateQueue: nil
        )
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw HueError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            let details = String(data: data, encoding: .utf8) ?? ""
            throw HueError.http(response.statusCode, details)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HueError.invalidResponse
        }
        if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty {
            let descriptions = errors.compactMap { ($0["description"] as? [String: Any])?["description"] as? String }
            throw HueError.api(descriptions.joined(separator: "; "))
        }
        return json
    }
}

private final class HueSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    private let bridgeHost: String
    private let defaults: UserDefaults

    init(bridgeHost: String, defaults: UserDefaults) {
        self.bridgeHost = bridgeHost
        self.defaults = defaults
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host.caseInsensitiveCompare(bridgeHost) == .orderedSame,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if SecTrustEvaluateWithError(trust, nil) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        guard SecTrustGetCertificateCount(trust) == 1,
              let certificate = SecTrustGetCertificateAtIndex(trust, 0) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
            .map { String(format: "%02x", $0) }
            .joined()
        let pinnedFingerprint = defaults.string(forKey: "hue_bridge_certificate_sha256")
        if let pinnedFingerprint {
            guard pinnedFingerprint == fingerprint else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
        } else {
            defaults.set(fingerprint, forKey: "hue_bridge_certificate_sha256")
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard request.url?.host?.caseInsensitiveCompare(bridgeHost) == .orderedSame,
              request.url?.scheme == "https" else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private enum HueError: LocalizedError {
    case invalidBridge
    case invalidResponse
    case http(Int, String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .invalidBridge:
            return "the bridge address is invalid"
        case .invalidResponse:
            return "the bridge returned an invalid response"
        case let .http(status, details):
            return "the bridge returned HTTP \(status)\(details.isEmpty ? "" : ": \(details)")"
        case let .api(details):
            return details.isEmpty ? "the bridge rejected the request" : details
        }
    }
}
