import SwiftUI

struct HUDView: View {
    @ObservedObject var voiceEngine: VoiceEngine
    @State private var showSettings = false
    @State private var geminiKeyInput = ""
    @State private var fishKeyInput = ""
    @State private var fishRefInput = ""
    @State private var musicProviderInput = "Spotify"
    @State private var speakersInput = "Living Room, Kitchen, Bedroom, Studio"

    var body: some View {
        ZStack {
            RadialGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.03, green: 0.12, blue: 0.20),
                    Color(red: 0.01, green: 0.02, blue: 0.05)
                ]),
                center: .center,
                startRadius: 20,
                endRadius: 650
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                hudHeader

                if let card = voiceEngine.activeCard {
                    hudCardOverlay(card)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    Spacer(minLength: 8)
                    jarvisCoreSection
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    Spacer(minLength: 8)
                }

                hudFooter
            }
            .padding(22)
            .animation(.easeOut(duration: 0.22), value: voiceEngine.activeCard != nil)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadSettingsInputs()
            voiceEngine.startSystem()
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
    }

    private var hudHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 9, height: 9)
                Text("J.A.R.V.I.S. // \(voiceEngine.state.rawValue)")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.45))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(accentColor.opacity(0.45), lineWidth: 1)
            )
            .cornerRadius(6)
            .animation(.easeInOut(duration: 0.2), value: voiceEngine.state)

            Spacer()

            Text("AUDIO: \(MusicSettings.defaultProvider.uppercased())")
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundColor(.cyan.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.04))
                .cornerRadius(6)

            Button(action: {
                loadSettingsInputs()
                showSettings = true
            }) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.cyan)
                    .padding(9)
                    .background(Color.black.opacity(0.45))
                    .overlay(
                        Circle()
                            .stroke(Color.cyan.opacity(0.4), lineWidth: 1)
                    )
                    .clipShape(Circle())
            }
        }
    }

    private var jarvisCoreSection: some View {
        VStack(spacing: 22) {
            Button(action: {
                voiceEngine.manualTapWake()
            }) {
                JarvisCoreReactorView(
                    accentColor: accentColor,
                    audioLevel: voiceEngine.audioLevel,
                    isListening: voiceEngine.state == .listening
                )
            }
            .buttonStyle(ReactorPressStyle())

            Text(voiceEngine.lastReply)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundColor(.white.opacity(0.95))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .frame(maxWidth: 720)
                .animation(.easeInOut(duration: 0.18), value: voiceEngine.lastReply)
        }
    }

    private func hudCardOverlay(_ card: GeminiHUDCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title)
                        .font(.system(.title2, design: .monospaced).weight(.bold))
                        .foregroundColor(.cyan)
                    if !card.subtitle.isEmpty {
                        Text(card.subtitle)
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }

                Spacer()

                Button(action: { voiceEngine.clearCard() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark")
                        Text("CLOSE")
                    }
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundColor(.cyan)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.cyan.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                    )
                    .cornerRadius(6)
                }
            }

            Rectangle()
                .fill(Color.cyan.opacity(0.3))
                .frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(card.sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.heading.uppercased())
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundColor(.cyan)

                            ForEach(Array(section.items.enumerated()), id: \.offset) { index, item in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("[\(index + 1)]")
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundColor(.cyan.opacity(0.75))
                                    Text(item)
                                        .font(.system(.body, design: .rounded))
                                        .foregroundColor(.white.opacity(0.92))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.cyan.opacity(0.2), lineWidth: 1)
                        )
                        .cornerRadius(10)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.cyan.opacity(0.45), lineWidth: 1.2)
        )
        .cornerRadius(14)
    }

    private var hudFooter: some View {
        HStack {
            Text(voiceEngine.lastHeard.isEmpty ? "WAKE: \"HEY JARVIS\" OR TAP CORE" : "INPUT: \"\(voiceEngine.lastHeard)\"")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
                .lineLimit(1)
            Spacer()
            if voiceEngine.activeCard != nil {
                Button(action: { voiceEngine.manualTapWake() }) {
                    Text("TAP TO SPEAK")
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .foregroundColor(.cyan)
                }
            }
        }
    }

    private var accentColor: Color {
        switch voiceEngine.state {
        case .standby: return .cyan
        case .listening: return .green
        case .thinking: return .orange
        case .speaking: return Color(red: 0.35, green: 0.78, blue: 1.0)
        }
    }

    private var settingsSheet: some View {
        NavigationView {
            Form {
                Section(header: Text("Gemini")) {
                    SecureField("Gemini API Key", text: $geminiKeyInput)
                }
                Section(header: Text("Fish Audio")) {
                    SecureField("Fish Audio API Key", text: $fishKeyInput)
                    TextField("Reference Voice ID", text: $fishRefInput)
                }
                Section(header: Text("Music & Speakers")) {
                    TextField("Default Music Service", text: $musicProviderInput)
                    TextField("Speakers (comma separated)", text: $speakersInput)
                }
            }
            .navigationTitle("J.A.R.V.I.S. Settings")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showSettings = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        GeminiClient.shared.apiKey = geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        FishAudioSettings.apiKey = fishKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        FishAudioSettings.referenceID = fishRefInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanProvider = musicProviderInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        MusicSettings.defaultProvider = cleanProvider.isEmpty ? "Spotify" : cleanProvider
                        MusicSettings.rawSpeakersText = speakersInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        showSettings = false
                    }
                }
            }
        }
    }

    private func loadSettingsInputs() {
        geminiKeyInput = GeminiClient.shared.apiKey
        fishKeyInput = FishAudioSettings.apiKey
        fishRefInput = FishAudioSettings.referenceID
        musicProviderInput = MusicSettings.defaultProvider
        speakersInput = MusicSettings.rawSpeakersText
    }
}

