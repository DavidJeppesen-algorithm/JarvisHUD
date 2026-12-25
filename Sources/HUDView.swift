import SwiftUI

struct HUDView: View {
    @ObservedObject var voiceEngine: VoiceEngine
    @State private var showSettings = false
    @State private var showPlaylistSidebar = false
    @State private var showHuePanel = false
    @State private var geminiKeyInput = ""
    @State private var fishKeyInput = ""
    @State private var fishRefInput = ""
    @State private var hueBridgeIPInput = ""
    @State private var hueAppKeyInput = ""
    @State private var musicProviderInput = "Spotify"
    @State private var speakersInput = "Kitchen, Badeværelse, Gæstetoilet"
    @State private var latestVersion: String? = nil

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

                if showHuePanel {
                    hueRoomControlPanel
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else if let card = voiceEngine.activeCard {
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
            .animation(.easeOut(duration: 0.22), value: showHuePanel)
            .animation(.easeOut(duration: 0.22), value: voiceEngine.activeCard != nil)

            if showPlaylistSidebar {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.24)) {
                            showPlaylistSidebar = false
                        }
                    }
                    .transition(.opacity)
            }

            HStack(spacing: 0) {
                if showPlaylistSidebar {
                    playlistSidebar
                        .transition(.move(edge: .leading))
                }
                Spacer()
            }
            .ignoresSafeArea(edges: .vertical)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            loadSettingsInputs()
            voiceEngine.startSystem()
            voiceEngine.loadPlaylists()
            Task {
                latestVersion = await AppUpdater.fetchLatestVersion()
            }
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
    }

    private var hudHeader: some View {
        HStack(spacing: 10) {
            Button(action: {
                voiceEngine.loadPlaylists()
                withAnimation(.easeInOut(duration: 0.24)) {
                    showPlaylistSidebar.toggle()
                }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 13, weight: .semibold))
                    Text("PLAYLISTS")
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .tracking(1.1)
                }
                .foregroundColor(.cyan)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                )
                .cornerRadius(6)
            }

            Button(action: {
                voiceEngine.loadHueRooms()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHuePanel.toggle()
                }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("HUE")
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .tracking(1.1)
                }
                .foregroundColor(showHuePanel ? .black : .cyan)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(showHuePanel ? Color.cyan : Color.black.opacity(0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                )
                .cornerRadius(6)
            }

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

            Button(action: {
               let sourceURL = "https://davidjeppesen-algorithm.github.io/JarvisHUD/altstore-source.json"
                if let url = URL(string: "altstore-classic://source?url=\(sourceURL)") {
                    UIApplication.shared.open(url)
                }
            }) {
                HStack(spacing: 5) {
                    Text("v\(AppUpdater.currentVersion)")
                    if let latest = latestVersion, latest != AppUpdater.currentVersion {
                        Text("• UPDATE (\(latest))")
                            .foregroundColor(.green)
                    } else {
                        Text("• UPDATE")
                    }
                }
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundColor(.cyan.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            (latestVersion != nil && latestVersion != AppUpdater.currentVersion)
                                ? Color.green.opacity(0.6)
                                : Color.cyan.opacity(0.4),
                            lineWidth: 1
                        )
                )
                .cornerRadius(6)
            }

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

    private var hueRoomControlPanel: some View {
        let activeRoom = voiceEngine.hueRooms.first(where: { $0.id == voiceEngine.selectedHueRoomID })
            ?? voiceEngine.hueRooms.first

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PHILIPS HUE // ROOMS")
                        .font(.system(.title3, design: .monospaced).weight(.bold))
                        .foregroundColor(.cyan)
                    Text(voiceEngine.hueStatusMessage.isEmpty ? "Choose a room and adjust lights" : voiceEngine.hueStatusMessage)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.white.opacity(0.7))
                }

                Spacer()

                Button(action: { voiceEngine.loadHueRooms() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.cyan)
                        .padding(8)
                }

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showHuePanel = false
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark")
                        Text("DONE")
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

            // Room chooser
            VStack(alignment: .leading, spacing: 8) {
                Text("SELECT ROOM")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundColor(.cyan)

                if voiceEngine.hueRooms.isEmpty {
                    Text("No rooms loaded yet. Add your Hue Bridge IP & App Key in Settings, then tap refresh.")
                        .font(.system(.body, design: .rounded))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.vertical, 6)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(voiceEngine.hueRooms) { room in
                                let selected = activeRoom?.id == room.id
                                Button(action: {
                                    voiceEngine.selectedHueRoomID = room.id
                                }) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(room.name)
                                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                        Text(room.isOn ? "ON • \(Int(round(room.brightness)))%" : "OFF")
                                            .font(.system(.caption2, design: .monospaced))
                                    }
                                    .foregroundColor(selected ? .black : .white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(selected ? Color.cyan : Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color.cyan.opacity(selected ? 0.9 : 0.25), lineWidth: 1)
                                    )
                                    .cornerRadius(10)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            // Power & Brightness controls
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    Button(action: { voiceEngine.setHuePower(on: true) }) {
                        HStack(spacing: 8) {
                            Image(systemName: "power")
                            Text("TURN LIGHTS ON")
                        }
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.cyan)
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Button(action: { voiceEngine.setHuePower(on: false) }) {
                        HStack(spacing: 8) {
                            Image(systemName: "power")
                            Text("TURN LIGHTS OFF")
                        }
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.white.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.cyan.opacity(0.35), lineWidth: 1)
                        )
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 14) {
                    Button(action: { voiceEngine.adjustHueBrightness(delta: -15) }) {
                        HStack(spacing: 8) {
                            Image(systemName: "sun.min.fill")
                            Text("LOWER BRIGHTNESS")
                        }
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundColor(.cyan)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.cyan.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                        )
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)

                    Button(action: { voiceEngine.adjustHueBrightness(delta: 15) }) {
                        HStack(spacing: 8) {
                            Image(systemName: "sun.max.fill")
                            Text("HIGHER BRIGHTNESS")
                        }
                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        .foregroundColor(.cyan)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.cyan.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.cyan.opacity(0.45), lineWidth: 1)
                        )
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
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

    private var playlistSidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("PLAYLISTS")
                    .font(.system(.headline, design: .monospaced).weight(.bold))
                    .tracking(1.5)
                    .foregroundColor(.cyan)

                Spacer()

                Button(action: { voiceEngine.loadPlaylists() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.cyan)
                        .padding(6)
                }

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        showPlaylistSidebar = false
                    }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("SPEAKER")
                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                    .foregroundColor(.white.opacity(0.6))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SonosController.shared.zones) { zone in
                            let isSelected = voiceEngine.selectedSpeakerIP == zone.ip
                            Button(action: {
                                voiceEngine.selectedSpeakerIP = zone.ip
                            }) {
                                Text(zone.displayName)
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    .foregroundColor(isSelected ? .black : .cyan)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(isSelected ? Color.cyan : Color.cyan.opacity(0.12))
                                    .cornerRadius(6)
                            }
                        }
                    }
                }
            }

            Rectangle()
                .fill(Color.cyan.opacity(0.25))
                .frame(height: 1)

            if voiceEngine.sonosFavorites.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No playlists found yet.")
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .foregroundColor(.white.opacity(0.85))
                    Text("Add your Spotify playlists to Favorites in the Sonos app, then tap the refresh icon.")
                        .font(.system(.caption, design: .rounded))
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(.top, 8)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(voiceEngine.sonosFavorites) { favorite in
                            Button(action: {
                                voiceEngine.playPlaylist(favorite)
                                withAnimation(.easeInOut(duration: 0.24)) {
                                    showPlaylistSidebar = false
                                }
                            }) {
                                HStack(spacing: 10) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(.cyan)
                                    Text(favorite.title)
                                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                                        .foregroundColor(.white.opacity(0.95))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(12)
                                .background(Color.white.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(Color.cyan.opacity(0.22), lineWidth: 1)
                                )
                                .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .padding(.top, 42)
        .padding(.horizontal, 18)
        .padding(.bottom, 22)
        .frame(width: 310)
        .frame(maxHeight: .infinity)
        .background(Color(red: 0.02, green: 0.05, blue: 0.09).opacity(0.96))
        .overlay(
            Rectangle()
                .fill(Color.cyan.opacity(0.35))
                .frame(width: 1),
            alignment: .trailing
        )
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
                Section(header: Text("Philips Hue")) {
                    TextField("Hue Bridge IP (e.g. 10.0.0.50)", text: $hueBridgeIPInput)
                    SecureField("Hue App Key", text: $hueAppKeyInput)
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
                        HueSettings.bridgeIP = hueBridgeIPInput
                        HueSettings.appKey = hueAppKeyInput
                        let cleanProvider = musicProviderInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        MusicSettings.defaultProvider = cleanProvider.isEmpty ? "Spotify" : cleanProvider
                        MusicSettings.rawSpeakersText = speakersInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        showSettings = false
                        voiceEngine.loadHueRooms()
                    }
                }
            }
        }
    }

    private func loadSettingsInputs() {
        geminiKeyInput = GeminiClient.shared.apiKey
        fishKeyInput = FishAudioSettings.apiKey
        fishRefInput = FishAudioSettings.referenceID
        hueBridgeIPInput = HueSettings.bridgeIP
        hueAppKeyInput = HueSettings.appKey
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

enum AppUpdater {
    // Replace with your real GitHub Pages URL for altstore-source.json
    static let sourceURL = URL(string: "https://YOUR_GITHUB_USERNAME.github.io/YOUR_REPO/altstore-source.json")!

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static func fetchLatestVersion() async -> String? {
        guard let (data, _) = try? await URLSession.shared.data(from: sourceURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let versions = apps.first?["versions"] as? [[String: Any]],
              let latest = versions.first?["version"] as? String else {
            return nil
        }
        return latest
    }

    static func openUpdaterInAltStore() {
        let encoded = sourceURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sourceURL.absoluteString
        if let url = URL(string: "altstore-classic://source?url=\(encoded)") {
            UIApplication.shared.open(url)
        }
    }
}
