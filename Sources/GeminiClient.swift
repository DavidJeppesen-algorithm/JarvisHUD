import Foundation

final class GeminiClient {
    static let shared = GeminiClient()

    var apiKey: String {
        get { UserDefaults.standard.string(forKey: "gemini_api_key") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "gemini_api_key") }
    }

    private let systemInstruction = """
    You are J.A.R.V.I.S., a fast, dry-witted British AI home butler. Address the user as "sir".
    Keep spoken answers crisp, natural, and under 2 short sentences unless asked for detail.
    """

    func ask(_ prompt: String) async -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            return "Please tap the gear icon in the top corner to enter your Gemini API key, sir."
        }
        var components = URLComponents(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        components?.queryItems = [URLQueryItem(name: "key", value: key)]
        guard let url = components?.url else {
            return "Invalid API endpoint, sir."
        }

        let payload: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemInstruction]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 20.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let httpResponse = response as? HTTPURLResponse else {
                return "Gemini returned an invalid response, sir."
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                let rawError = String(data: data, encoding: .utf8) ?? ""
                return "Gemini returned HTTP \(httpResponse.statusCode): \(rawError), sir."
            }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let candidates = json["candidates"] as? [[String: Any]],
               let content = candidates.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]],
               let text = parts.compactMap({ $0["text"] as? String }).first,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return "I received an empty response from the server, sir."
        } catch let error as NSError where error.domain == NSURLErrorDomain {
            return "I couldn't reach Gemini right now: \(error.localizedDescription), sir."
        } catch {
            return "Gemini returned a response I couldn't read, sir."
        }
    }
}
