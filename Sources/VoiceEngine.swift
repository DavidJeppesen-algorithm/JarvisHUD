import Foundation
import AVFoundation
import Speech
import Combine

enum FishAudioSettings {
    private static let defaults = UserDefaults.standard

    static var apiKey: String {
        get { defaults.string(forKey: "fish_audio_api_key") ?? "" }
        set { defaults.set(newValue, forKey: "fish_audio_api_key") }
    }

    static var referenceID: String {
        get { defaults.string(forKey: "fish_audio_reference_id") ?? "" }
        set { defaults.set(newValue, forKey: "fish_audio_reference_id") }
    }

    static var model: String {
        get { defaults.string(forKey: "fish_audio_model") ?? "s3-pro-free" }
        set { defaults.set(newValue, forKey: "fish_audio_model") }
    }
}

enum MusicSettings {
    private static let defaults = UserDefaults.standard

    static var defaultProvider: String {
        get {
            let val = defaults.string(forKey: "default_music_provider") ?? "Spotify"
            return val.isEmpty ? "Spotify" : val
        }
        set { defaults.set(newValue, forKey: "default_music_provider") }
    }

    static var knownSpeakers: [String] {
        get {
            let raw = defaults.string(forKey: "known_speakers") ?? "Kitchen, Badeværelse, Gæstetoilet"
            return raw
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        set { defaults.set(newValue.joined(separator: ", "), forKey: "known_speakers") }
    }

    static var rawSpeakersText: String {
        get { defaults.string(forKey: "known_speakers") ?? "Kitchen, Badeværelse, Gæstetoilet" }
        set { defaults.set(newValue, forKey: "known_speakers") }
    }
}

enum JarvisState: String {
    case standby = "STANDBY"
    case listening = "LISTENING"
    case thinking = "PROCESSING"
    case speaking = "SPEAKING"
}

@MainActor
final class VoiceEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published var state: JarvisState = .standby
    @Published var lastHeard: String = ""
    @Published var lastReply: String = "Systems online, sir."
    @Published var audioLevel: CGFloat = 0.0
    @Published var activeCard: GeminiHUDCard? = nil
    @Published var pendingMusicPrompt: String? = nil
    @Published var sonosFavorites: [SonosFavorite] = []
    @Published var selectedSpeakerIP: String = "10.0.0.19"
    @Published var hueRooms: [HueRoom] = []
    @Published var selectedHueRoomID: String? = nil
    @Published var hueStatusMessage: String = ""
    @Published var timerRemainingSeconds: Int? = nil
    @Published var timerLabel: String = ""
    private var countdownTimer: Timer?

    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var fishAudioTask: Task<Void, Never>?
    private var systemUtterance: AVSpeechUtterance?
    private var speechRequestID = 0
    private var recognitionGeneration = 0
    private var authorizationRequested = false
    private var tapInstalled = false
    private var isTransitioningAudio = false
    private var currentSpeechText = ""
    private var languageCancellable: AnyCancellable?

    private lazy var ttsSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12.0
        config.timeoutIntervalForResource = 15.0
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private var silenceTimer: Timer?
    private var followupTurnsRemaining: Int = 0
    private var followupExpires: Date = .distantPast
    private var latestPartial: String = ""
    private var hasFinalizedCurrentUtterance = false

    private enum HueVoiceAction {
        case turnOn
        case turnOff
        case brighten
        case dim
    }

    private var isDanish: Bool {
        JarvisLanguageManager.shared.current == .danish
    }

    private func localized(_ en: String, _ da: String) -> String {
        isDanish ? da : en
    }

