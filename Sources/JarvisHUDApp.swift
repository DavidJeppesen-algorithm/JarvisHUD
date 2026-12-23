import SwiftUI
import UIKit

@main
struct JarvisHUDApp: App {
    @StateObject private var voiceEngine = VoiceEngine()

    init() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    var body: some Scene {
        WindowGroup {
            HUDView(voiceEngine: voiceEngine)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
