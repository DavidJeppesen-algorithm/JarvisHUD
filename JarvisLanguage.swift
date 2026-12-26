import Foundation
import SwiftUI

enum JarvisLanguage: String, CaseIterable, Identifiable {
    case english = "en"
    case danish = "da"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .english: return "EN"
        case .danish: return "DA"
        }
    }

    var fullName: String {
        switch self {
        case .english: return "English"
        case .danish: return "Dansk"
        }
    }

    /// Locale for Apple Speech / dictation if your HUD uses on-device speech input
    var speechLocaleIdentifier: String {
        switch self {
        case .english: return "en-US"
        case .danish: return "da-DK"
        }
    }

    /// System instruction injected into Gemini so Jarvis thinks and replies in the chosen language
    var promptInstruction: String {
        switch self {
        case .english:
            return "Always respond in natural English while keeping Jarvis's exact calm, dry, helpful personality and all existing capabilities."
        case .danish:
            return "Svar altid på naturligt dansk, mens du bevarer Jarvis's rolige, let tørre og hjælpsomme personlighed samt alle eksisterende funktioner."
        }
    }
}

@MainActor
final class JarvisLanguageManager: ObservableObject {
    static let shared = JarvisLanguageManager()

    private let storageKey = "JarvisHUD.selectedLanguage"

    @Published var current: JarvisLanguage {
        didSet {
            UserDefaults.standard.set(current.rawValue, forKey: storageKey)
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: storageKey) ?? JarvisLanguage.english.rawValue
        self.current = JarvisLanguage(rawValue: saved) ?? .english
    }

    /// Append this to your existing Jarvis system prompt right before sending to Gemini
    func applyLanguage(to baseSystemPrompt: String) -> String {
        "\(baseSystemPrompt)\n\n\(current.promptInstruction)"
    }
}

/// Drop `JarvisLanguagePicker()` anywhere inside your HUD view
struct JarvisLanguagePicker: View {
    @ObservedObject private var langManager = JarvisLanguageManager.shared

    var body: some View {
        Picker("Language", selection: $langManager.current) {
            ForEach(JarvisLanguage.allCases) { lang in
                Text(lang.label).tag(lang)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 100)
    }
}