    override init() {
        super.init()
        UserDefaults.standard.set("s3-pro-free", forKey: "fish_audio_model")
        synthesizer.delegate = self
        rebuildSpeechRecognizer(for: JarvisLanguageManager.shared.current)
        lastReply = localized("Systems online, sir.", "Systemerne er online, sir.")

        languageCancellable = JarvisLanguageManager.shared.$current
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] newLang in
                guard let self else { return }
                self.rebuildSpeechRecognizer(for: newLang)
                if self.state == .standby && !self.isTransitioningAudio {
                    self.lastReply = newLang == .danish ? "Systemerne er online, sir." : "Systems online, sir."
                    self.restartRecognitionSession()
                }
            }
    }

    private func rebuildSpeechRecognizer(for language: JarvisLanguage) {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocaleIdentifier))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    func clearCard() {
        activeCard = nil
    }

    func startSystem() {
        guard !authorizationRequested else {
            restartRecognitionSession()
            return
        }
        authorizationRequested = true
        lastReply = localized(
            "Requesting speech and microphone access...",
            "Beder om adgang til talegenkendelse og mikrofon..."
        )

        SFSpeechRecognizer.requestAuthorization { [weak self] authorization in
            Task { @MainActor in
                guard let self else { return }
                guard authorization == .authorized else {
                    self.showError(self.localized(
                        "Speech recognition access is required. Enable it in Settings.",
                        "Adgang til talegenkendelse er påkrævet. Slå det til i Indstillinger."
                    ))
                    return
                }

                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    Task { @MainActor in
                        guard granted else {
                            self.showError(self.localized(
                                "Microphone access is required. Enable it in Settings.",
                                "Mikrofonadgang er påkrævet. Slå det til i Indstillinger."
                            ))
                            return
                        }
                        self.rebuildSpeechRecognizer(for: JarvisLanguageManager.shared.current)
                        guard let speechRecognizer = self.speechRecognizer,
                              speechRecognizer.isAvailable else {
                            self.showError(self.localized(
                                "Speech recognition is unavailable on this device right now.",
                                "Talegenkendelse er ikke tilgængelig på denne enhed lige nu."
                            ))
                            return
                        }
                        self.lastReply = self.localized("Systems online, sir.", "Systemerne er online, sir.")
                        Task { await SonosController.shared.refreshZones() }
                        self.loadHueRooms()
                        self.restartRecognitionSession()
                    }
                }
            }
        }
    }

    func manualTapWake() {
        guard state != .thinking && !isTransitioningAudio else { return }
        armFollowup(turns: 6, seconds: 14)
        speak(localized("At your service, sir.", "Til tjeneste, sir."))
    }

    func loadHueRooms() {
        guard HueSettings.isConfigured else {
            hueStatusMessage = localized(
                "Configure Hue Bridge IP & App Key in Settings.",
                "Indstil Hue Bridge IP og App Key i Indstillinger."
            )
            return
        }
        Task {
            do {
                let rooms = try await HueController.shared.fetchRooms()
                self.hueRooms = rooms
                if self.selectedHueRoomID == nil || !rooms.contains(where: { $0.id == self.selectedHueRoomID }) {
                    self.selectedHueRoomID = rooms.first?.id
                }
                self.hueStatusMessage = rooms.isEmpty
                    ? self.localized("No Hue rooms found.", "Ingen Hue-rum fundet.")
                    : self.localized("Connected (\(rooms.count) rooms)", "Forbundet (\(rooms.count) rum)")
            } catch {
                self.hueStatusMessage = error.localizedDescription
            }
        }
    }

    private var currentHueRoom: HueRoom? {
        guard let id = selectedHueRoomID else { return hueRooms.first }
        return hueRooms.first(where: { $0.id == id }) ?? hueRooms.first
    }

    func setHuePower(on: Bool) {
        guard let room = currentHueRoom else {
            hueStatusMessage = localized("Select a Hue room first.", "Vælg et Hue-rum først.")
            return
        }
        Task {
            do {
                let updated = try await HueController.shared.setPower(room: room, on: on)
                if let idx = self.hueRooms.firstIndex(where: { $0.id == updated.id }) {
                    self.hueRooms[idx] = updated
                }
                self.hueStatusMessage = "\(updated.name): \(on ? "ON" : "OFF")"
            } catch {
                self.hueStatusMessage = "Hue error: \(error.localizedDescription)"
            }
        }
    }

    func adjustHueBrightness(delta: Double) {
        guard let room = currentHueRoom else {
            hueStatusMessage = localized("Select a Hue room first.", "Vælg et Hue-rum først.")
            return
        }
        Task {
            do {
                let updated = try await HueController.shared.adjustBrightness(room: room, delta: delta)
                if let idx = self.hueRooms.firstIndex(where: { $0.id == updated.id }) {
                    self.hueRooms[idx] = updated
                }
                self.hueStatusMessage = "\(updated.name): \(Int(round(updated.brightness)))%"
            } catch {
                self.hueStatusMessage = "Hue error: \(error.localizedDescription)"
            }
        }
    }

    func selectSpeaker(_ speaker: String, action: String = "play", value: Int? = nil) {
        let cleaned = speaker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let query = pendingMusicPrompt ?? localized("music", "musik")
        pendingMusicPrompt = nil
        let provider = MusicSettings.defaultProvider

        state = .thinking
        Task {
            await SonosController.shared.refreshZones()

            if let zone = SonosController.shared.matchZone(from: cleaned) {
                let result = await SonosController.shared.execute(action: action, zone: zone, value: value)
                self.activeCard = GeminiHUDCard(
                    title: "\(provider) // \(zone.displayName)",
                    subtitle: self.localized("Action: \(action.uppercased())", "Handling: \(action.uppercased())"),
                    spokenSummary: result,
                    sections: [
                        GeminiHUDSection(
                            heading: self.localized("Sonos Status", "Sonos-status"),
                            items: [
                                self.localized("Speaker: \(zone.displayName) (\(zone.ip))", "Højttaler: \(zone.displayName) (\(zone.ip))"),
                                self.localized("Action: \(action)", "Handling: \(action)"),
                                self.localized("Request: \(query)", "Forespørgsel: \(query)"),
                                self.localized("Result: \(result)", "Resultat: \(result)")
                            ]
                        )
                    ],
                    sources: []
                )
                self.speak(result)
                return
            }

            let available = SonosController.shared.zones.map(\.displayName).joined(separator: ", ")
            let msg = self.localized(
                "I couldn't find a speaker called \(cleaned), sir. Available speakers are \(available).",
                "Jeg kunne ikke finde en højttaler kaldet \(cleaned), sir. Tilgængelige højttalere er \(available)."
            )
            self.activeCard = GeminiHUDCard(
                title: self.localized("Speaker Not Found", "Højttaler ikke fundet"),
                subtitle: self.localized("Try one of your Sonos zones", "Prøv en af dine Sonos-zoner"),
                spokenSummary: msg,
                sections: [
                    GeminiHUDSection(
                        heading: self.localized("Available Sonos Speakers", "Tilgængelige Sonos-højttalere"),
                        items: SonosController.shared.zones.map(\.displayName)
                    )
                ],
                sources: []
            )
            self.speak(msg)
        }
    }

    func loadPlaylists() {
        Task {
            await SonosController.shared.refreshZones()
            let favs = await SonosController.shared.fetchFavorites()
            self.sonosFavorites = favs
            if self.selectedSpeakerIP.isEmpty, let first = SonosController.shared.zones.first {
                self.selectedSpeakerIP = first.ip
            }
        }
    }

    func playPlaylist(_ favorite: SonosFavorite) {
        let zone = SonosController.shared.zones.first(where: { $0.ip == selectedSpeakerIP })
            ?? SonosController.shared.zones.first
        guard let zone else {
            speak(localized(
                "I couldn't find any Sonos speakers right now, sir.",
                "Jeg kunne ikke finde nogen Sonos-højttalere lige nu, sir."
            ))
            return
        }

        state = .thinking
        Task {
            let result = await SonosController.shared.playFavorite(favorite, on: zone)
            self.activeCard = GeminiHUDCard(
                title: favorite.title,
                subtitle: self.localized("Playing on \(zone.displayName)", "Afspiller på \(zone.displayName)"),
                spokenSummary: result,
                sections: [
                    GeminiHUDSection(
                        heading: self.localized("Now Playing", "Spiller nu"),
                        items: [
                            self.localized("Playlist: \(favorite.title)", "Playliste: \(favorite.title)"),
                            self.localized("Speaker: \(zone.displayName) (\(zone.ip))", "Højttaler: \(zone.displayName) (\(zone.ip))"),
                            self.localized("Source: \(MusicSettings.defaultProvider)", "Kilde: \(MusicSettings.defaultProvider)")
                        ]
                    )
                ],
                sources: []
            )
            self.speak(result)
        }
    }

    private func armFollowup(turns: Int, seconds: TimeInterval) {
        followupTurnsRemaining = turns
        followupExpires = Date().addingTimeInterval(seconds)
    }

    private func configureAudioSessionForSpeech() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func configureAudioSessionForListening() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func stopRecognitionSession() {
        recognitionGeneration += 1
        silenceTimer?.invalidate()
        silenceTimer = nil

        recognitionRequest?.endAudio()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    private func restartRecognitionSession() {
        guard state != .speaking && state != .thinking && !isTransitioningAudio else { return }
        isTransitioningAudio = true
        defer { isTransitioningAudio = false }

        stopRecognitionSession()
        rebuildSpeechRecognizer(for: JarvisLanguageManager.shared.current)

        guard let speechRecognizer,
              speechRecognizer.isAvailable else {
            showError(localized(
                "Speech recognition is unavailable. Check your connection and try again.",
                "Talegenkendelse er ikke tilgængelig. Tjek din forbindelse og prøv igen."
            ))
            return
        }

        configureAudioSessionForListening()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            showError(localized(
                "The microphone did not provide a usable audio format.",
                "Mikrofonen leverede ikke et brugbart lydformat."
            ))
            return
        }

        if tapInstalled {
            inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self, weak request] buffer, _ in
            request?.append(buffer)
            self?.updateMeter(buffer: buffer)
        }
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            showError(localized(
                "Could not start listening: \(error.localizedDescription)",
                "Kunne ikke starte lytning: \(error.localizedDescription)"
            ))
            return
        }

        latestPartial = ""
        hasFinalizedCurrentUtterance = false
        let inFollowup = followupTurnsRemaining > 0 && Date() <= followupExpires
        state = inFollowup ? .listening : .standby

        let generation = recognitionGeneration
        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.recognitionGeneration == generation else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.latestPartial = text
                    self.handleTranscriptStream(text: text, isFinal: result.isFinal)
                }
                if error != nil && result?.isFinal != true {
                    self.restartRecognitionSession()
                }
            }
        }
    }

    private nonisolated func updateMeter(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        var sum: Float = 0
        for i in 0..<frames { sum += channelData[i] * channelData[i] }
        let rms = sqrt(sum / Float(frames))
        let level = CGFloat(min(1.0, rms * 14.0))
        Task { @MainActor in
            self.audioLevel = level
        }
    }

    private func handleTranscriptStream(text: String, isFinal: Bool) {
        guard state != .speaking && state != .thinking && !hasFinalizedCurrentUtterance else { return }
        let low = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty else { return }

        let inFollowup = (followupTurnsRemaining > 0 && Date() <= followupExpires) || pendingMusicPrompt != nil
        let wakeWords = ["hey jarvis", "jarvis", "hi jarvis", "hej jarvis"]
        let detectedWake = wakeWords.first { low.contains($0) }

        if !inFollowup && detectedWake == nil {
            if isFinal { restartRecognitionSession() }
            return
        }

        state = .listening
        lastHeard = text

        if isFinal {
            finalizeUtterance(raw: text)
            return
        }

        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.hasFinalizedCurrentUtterance else { return }
                self.finalizeUtterance(raw: self.latestPartial.isEmpty ? text : self.latestPartial)
            }
        }
    }

    private func finalizeUtterance(raw: String) {
        guard !hasFinalizedCurrentUtterance else { return }
        hasFinalizedCurrentUtterance = true
        silenceTimer?.invalidate()
        silenceTimer = nil

        let low = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty else {
            restartRecognitionSession()
            return
        }

        var command = raw
        for prefix in ["hey jarvis", "hi jarvis", "hej jarvis", "jarvis"] {
            if let range = command.range(of: prefix, options: .caseInsensitive) {
                command.removeSubrange(range)
                break
            }
        }
        command = command.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))

        if command.isEmpty {
            armFollowup(turns: 6, seconds: 14)
            speak(localized("At your service, sir.", "Til tjeneste, sir."))
            return
        }

        let lowerCmd = command.lowercased()
        let closePhrases = ["close card", "clear screen", "hide card", "dismiss", "luk kort", "ryd skærmen", "luk"]
        if closePhrases.contains(where: { lowerCmd == $0 }) {
            activeCard = nil
            pendingMusicPrompt = nil
            speak(localized("Cleared the display, sir.", "Ryddede skærmen, sir."))
            return
        }

        let sleepPhrases = ["never mind", "stop listening", "go to sleep", "glem det", "stop med at lytte", "gå på standby"]
        if sleepPhrases.contains(where: { lowerCmd == $0 }) {
            followupTurnsRemaining = 0
            pendingMusicPrompt = nil
            speak(localized("Standing by, sir.", "Går på standby, sir."))
            return
        }

        if pendingMusicPrompt != nil {
            let speakerName = extractSpeaker(from: command) ?? command
            armFollowup(turns: 4, seconds: 12)
            selectSpeaker(speakerName, action: "play")
            return
        }

        if let action = detectSonosAction(lowerCmd) {
            if let zone = SonosController.shared.matchZone(from: command) {
                pendingMusicPrompt = command
                armFollowup(turns: 4, seconds: 12)
                selectSpeaker(zone.displayName, action: action)
                return
            } else if action == "play" {
                pendingMusicPrompt = command
                armFollowup(turns: 5, seconds: 15)
                let speakers = SonosController.shared.zones.map(\.displayName)
                let askSpeaker = localized("Which speaker should I play on, sir?", "Hvilken højttaler skal jeg spille på, sir?")
                activeCard = GeminiHUDCard(
                    title: localized("\(MusicSettings.defaultProvider) Ready", "\(MusicSettings.defaultProvider) klar"),
                    subtitle: localized("Select a Sonos speaker", "Vælg en Sonos-højttaler"),
                    spokenSummary: askSpeaker,
                    sections: [
                        GeminiHUDSection(
                            heading: localized("Available Speakers", "Tilgængelige højttalere"),
                            items: speakers
                        )
                    ],
                    sources: []
                )
                speak(askSpeaker)
                return
            }
        }

        if let hueAction = detectHueAction(lowerCmd) {
            handleHueVoiceCommand(command: command, lower: lowerCmd, action: hueAction)
            return
        }

        state = .thinking
        lastHeard = command
        if followupTurnsRemaining > 0 { followupTurnsRemaining -= 1 }
        armFollowup(turns: max(followupTurnsRemaining, 5), seconds: 14)

        Task {
            let result = await GeminiClient.shared.askDetailed(command)
            self.activeCard = result.card
            self.speak(result.spokenReply)
        }
    }

    private func detectSonosAction(_ lower: String) -> String? {
        if lower.contains("pause") || lower.contains("sæt på pause") { return "pause" }
        if lower.contains("stop music") || lower.contains("stop playback") || lower.contains("stop musik") { return "stop" }
        if lower.contains("next song") || lower.contains("next track") || lower.contains("skip") || lower.contains("næste sang") || lower.contains("næste nummer") { return "next" }
        if lower.contains("previous song") || lower.contains("previous track") || lower.contains("forrige sang") || lower.contains("forrige nummer") { return "previous" }
        if lower.contains("unmute") || lower.contains("slå lyd til") { return "unmute" }
        if lower.contains("mute") || lower.contains("slå lyd fra") { return "mute" }
        if lower.contains("volume up") || lower.contains("turn it up") || lower.contains("skru op") { return "volume_up" }
        if lower.contains("volume down") || lower.contains("turn it down") || lower.contains("skru ned") { return "volume_down" }

        let playTriggers = [
            "play some music",
            "play music",
            "put on some music",
            "put on music",
            "play a song",
            "play songs",
            "play spotify",
            "start music",
            "resume music",
            "resume",
            "spil noget musik",
            "spil musik",
            "sæt musik på",
            "spil en sang",
            "spil spotify",
            "start musikken",
            "fortsæt"
        ]
        if playTriggers.contains(where: { lower.contains($0) }) ||
            ((lower.hasPrefix("play ") || lower.hasPrefix("spil ")) && !lower.contains("recipe") && !lower.contains("how to") && !lower.contains("opskrift")) {
            return "play"
        }
        return nil
    }

    private func extractSpeaker(from command: String) -> String? {
        if let zone = SonosController.shared.matchZone(from: command) {
            return zone.displayName
        }
        let lower = command.lowercased()
        for prep in [" on ", " på "] {
            if let range = lower.range(of: prep) {
                let candidate = command[range.upperBound...]
                    .replacingOccurrences(of: "speaker", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "højttaler", with: "", options: .caseInsensitive)
                    .replacingOccurrences(of: "the ", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    return candidate
                }
            }
        }
        return nil
    }

    private func detectHueAction(_ lower: String) -> HueVoiceAction? {
        let mentionsLight = lower.contains("light") || lower.contains("lights")
            || lower.contains("lamp") || lower.contains("hue")
            || lower.contains("lys") || lower.contains("lyset") || lower.contains("lampe")

        guard mentionsLight else { return nil }

        if lower.contains("turn off") || lower.contains("switch off") || lower.contains("lights off")
            || lower.contains("sluk") {
            return .turnOff
        }
        if lower.contains("turn on") || lower.contains("switch on") || lower.contains("lights on")
            || lower.contains("tænd") {
            return .turnOn
        }
        if lower.contains("dim") || lower.contains("lower") || lower.contains("darker")
            || lower.contains("dæmp") || lower.contains("skru ned") {
            return .dim
        }
        if lower.contains("brighter") || lower.contains("brighten") || lower.contains("higher")
            || lower.contains("skru op") || lower.contains("lysere") {
            return .brighten
        }
        return nil
    }

    private func handleHueVoiceCommand(command: String, lower: String, action: HueVoiceAction) {
        guard HueSettings.isConfigured else {
            speak(localized(
                "Please configure your Hue Bridge IP and App Key in Settings first, sir.",
                "Indstil venligst din Hue Bridge IP og App Key i Indstillinger først, sir."
            ))
            return
        }

        state = .thinking
        Task {
            do {
                if self.hueRooms.isEmpty {
                    let rooms = try await HueController.shared.fetchRooms()
                    self.hueRooms = rooms
                    if self.selectedHueRoomID == nil {
                        self.selectedHueRoomID = rooms.first?.id
                    }
                }

                // Try matching a room name mentioned in the command; otherwise fall back to the currently selected room
                let targetRoom = self.hueRooms.first(where: { lower.contains($0.name.lowercased()) })
                    ?? self.currentHueRoom

                guard let room = targetRoom else {
                    self.speak(self.localized(
                        "I couldn't find any Hue rooms, sir.",
                        "Jeg kunne ikke finde nogen Hue-rum, sir."
                    ))
                    return
                }

                self.selectedHueRoomID = room.id
                let updated: HueRoom
                let reply: String

                switch action {
                case .turnOn:
                    updated = try await HueController.shared.setPower(room: room, on: true)
                    reply = self.localized(
                        "Turned on the lights in \(updated.name), sir.",
                        "Tændte lyset i \(updated.name), sir."
                    )
                case .turnOff:
                    updated = try await HueController.shared.setPower(room: room, on: false)
                    reply = self.localized(
                        "Turned off the lights in \(updated.name), sir.",
                        "Slukkede lyset i \(updated.name), sir."
                    )
                case .brighten:
                    updated = try await HueController.shared.adjustBrightness(room: room, delta: 15)
                    reply = self.localized(
                        "Brightened \(updated.name) to \(Int(round(updated.brightness))) percent, sir.",
                        "Skruede lyset i \(updated.name) op til \(Int(round(updated.brightness))) procent, sir."
                    )
                case .dim:
                    updated = try await HueController.shared.adjustBrightness(room: room, delta: -15)
                    reply = self.localized(
                        "Dimmed \(updated.name) to \(Int(round(updated.brightness))) percent, sir.",
                        "Dæmpede lyset i \(updated.name) til \(Int(round(updated.brightness))) procent, sir."
                    )
                }

                if let idx = self.hueRooms.firstIndex(where: { $0.id == updated.id }) {
                    self.hueRooms[idx] = updated
                }
                self.hueStatusMessage = "\(updated.name): \(updated.isOn ? "ON • \(Int(round(updated.brightness)))%" : "OFF")"
                self.speak(reply)
            } catch {
                self.hueStatusMessage = "Hue error: \(error.localizedDescription)"
                self.speak(self.localized(
                    "I couldn't control the Hue lights right now, sir.",
                    "Jeg kunne ikke styre Hue-lyset lige nu, sir."
                ))
            }
        }
    }

    func speak(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            state = .standby
            restartRecognitionSession()
            return
        }

        isTransitioningAudio = true
        fishAudioTask?.cancel()
        fishAudioTask = nil
        speechRequestID += 1
        let requestID = speechRequestID
        stopRecognitionSession()

        audioPlayer?.stop()
        audioPlayer = nil
        systemUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        lastReply = trimmed
        currentSpeechText = trimmed
        state = .speaking
        configureAudioSessionForSpeech()
        isTransitioningAudio = false

        let apiKey = FishAudioSettings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            speakWithSystemVoice(trimmed)
            return
        }

        fishAudioTask = Task { [weak self] in
            await self?.speakWithFishAudio(trimmed, apiKey: apiKey, requestID: requestID)
        }
    }

    private func speakWithSystemVoice(_ text: String) {
        configureAudioSessionForSpeech()
        let utterance = AVSpeechUtterance(string: text)
        if isDanish {
            utterance.voice = AVSpeechSynthesisVoice(language: "da-DK")
                ?? AVSpeechSynthesisVoice.speechVoices().first
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
                ?? AVSpeechSynthesisVoice(language: "en-US")
                ?? AVSpeechSynthesisVoice.speechVoices().first
        }
        utterance.rate = 0.51
        utterance.volume = 1.0
        systemUtterance = utterance
        synthesizer.speak(utterance)
    }

    private func speakWithFishAudio(_ text: String, apiKey: String, requestID: Int) async {
        guard !Task.isCancelled, requestID == speechRequestID else { return }
        let referenceID = FishAudioSettings.referenceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !referenceID.isEmpty else {
            speakWithSystemVoice(text)
            return
        }

        guard let url = URL(string: "https://api.fish.audio/v1/tts") else {
            speakWithSystemVoice(text)
            return
        }

        let freeModel = "s3-pro-free"
        let payload: [String: Any] = [
            "text": text,
            "reference_id": referenceID,
            "format": "mp3"
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12.0
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(freeModel, forHTTPHeaderField: "model")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await ttsSession.data(for: request)
            guard !Task.isCancelled, requestID == speechRequestID else { return }
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode),
                  !data.isEmpty else {
                speakWithSystemVoice(text)
                return
            }

            configureAudioSessionForSpeech()
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.volume = 1.0
            guard player.prepareToPlay(), player.play() else {
                speakWithSystemVoice(text)
                return
            }
            audioPlayer = player
        } catch {
            guard !Task.isCancelled, requestID == speechRequestID else { return }
            speakWithSystemVoice(text)
        }
    }

    private func showError(_ message: String) {
        lastReply = message
        state = .standby
        stopRecognitionSession()
    }

    private func finishCurrentSpeech() {
        fishAudioTask = nil
        audioPlayer = nil
        systemUtterance = nil
        state = .standby
        restartRecognitionSession()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.systemUtterance === utterance else { return }
            self.finishCurrentSpeech()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.systemUtterance === utterance else { return }
            self.finishCurrentSpeech()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.finishCurrentSpeech()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.speakWithSystemVoice(self.currentSpeechText)
        }
    }
}
