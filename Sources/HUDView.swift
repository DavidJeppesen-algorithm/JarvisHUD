import SwiftUI

struct HUDView: View {
    @ObservedObject var voiceEngine: VoiceEngine
    @State private var showSettings = false
    @State private var geminiKeyInput = ""
    @State private var fishKeyInput = ""
    @State private var fishRefInput = ""
    @State private var musicProviderInput = "Spotify"
    @State private var speakersInput = "Living Room, Kitchen, Bedroom, Studio"
    @State private var ringRotation: Double = 0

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
                } else {
                    Spacer(minLength: 8)
                    jarvisCoreButton
                    Spacer(minLength: 8)
                }

                hudFooter
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadSettingsInputs()
            voiceEngine.startSystem()
            withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) {
                ringRotation = 360
            }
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

    private var jarvisCoreButton: some View {
        VStack(spacing: 18) {
            Button(action: {
                voiceEngine.manualTapWake()
            }) {
                ZStack {
                    Circle()
                        .stroke(accentColor.opacity(0.22), lineWidth: 2)
                        .frame(width: 210, height: 210)

                    Circle()
                        .trim(from: 0.08, to: 0.42)
                        .stroke(accentColor.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .frame(width: 188, height: 188)
                        .rotationEffect(.degrees(ringRotation))

                    Circle()
                        .trim(from: 0.55, to: 0.88)
                        .stroke(Color.cyan.opacity(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 188, height: 188)
                        .rotationEffect(.degrees(-ringRotation * 0.75))

                    Circle()
                        .fill(accentColor.opacity(0.14 + Double(voiceEngine.audioLevel) * 0.28))
                        .frame(width: 148 + voiceEngine.audioLevel * 26, height: 148 + voiceEngine.audioLevel * 26)

                    Circle()
                        .stroke(accentColor.opacity(0.75), lineWidth: 2)
                        .frame(width: 132, height: 132)

                    VStack(spacing: 4) {
                        Image(systemName: voiceEngine.state == .listening ? "mic.fill" : "waveform")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundColor(accentColor)
                        Text("TAP OR SAY JARVIS")
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .tracking(1.2)
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            .buttonStyle(.plain)

            Text(voiceEngine.lastReply)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundColor(.white.opacity(0.95))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .frame(maxWidth: 720)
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
