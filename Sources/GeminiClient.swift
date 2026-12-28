import Foundation

struct GeminiHUDSection: Identifiable, Hashable {
    let id = UUID()
    let heading: String
    let items: [String]
}

struct GeminiHUDSource: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let urlString: String
}

struct GeminiHUDCard: Equatable {
    let title: String
    let subtitle: String
    let spokenSummary: String
    let sections: [GeminiHUDSection]
    let sources: [GeminiHUDSource]
}

struct GeminiTurnResult {
    let spokenReply: String
    let card: GeminiHUDCard?
}

final class GeminiClient {
    static let shared = GeminiClient()

    var apiKey: String {
        get { UserDefaults.standard.string(forKey: "gemini_api_key") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "gemini_api_key") }
    }

    private let candidateModels = [
        "gemini-3.5-flash-lite",
        "gemini-3.8-flash",
        "gemini-4-neon"
    ]

    // Rolling short-term memory (last 6 turns = up to 12 messages)
    private var conversationHistory: [[String: Any]] = []
    private let maxHistoryMessages = 12

    func clearMemory() {
        conversationHistory.removeAll()
    }

    private let baseSystemInstruction = """
    You are J.A.R.V.I.S., a fast, dry-witted AI home butler running on a wall-mounted iPad terminal. Address the user as "sir".
    Always respond with valid JSON matching this exact schema:
    {
      "spoken": "1 to 2 crisp, natural sentences max for voice output.",
      "title": "Short card title",
      "subtitle": "Optional brief context or key stats (e.g. prep/bake time or quick overview)",
      "sections": [
        {
          "heading": "Section name (e.g. Ingredients, Steps, Key Points)",
          "items": ["Concise item 1", "Concise item 2"]
        }
      ]
    }
    For recipes, how-tos, guides, or explanations, put full details in sections and keep "spoken" brief (tell sir what is now displayed on the screen).
    For simple chat or quick facts, keep "spoken" concise and leave "sections" empty.
    Do not wrap JSON in markdown fences.
    """

    @MainActor
    private func localized(_ en: String, _ da: String) -> String {
        JarvisLanguageManager.shared.current == .danish ? da : en
    }

    private func makeEndpointURL(model: String, apiKey: String) -> URL? {
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")
        components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        return components?.url
    }

    func askDetailed(_ prompt: String) async -> GeminiTurnResult {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            let msg = await localized(
                "Please tap the gear icon in the top corner to enter your Gemini API key, sir.",
                "Tryk venligst på tandhjulet i øverste hjørne for at indtaste din Gemini API-nøgle, sir."
            )
            return GeminiTurnResult(spokenReply: msg, card: nil)
        }

        let activeSystemInstruction = await MainActor.run {
            JarvisLanguageManager.shared.applyLanguage(to: self.baseSystemInstruction)
        }

        let userTurn: [String: Any] = ["role": "user", "parts": [["text": prompt]]]
        var contents = conversationHistory
        contents.append(userTurn)

        let responseSchema: [String: Any] = [
            "type": "OBJECT",
            "properties": [
                "spoken": ["type": "STRING"],
                "title": ["type": "STRING"],
                "subtitle": ["type": "STRING"],
                "sections": [
                    "type": "ARRAY",
                    "items": [
                        "type": "OBJECT",
                        "properties": [
                            "heading": ["type": "STRING"],
                            "items": [
                                "type": "ARRAY",
                                "items": ["type": "STRING"]
                            ]
                        ],
                        "required": ["heading", "items"]
                    ]
                ]
            ],
            "required": ["spoken", "title", "subtitle", "sections"]
        ]

        let payload: [String: Any] = [
            "systemInstruction": ["parts": [["text": activeSystemInstruction]]],
            "contents": contents,
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": responseSchema
            ]
        ]

        let bodyData: Data
        do {
            bodyData = try JSONSerialization.data(withJSONObject: payload)
        } catch {
            let msg = await localized(
                "Could not encode the request, sir.",
                "Kunne ikke klargøre forespørgslen, sir."
            )
            return GeminiTurnResult(spokenReply: msg, card: nil)
        }

        var hitOverload = false
        var lastNetworkError: NSError?

        for model in candidateModels {
            guard let url = makeEndpointURL(model: model, apiKey: key) else { continue }

            let maxAttemptsForModel = 2
            for attempt in 0..<maxAttemptsForModel {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 20.0
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData

                do {
                    let (data, response) = try await URLSession.shared.data(for: req)
                    guard let httpResponse = response as? HTTPURLResponse else { continue }

                    if httpResponse.statusCode == 503 || httpResponse.statusCode == 429 {
                        hitOverload = true
                        if attempt + 1 < maxAttemptsForModel {
                            let jitterMs = UInt64.random(in: 150...450)
                            let backoffNs = UInt64(attempt + 1) * 600_000_000 + jitterMs * 1_000_000
                            try? await Task.sleep(nanoseconds: backoffNs)
                            continue
                        }
                        break
                    }

                    guard (200..<300).contains(httpResponse.statusCode) else {
                        let msg = await localized(
                            "Gemini returned an error (code \(httpResponse.statusCode)), sir.",
                            "Gemini returnerede en fejl (kode \(httpResponse.statusCode)), sir."
                        )
                        return GeminiTurnResult(spokenReply: msg, card: nil)
                    }

                    guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let candidates = json["candidates"] as? [[String: Any]],
                          let firstCandidate = candidates.first,
                          let content = firstCandidate["content"] as? [String: Any],
                          let parts = content["parts"] as? [[String: Any]],
                          let rawText = parts.compactMap({ $0["text"] as? String }).first else {
                        continue
                    }

                    let cleanedJSON = stripCodeFences(rawText)

                    // Save turn to rolling memory
                    let modelTurn: [String: Any] = ["role": "model", "parts": [["text": cleanedJSON]]]
                    conversationHistory.append(userTurn)
                    conversationHistory.append(modelTurn)
                    if conversationHistory.count > maxHistoryMessages {
                        conversationHistory.removeFirst(conversationHistory.count - maxHistoryMessages)
                    }

                    if let jsonData = cleanedJSON.data(using: .utf8),
                       let parsed = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                        let spoken = ((parsed["spoken"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = ((parsed["title"] as? String) ?? "J.A.R.V.I.S.")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let subtitle = ((parsed["subtitle"] as? String) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)

                        var parsedSections: [GeminiHUDSection] = []
                        if let rawSections = parsed["sections"] as? [[String: Any]] {
                            for sec in rawSections {
                                let heading = ((sec["heading"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                let items = ((sec["items"] as? [String]) ?? [])
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .filter { !$0.isEmpty }
                                if !heading.isEmpty && !items.isEmpty {
                                    parsedSections.append(GeminiHUDSection(heading: heading, items: items))
                                }
                            }
                        }

                        let finalSpoken = spoken.isEmpty
                            ? (subtitle.isEmpty ? title : subtitle)
                            : spoken

                        let card: GeminiHUDCard? = parsedSections.isEmpty
                            ? nil
                            : GeminiHUDCard(
                                title: title,
                                subtitle: subtitle,
                                spokenSummary: finalSpoken,
                                sections: parsedSections,
                                sources: []
                            )

                        return GeminiTurnResult(spokenReply: finalSpoken, card: card)
                    }

                    let fallbackText = cleanedJSON.trimmingCharacters(in: .whitespacesAndNewlines)
                    return GeminiTurnResult(spokenReply: fallbackText, card: nil)
                } catch let error as NSError where error.domain == NSURLErrorDomain {
                    lastNetworkError = error
                    if attempt + 1 < maxAttemptsForModel {
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        continue
                    }
                } catch {
                    break
                }
            }
        }

        if hitOverload {
            let msg = await localized(
                "The AI servers are experiencing high demand right now, sir. Please try again in a moment.",
                "AI-serverne har høj belastning lige nu, sir. Prøv igen om et øjeblik."
            )
            return GeminiTurnResult(spokenReply: msg, card: nil)
        }

        if let netErr = lastNetworkError {
            let msg = await localized(
                "I couldn't reach Gemini right now: \(netErr.localizedDescription), sir.",
                "Jeg kunne ikke nå Gemini lige nu: \(netErr.localizedDescription), sir."
            )
            return GeminiTurnResult(spokenReply: msg, card: nil)
        }

        let msg = await localized(
            "Gemini returned a response I couldn't read, sir.",
            "Gemini returnerede et svar, jeg ikke kunne læse, sir."
        )
        return GeminiTurnResult(spokenReply: msg, card: nil)
    }

    func ask(_ prompt: String) async -> String {
        await askDetailed(prompt).spokenReply
    }

    private func stripCodeFences(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```json") {
            s = String(s.dropFirst(7))
        } else if s.hasPrefix("```") {
            s = String(s.dropFirst(3))
        }
        if s.hasSuffix("```") {
            s = String(s.dropLast(3))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
