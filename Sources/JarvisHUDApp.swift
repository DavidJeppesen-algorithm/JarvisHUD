import SwiftUI
import UIKit

@main
struct JarvisHUDApp: App {
    init() {
        UIApplication.shared.isIdleTimerDisabled = true
    }

    var body: some Scene {
        WindowGroup {
            HUDView()
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
