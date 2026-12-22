import Foundation

@MainActor
final class JarvisBrain {
    static let shared = JarvisBrain()

    private var pendingSonosAction: String?
    private var pendingSonosValue: Int?
    private var pendingExpires: Date = .distantPast

    func processCommand(_ rawTranscript: String) async -> String {
        let cleaned = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }

        let low = cleaned.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        let sonos = SonosController.shared
        let norm = sonos.normalize(low)

        if let hueReply = await HueController.shared.execute(command: cleaned) {
            return hueReply
        }

        if let action = pendingSonosAction, Date() <= pendingExpires {
            pendingSonosAction = nil
            if let zone = sonos.matchZone(from: norm) {
                return await sonos.execute(action: action, zone: zone, value: pendingSonosValue)
            }
            if ["never mind", "cancel", "stop listening"].contains(norm) {
                return "Alright, sir."
            }
            pendingSonosAction = action
            pendingExpires = Date().addingTimeInterval(12)
            return "I didn't catch which speaker you meant, sir. Try saying the room name, like kitchen speaker."
        }
        pendingSonosAction = nil

        if let (action, value) = parseSonosIntent(norm: norm) {
            if let zone = sonos.matchZone(from: norm) {
                return await sonos.execute(action: action, zone: zone, value: value)
            }
            pendingSonosAction = action
            pendingSonosValue = value
            pendingExpires = Date().addingTimeInterval(12)
            return "Which speaker would you like me to use, sir?"
        }

        if ["hey jarvis", "hi jarvis", "jarvis"].contains(norm) {
            return "At your service, sir."
        }
        if norm.contains("what time") || norm == "time" {
            let fmt = DateFormatter()
            fmt.timeStyle = .short
            return "It is \(fmt.string(from: Date())), sir."
        }

        return await GeminiClient.shared.ask(cleaned)
    }

    private func parseSonosIntent(norm: String) -> (String, Int?)? {
        let tokens = Set(norm.split(separator: " ").map(String.init))

        if let range = norm.range(of: #"(?:set\s+)?volume(?:\s+(?:to|at))?\s+(\d{1,3})"#, options: .regularExpression) {
            let digits = norm[range].split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
            return ("volume_set", digits ?? 25)
        }
        if norm.contains("turn up") || norm.contains("volume up") || norm.contains("raise volume")
            || norm.contains("increase volume") || norm.contains("louder") {
            return ("volume_up", 10)
        }
        if norm.contains("turn down") || norm.contains("volume down") || norm.contains("lower volume")
            || norm.contains("decrease volume") || norm.contains("quieter") {
            return ("volume_down", 10)
        }
        if tokens.contains("mute") { return ("mute", nil) }
        if tokens.contains("unmute") { return ("unmute", nil) }
        if tokens.contains("pause") { return ("pause", nil) }
        if (tokens.contains("stop") && tokens.contains("music")) || norm == "stop playback" { return ("stop", nil) }
        if tokens.contains("resume") || tokens.contains("unpause") { return ("resume", nil) }
        if norm.contains("next track") || norm.contains("next song") || norm.contains("skip") { return ("next", nil) }
        if norm.contains("previous track") || norm.contains("previous song") || norm.contains("go back") { return ("previous", nil) }
        if ["play music", "play some music", "start music", "music please", "put on some music"].contains(norm)
            || norm.hasPrefix("play ")
            || norm.hasPrefix("start playing ")
            || norm.hasPrefix("put on ") {
            return ("play", nil)
        }
        return nil
    }
}