private struct JarvisCoreReactorView: View {
    let accentColor: Color
    let audioLevel: CGFloat
    let isListening: Bool

    @State private var spin = false

    var body: some View {
        ZStack {
            // Static outer frame + GPU-composited spinning rings
            ZStack {
                Circle()
                    .stroke(accentColor.opacity(0.20), lineWidth: 2)
                    .frame(width: 224, height: 224)

                Circle()
                    .trim(from: 0.08, to: 0.42)
                    .stroke(accentColor.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 200, height: 200)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(.linear(duration: 14).repeatForever(autoreverses: false), value: spin)

                Circle()
                    .trim(from: 0.55, to: 0.88)
                    .stroke(Color.cyan.opacity(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 200, height: 200)
                    .rotationEffect(.degrees(spin ? -360 : 0))
                    .animation(.linear(duration: 20).repeatForever(autoreverses: false), value: spin)

                // Uses scaleEffect instead of frame changes for 60fps audio reactivity
                Circle()
                    .fill(accentColor.opacity(0.16 + Double(min(audioLevel, 1.0)) * 0.25))
                    .frame(width: 152, height: 152)
                    .scaleEffect(1.0 + min(audioLevel, 1.0) * 0.20)
                    .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.72), value: audioLevel)

                Circle()
                    .stroke(accentColor.opacity(0.8), lineWidth: 2)
                    .frame(width: 140, height: 140)
            }
            .drawingGroup()

            // Centered text/icon inside the reactor core
            VStack(spacing: 6) {
                Image(systemName: isListening ? "mic.fill" : "waveform")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(accentColor)

                Text("TAP OR SAY\nJARVIS")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.1)
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.white.opacity(0.82))
                    .frame(width: 100)
            }
            .frame(width: 120, height: 120, alignment: .center)
        }
        .frame(width: 230, height: 230)
        .contentShape(Circle())
        .onAppear {
            spin = true
        }
    }
}

private struct ReactorPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
