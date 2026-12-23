import SwiftUI

struct HUDView: View {
    @ObservedObject var voiceEngine: VoiceEngine
    @State private var showSettings = false
    @State private var geminiKeyInput = ""
    @State private var fishKeyInput = ""
    @State private var fishRefInput = ""

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.04, green: 0.06, blue: 0.11), Color(red: 0.01, green: 0.02, blue: 0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                topBar

                if let card = voiceEngine.activeCard {
                    hudCardView(card)
                } else {
                    Spacer(minLength: 12)
                    statusCore
                    Spacer(minLength: 12)
                }

                statusFooter
            }
            .padding(24)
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

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(voiceEngine.state.rawValue)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundColor(.white.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06))
            .clipShape(Capsule())

            Spacer()

            Button(action: { voiceEngine.manualTapWake() }) {
                Label("Wake", systemImage: "mic.fill")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundColor(.cyan)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.cyan.opacity(0.12))
                    .clipShape(Capsule())
            }

            Button(action: {
                loadSettingsInputs()
                showSettings = true
            }) {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.8))
                    .padding(8)
                    .background(Color.white.opacity(0.06))
                    .clipShape(Circle())
            }
        }
    }

    private var statusCore: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(statusColor.opacity(0.25), lineWidth: 3)
                    .frame(width: 140, height: 140)
                Circle()
                    .fill(statusColor.opacity(0.12 + Double(voiceEngine.audioLevel) * 0.25))
                    .frame(width: 112 + voiceEngine.audioLevel * 24, height: 112 + voiceEngine.audioLevel * 24)
                Image(systemName: "waveform")
                    .font(.system(size: 36, weight: .light))
                    .foregroundColor(statusColor)
            }

            Text("J.A.R.V.I.S.")
                .font(.system(.title2, design: .monospaced).weight(.bold))
                .tracking(4)
                .foregroundColor(.white)

            Text(voiceEngine.lastReply)
                .font(.system(.title3, design: .rounded))
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
    }

    private func hudCardView(_ card: GeminiHUDCard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.title)
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundColor(.white)
                    if !card.subtitle.isEmpty {
                        Text(card.subtitle)
                            .font(.system(.subheadline, design: .rounded))
                            .foregroundColor(.cyan.opacity(0.9))
                    }
                }

                Spacer()

                Button(action: { voiceEngine.clearCard() }) {
                    Label("Close", systemImage: "xmark")
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                }
            }

            Divider()
                .background(Color.white.opacity(0.15))

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(card.sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.heading.uppercased())
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundColor(.cyan)

                            ForEach(Array(section.items.enumerated()), id: \.offset) { index, item in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(index + 1).")
                                        .font(.system(.body, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.5))
                                    Text(item)
                                        .font(.system(.body, design: .rounded))
                                        .foregroundColor(.white.opacity(0.92))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04))
                        .cornerRadius(12)
                    }

                    if !card.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SOURCES")
                                .font(.system(.caption, design: .monospaced).weight(.bold))
                                .foregroundColor(.white.opacity(0.6))

                            ForEach(card.sources) { source in
                                if let url = URL(string: source.urlString) {
                                    Link(destination: url) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "arrow.up.right.square")
                                            Text(source.title)
                                                .lineLimit(1)
                                        }
                                        .font(.system(.footnote, design: .rounded))
                                        .foregroundColor(.cyan)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.03))
                        .cornerRadius(10)
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.cyan.opacity(0.25), lineWidth: 1)
        )
        .cornerRadius(18)
    }

    private var statusFooter: some View {
        HStack {
            Text(voiceEngine.lastHeard.isEmpty ? "Say \"Hey Jarvis\"..." : "Heard: \"\(voiceEngine.lastHeard)\"")
                .font(.system(.footnote, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
                .lineLimit(1)
            Spacer()
            if voiceEngine.activeCard != nil {
                Text(voiceEngine.lastReply)
                    .font(.system(.footnote, design: .rounded))
                    .foregroundColor(.white.opacity(0.75))
                    .lineLimit(1)
            }
        }
    }

    private var statusColor: Color {
        switch voiceEngine.state {
        case .standby: return .cyan
        case .listening: return .green
        case .thinking: return .orange
        case .speaking: return .blue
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
    }
}
