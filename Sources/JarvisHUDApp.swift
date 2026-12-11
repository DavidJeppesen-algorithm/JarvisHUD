import SwiftUI

@main
struct JarvisHUDApp: App {
    var body: some Scene {
        WindowGroup {
            HUDView()
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
