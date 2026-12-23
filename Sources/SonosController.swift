import Foundation

struct SonosZone: Equatable {
    let key: String
    let displayName: String
    let ip: String
}

final class SonosController {
    static let shared = SonosController()

    private let seedIPs: [String] = ["10.0.0.19", "10.0.0.238", "10.0.0.88"]

    private(set) var zones: [SonosZone] = [
        SonosZone(key: "kitchen", displayName: "Kitchen", ip: "10.0.0.19"),
        SonosZone(key: "badevaerelse", displayName: "Badeværelse", ip: "10.0.0.238"),
        SonosZone(key: "gaestetoilet", displayName: "Gæstetoilet", ip: "10.0.0.88")
    ]

    /// Fetches the latest room names and IPs directly from Sonos.
    func refreshZones() async {
        var candidateIPs = Set(seedIPs)
        for z in zones { candidateIPs.insert(z.ip) }

        for ip in candidateIPs {
            if let discovered = try? await fetchZones(from: ip), !discovered.isEmpty {
                self.zones = discovered.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
                return
            }
        }
    }

    private func fetchZones(from ip: String) async throws -> [SonosZone] {
        let service = "urn:schemas-upnp-org:service:ZoneGroupTopology:1"
        let responseXML = try await postSOAP(
            ip: ip,
            path: "/ZoneGroupTopology/Control",
            service: service,
            action: "GetZoneGroupState",
            bodyXML: ""
        )

        guard let start = responseXML.range(of: "<ZoneGroupState>"),
              let end = responseXML.range(of: "</ZoneGroupState>") else {
            return []
        }

        let escapedState = String(responseXML[start.upperBound..<end.lowerBound])
        let stateXML = unescapeXML(escapedState)

        let memberPattern = #"<ZoneGroupMember\b[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: memberPattern) else { return [] }
        let nsRange = NSRange(stateXML.startIndex..., in: stateXML)
        let matches = regex.matches(in: stateXML, range: nsRange)

        var seenIPs = Set<String>()
        var result: [SonosZone] = []

        for match in matches {
            guard let range = Range(match.range, in: stateXML) else { continue }
            let tag = String(stateXML[range])

            // Skip hidden/bonded satellite speakers (stereo pairs, subs, surrounds)
            if attribute("Invisible", in: tag) == "1" { continue }

            guard let zoneName = attribute("ZoneName", in: tag)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !zoneName.isEmpty,
                  let location = attribute("Location", in: tag),
                  let host = URL(string: location)?.host,
                  !seenIPs.contains(host) else {
                continue
            }

            seenIPs.insert(host)
            result.append(SonosZone(key: normalize(zoneName), displayName: zoneName, ip: host))
        }

        return result
    }

