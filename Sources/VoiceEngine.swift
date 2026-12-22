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
        get { defaults.string(forKey: "fish_audio_model") ?? "s3-pro" }
        set { defaults.set(newValue, forKey: "fish_audio_model") }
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

    private let audioEngine = AVAudioEngine()
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var fishAudioTask: Task<Void, Never>?
    private var speechRequestID = 0

    private var silenceTimer: Timer?
    private var followupTurnsRemaining: Int = 0
    private var followupExpires: Date = .distantPast
    private var latestPartial: String = ""

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func startSystem() {
        SFSpeechRecognizer.requestAuthorization { [weak self] auth in
            guard auth == .authorized else { return }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                guard granted else { return }
                Task { @MainActor in
                    self?.beginContinuousListening()
                }
            }
        }
    }

    func manualTapWake() {
        guard state != .thinking else { return }
        armFollowup(turns: 6, seconds: 14)
        speak("At your service, sir.")
    }

    private func armFollowup(turns: Int, seconds: TimeInterval) {
        followupTurnsRemaining = turns
        followupExpires = Date().addingTimeInterval(seconds)
    }

    private func beginContinuousListening() {
        restartRecognitionSession()
    }

    private func restartRecognitionSession() {
        silenceTimer?.invalidate()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if speechRecognizer?.supportsOnDeviceRecognition == true {
            req.requiresOnDeviceRecognition = true
        }
        recognitionRequest = req

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            self?.updateMeter(buffer: buffer)
        }

        audioEngine.prepare()
        try? audioEngine.start()

        latestPartial = ""
        let inFollowup = followupTurnsRemaining > 0 && Date() <= followupExpires
        state = inFollowup ? .listening : .standby

        recognitionTask = speechRecognizer?.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.latestPartial = text
                    self.handleTranscriptStream(text: text, isFinal: result.isFinal)
                }
                if error != nil {
                    self.restartRecognitionSession()
                }
            }
        }
    }

    private nonisolated func updateMeter(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let frames = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<frames { sum += channelData[i] * channelData[i] }
        let rms = sqrt(sum / max(Float(frames), 1))
        let level = CGFloat(min(1.0, rms * 14.0))
        Task { @MainActor in
            self.audioLevel = level
        }
    }

    private func handleTranscriptStream(text: String, isFinal: Bool) {
        guard state != .speaking && state != .thinking else { return }
        let low = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty else { return }

        let inFollowup = followupTurnsRemaining > 0 && Date() <= followupExpires
        let wakeWords = ["hey jarvis", "jarvis", "hi jarvis"]
        let detectedWake = wakeWords.first { low.contains($0) }

        if !inFollowup && detectedWake == nil {
            if isFinal { restartRecognitionSession() }
            return
        }

        state = .listening
        lastHeard = text

        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.finalizeUtterance(raw: self?.latestPartial ?? text)
            }
        }
    }

    private func finalizeUtterance(raw: String) {
        silenceTimer?.invalidate()
        let low = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !low.isEmpty else {
            restartRecognitionSession()
            return
        }

        var command = raw
        for prefix in ["hey jarvis", "hi jarvis", "jarvis"] {
            if let r = command.lowercased().range(of: prefix) {
                command.removeSubrange(r)
                break
            }
        }
        command = command.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))

        if command.isEmpty {
            armFollowup(turns: 6, seconds: 14)
            speak("At your service, sir.")
            return
        }

        if ["never mind", "stop listening", "go to sleep"].contains(command.lowercased()) {
            followupTurnsRemaining = 0
            speak("Standing by, sir.")
            return
        }

        state = .thinking
        lastHeard = command
        if followupTurnsRemaining > 0 { followupTurnsRemaining -= 1 }
        armFollowup(turns: max(followupTurnsRemaining, 5), seconds: 14)

        Task {
            let reply = await JarvisBrain.shared.processCommand(command)
            self.speak(reply)
        }
    }

    func speak(_ text: String) {
        guard !text.isEmpty else {
            restartRecognitionSession()
            return
        }
        fishAudioTask?.cancel()
        fishAudioTask = nil
        speechRequestID += 1
        let requestID = speechRequestID
        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        lastReply = text
        state = .speaking

        let apiKey = FishAudioSettings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            speakWithSystemVoice(text)
            return
        }

        fishAudioTask = Task { [weak self] in
            await self?.speakWithFishAudio(text, apiKey: apiKey, requestID: requestID)
        }
    }

    private func speakWithSystemVoice(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
        utterance.rate = 0.51
        synthesizer.speak(utterance)
    }

    private func speakWithFishAudio(_ text: String, apiKey: String, requestID: Int) async {
        guard !Task.isCancelled, requestID == speechRequestID else { return }
        let referenceID = FishAudioSettings.referenceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !referenceID.isEmpty else {
            finishSpeechWithError("Enter a Fish Audio reference ID in Settings.")
            return
        }

        guard let url = URL(string: "https://api.fish.audio/v1/tts") else {
            finishSpeechWithError("The Fish Audio endpoint is invalid.")
            return
        }

        let configuredModel = FishAudioSettings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "text": text,
            "reference_id": referenceID,
            "model": configuredModel.isEmpty ? "s3-pro" : configuredModel,
            "format": "mp3"
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled, requestID == speechRequestID else { return }
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                finishSpeechWithError("Fish Audio returned an unsuccessful response.")
                return
            }

            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            guard player.prepareToPlay(), player.play() else {
                finishSpeechWithError("Fish Audio audio could not be played.")
                return
            }
            audioPlayer = player
        } catch {
            guard !Task.isCancelled, requestID == speechRequestID else { return }
            finishSpeechWithError("Fish Audio could not generate speech. Check your settings and connection.")
        }
    }

    private func finishSpeechWithError(_ message: String) {
        lastReply = message
        state = .standby
        restartRecognitionSession()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.restartRecognitionSession()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.audioPlayer === player else { return }
            self.audioPlayer = nil
            self.restartRecognitionSession()
        }
    }
}
