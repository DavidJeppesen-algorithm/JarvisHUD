import SwiftUI

struct HUDView: View {
    @StateObject private var engine = VoiceEngine()
    @State private var spinSlow: Double = 0
    @State private var spinFast: Double = 0
    @State private var showSettings = false
    @State private var apiKeyInput = GeminiClient.shared.apiKey
    @State private var fishAPIKeyInput = FishAudioSettings.apiKey
    @State private var fishReferenceIDInput = FishAudioSettings.referenceID
    @State private var fishModelInput = FishAudioSettings.model

    private var accentColor: Color {
        switch engine.state {
        case .standby: return Color(red: 0.0, green: 0.82, blue: 1.0)
        case .listening: return Color(red: 0.15, green: 1.0, blue: 0.65)
        case .thinking: return Color(red: 1.0, green: 0.72, blue: 0.15)
        case .speaking: return Color(red: 0.25, green: 0.90, blue: 1.0)
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            RadialGradient(
                colors: [accentColor.opacity(0.18), Color.black],
                center: .center,
                startRadius: 20,
                endRadius: 460
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                HStack {
                    Text("J.A.R.V.I.S. // HOME TERMINAL")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accentColor.opacity(0.85))
                    Spacer()
                    Text(engine.state.rawValue)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(accentColor.opacity(0.15))
                        .clipShape(Capsule())
                        .foregroundStyle(accentColor)
                    Button {
                        apiKeyInput = GeminiClient.shared.apiKey
                        fishAPIKeyInput = FishAudioSettings.apiKey
                        fishReferenceIDInput = FishAudioSettings.referenceID
                        fishModelInput = FishAudioSettings.model
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16))
                            .foregroundStyle(accentColor.opacity(0.75))
                            .padding(8)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 16)

                Spacer()

                Button {
                    engine.manualTapWake()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(accentColor.opacity(0.22), lineWidth: 2)
                            .frame(width: 310, height: 310)

                        Circle()
                            .trim(from: 0.05, to: 0.42)
                            .stroke(accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .frame(width: 270, height: 270)
                            .rotationEffect(.degrees(spinSlow))

                        Circle()
                            .trim(from: 0.55, to: 0.92)
                            .stroke(accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .frame(width: 270, height: 270)
                            .rotationEffect(.degrees(spinSlow))

                        Circle()
                            .stroke(accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 12]))
                            .frame(width: 215, height: 215)
                            .rotationEffect(.degrees(spinFast))

                        Circle()
                            .fill(accentColor.opacity(0.14 + engine.audioLevel * 0.35))
                            .frame(width: 155 + engine.audioLevel * 28, height: 155 + engine.audioLevel * 28)
                            .overlay(
                                Circle().stroke(accentColor, lineWidth: 2.5)
                            )

                        VStack(spacing: 6) {
                            Text("J.A.R.V.I.S.")
                                .font(.system(size: 20, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                            Text("TAP OR SAY \"HEY JARVIS\"")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(accentColor)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                VStack(spacing: 10) {
                    if !engine.lastHeard.isEmpty {
                        Text("> \(engine.lastHeard)")
                            .font(.system(size: 15, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(2)
                    }
                    Text(engine.lastReply)
                        .font(.system(size: 19, weight: .medium, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                        .lineLimit(3)
                }
                .padding(.bottom, 34)
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            engine.startSystem()
            withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) { spinSlow = 360 }
            withAnimation(.linear(duration: 10).repeatForever(autoreverses: false)) { spinFast = -360 }
        }
        .sheet(isPresented: $showSettings) {
            NavigationView {
                Form {
                    Section("Gemini API Key") {
                        SecureField("AIza...", text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Section("Fish Audio TTS") {
                        SecureField("Fish Audio API key", text: $fishAPIKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Reference ID", text: $fishReferenceIDInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Model", text: $fishModelInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Section("Sonos Speakers") {
                        Text("Køkken — 10.0.0.19")
                        Text("Badeværelse — 10.0.0.238")
                        Text("Gæstetoilet — 10.0.0.88")
                    }
                }
                .navigationTitle("J.A.R.V.I.S. Config")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            GeminiClient.shared.apiKey = apiKeyInput
                            FishAudioSettings.apiKey = fishAPIKeyInput
                            FishAudioSettings.referenceID = fishReferenceIDInput
                            FishAudioSettings.model = fishModelInput
                            showSettings = false
                        }
                    }
                }
            }
        }
    }
}