    private func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"\b\#(name)="([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let valRange = Range(match.range(at: 1), in: tag) else {
            return nil
        }
        return unescapeXML(String(tag[valRange]))
    }

    private func unescapeXML(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
         .replacingOccurrences(of: "&gt;", with: ">")
         .replacingOccurrences(of: "&quot;", with: "\"")
         .replacingOccurrences(of: "&apos;", with: "'")
         .replacingOccurrences(of: "&amp;", with: "&")
    }

    func normalize(_ text: String) -> String {
        var s = text.lowercased()
        for bad in ["ø", "Ø", "ö", "Ö"] { s = s.replacingOccurrences(of: bad, with: "oe") }
        for bad in ["æ", "Æ", "ä", "Ä"] { s = s.replacingOccurrences(of: bad, with: "ae") }
        for bad in ["å", "Å"] { s = s.replacingOccurrences(of: bad, with: "aa") }
        s = s.folding(options: .diacriticInsensitive, locale: .current)
        let allowed = s.map { ($0.isLetter || $0.isNumber || $0.isWhitespace) ? $0 : " " }
        return String(allowed).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func matchZone(from spoken: String) -> SonosZone? {
        let norm = normalize(spoken)
        let tokens = Set(norm.split(separator: " ").map(String.init))

        // 1. Dynamic match against whatever names are currently in the Sonos app
        for zone in zones {
            let zoneNorm = normalize(zone.displayName)
            if !zoneNorm.isEmpty && (norm.contains(zoneNorm) || zoneNorm.contains(norm)) {
                return zone
            }
            let zoneTokens = Set(zoneNorm.split(separator: " ").map(String.init))
            if !zoneTokens.isEmpty && !tokens.isDisjoint(with: zoneTokens) {
                return zone
            }
        }

        // 2. Fallback Danish/English aliases
        if tokens.contains("kokken") || tokens.contains("kitchen") || tokens.contains("cooking") {
            return zones.first { $0.ip == "10.0.0.19" } ?? zones.first { normalize($0.displayName).contains("kitchen") || normalize($0.displayName).contains("koekken") }
        }
        if tokens.contains("badevaerelse") || tokens.contains("bathroom") || tokens.contains("bath") {
            return zones.first { $0.ip == "10.0.0.238" } ?? zones.first { normalize($0.displayName).contains("bath") || normalize($0.displayName).contains("bade") }
        }
        if tokens.contains("gaestetoilet") || tokens.contains("toilet") || (tokens.contains("guest") && tokens.contains("toilet")) {
            return zones.first { $0.ip == "10.0.0.88" } ?? zones.first { normalize($0.displayName).contains("toilet") }
        }
        return nil
    }

    func execute(action: String, zone: SonosZone, value: Int? = nil) async -> String {
        do {
            switch action {
            case "play", "resume":
                try await sendAVTransport(ip: zone.ip, action: "Play", bodyXML: "<InstanceID>0</InstanceID><Speed>1</Speed>")
                return "Playing music on \(zone.displayName), sir."
            case "pause":
                try await sendAVTransport(ip: zone.ip, action: "Pause", bodyXML: "<InstanceID>0</InstanceID>")
                return "Paused playback on \(zone.displayName), sir."
            case "stop":
                try await sendAVTransport(ip: zone.ip, action: "Stop", bodyXML: "<InstanceID>0</InstanceID>")
                return "Stopped playback on \(zone.displayName), sir."
            case "next":
                try await sendAVTransport(ip: zone.ip, action: "Next", bodyXML: "<InstanceID>0</InstanceID>")
                return "Skipped to the next track on \(zone.displayName), sir."
            case "previous":
                try await sendAVTransport(ip: zone.ip, action: "Previous", bodyXML: "<InstanceID>0</InstanceID>")
                return "Went back to the previous track on \(zone.displayName), sir."
            case "volume_set":
                let lvl = max(0, min(100, value ?? 25))
                try await setVolume(ip: zone.ip, volume: lvl)
                return "\(zone.displayName) volume set to \(lvl) percent, sir."
            case "volume_up", "volume_down":
                let cur = try await getVolume(ip: zone.ip)
                let delta = (action == "volume_up") ? (value ?? 10) : -(value ?? 10)
                let nxt = max(0, min(100, cur + delta))
                try await setVolume(ip: zone.ip, volume: nxt)
                return "\(zone.displayName) volume set to \(nxt) percent, sir."
            case "mute", "unmute":
                try await setMute(ip: zone.ip, muted: action == "mute")
                return "\(zone.displayName) is \(action == "mute" ? "muted" : "unmuted"), sir."
            default:
                return "I don't know how to perform that speaker action, sir."
            }
        } catch {
            return "I found \(zone.displayName), sir, but the speaker action failed: \(error.localizedDescription)."
        }
    }

    private func sendAVTransport(ip: String, action: String, bodyXML: String) async throws {
        let service = "urn:schemas-upnp-org:service:AVTransport:1"
        try await postSOAP(ip: ip, path: "/MediaRenderer/AVTransport/Control", service: service, action: action, bodyXML: bodyXML)
    }

    private func setVolume(ip: String, volume: Int) async throws {
        let service = "urn:schemas-upnp-org:service:RenderingControl:1"
        let body = "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>\(volume)</DesiredVolume>"
        try await postSOAP(ip: ip, path: "/MediaRenderer/RenderingControl/Control", service: service, action: "SetVolume", bodyXML: body)
    }

    private func setMute(ip: String, muted: Bool) async throws {
        let service = "urn:schemas-upnp-org:service:RenderingControl:1"
        let body = "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredMute>\(muted ? 1 : 0)</DesiredMute>"
        try await postSOAP(ip: ip, path: "/MediaRenderer/RenderingControl/Control", service: service, action: "SetMute", bodyXML: body)
    }

    private func getVolume(ip: String) async throws -> Int {
        let service = "urn:schemas-upnp-org:service:RenderingControl:1"
        let body = "<InstanceID>0</InstanceID><Channel>Master</Channel>"
        let xml = try await postSOAP(ip: ip, path: "/MediaRenderer/RenderingControl/Control", service: service, action: "GetVolume", bodyXML: body)
        if let start = xml.range(of: "<CurrentVolume>"), let end = xml.range(of: "</CurrentVolume>"),
           let volume = Int(xml[start.upperBound..<end.lowerBound]) {
            return volume
        }
        throw URLError(.cannotParseResponse)
    }

    @discardableResult
    private func postSOAP(ip: String, path: String, service: String, action: String, bodyXML: String) async throws -> String {
        guard let url = URL(string: "http://\(ip):1400\(path)") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.0
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(service)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action) xmlns:u="\(service)">\(bodyXML)</u:\(action)>
          </s:Body>
        </s:Envelope>
        """
        req.httpBody = envelope.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }
        guard let responseText = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return responseText
    }
}
