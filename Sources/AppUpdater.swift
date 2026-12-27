import Foundation

enum AppUpdater {
    static let sourceURL = URL(
        string: "https://davidjeppesen-algorithm.github.io/JarvisHUD/altstore-source.json"
    )!

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static func fetchLatestVersion() async -> String? {
        guard let (data, _) = try? await URLSession.shared.data(from: sourceURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["apps"] as? [[String: Any]],
              let app = apps.first,
              let versions = app["versions"] as? [[String: Any]],
              let latest = versions.first?["version"] as? String else {
            return nil
        }

        return latest
    }
}
