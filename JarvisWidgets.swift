import Foundation
import EventKit
import Combine
import UIKit

// MARK: - Live Weather (Open-Meteo, free, no API key needed)
struct JarvisWeather: Equatable {
    let temperatureC: Int
    let condition: String
    let symbolName: String
}

@MainActor
final class JarvisEnvironmentMonitor: ObservableObject {
    static let shared = JarvisEnvironmentMonitor()

    @Published var currentTimeString: String = ""
    @Published var currentDateString: String = ""
    @Published var weather: JarvisWeather? = nil
    @Published var upcomingEvents: [EKEvent] = []
    @Published var isNightDimmed: Bool = false
    @Published var manualNightOverride: Bool = false

    private let eventStore = EKEventStore()
    private var clockTimer: Timer?
    private var weatherTimer: Timer?

    // Slagelse, Denmark coordinates
    private let latitude = 55.4028
    private let longitude = 11.3546

    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        updateClock()
        evaluateNightMode()

        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateClock()
                self?.evaluateNightMode()
            }
        }

        Task { await fetchWeather() }
        weatherTimer?.invalidate()
        weatherTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { await self?.fetchWeather() }
        }

        requestCalendarAccessAndLoad()
    }

    func toggleNightMode(_ enabled: Bool) {
        manualNightOverride = enabled
        evaluateNightMode()
    }

    private func evaluateNightMode() {
        let hour = Calendar.current.component(.hour, from: Date())
        let autoNight = (hour >= 22 || hour < 7)
        isNightDimmed = manualNightOverride || autoNight
    }

    private func updateClock() {
        let now = Date()
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm"
        currentTimeString = timeFmt.string(from: now)

        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: JarvisLanguageManager.shared.current == .danish ? "da_DK" : "en_US")
        dateFmt.dateFormat = "EEEE, d MMM"
        currentDateString = dateFmt.string(from: now).uppercased()
    }

    func fetchWeather() async {
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=\(latitude)&longitude=\(longitude)&current=temperature_2m,weather_code&timezone=Europe%2FCopenhagen"
        guard let url = URL(string: urlString) else { return }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let current = json["current"] as? [String: Any],
                  let temp = current["temperature_2m"] as? Double,
                  let code = current["weather_code"] as? Int else { return }

            let (desc, icon) = mapWeatherCode(code)
            self.weather = JarvisWeather(
                temperatureC: Int(round(temp)),
                condition: desc,
                symbolName: icon
            )
        } catch {
            // Silently keep previous weather value
        }
    }

    private func mapWeatherCode(_ code: Int) -> (String, String) {
        let isDa = JarvisLanguageManager.shared.current == .danish
        switch code {
        case 0: return (isDa ? "Klart" : "Clear", "sun.max.fill")
        case 1, 2: return (isDa ? "Delvist skyet" : "Partly Cloudy", "cloud.sun.fill")
        case 3: return (isDa ? "Overskyet" : "Overcast", "cloud.fill")
        case 45, 48: return (isDa ? "Tåge" : "Fog", "cloud.fog.fill")
        case 51...67: return (isDa ? "Regn" : "Rain", "cloud.rain.fill")
        case 71...77: return (isDa ? "Sne" : "Snow", "cloud.snow.fill")
        case 80...82: return (isDa ? "Byger" : "Showers", "cloud.heavyrain.fill")
        case 95...99: return (isDa ? "Torden" : "Storm", "cloud.bolt.rain.fill")
        default: return (isDa ? "Vejr" : "Weather", "cloud.fill")
        }
    }

    func requestCalendarAccessAndLoad() {
        if #available(iOS 17.0, *) {
            eventStore.requestFullAccessToEvents { [weak self] granted, _ in
                Task { @MainActor in
                    guard granted else { return }
                    self?.loadTodayEvents()
                }
            }
        } else {
            eventStore.requestAccess(to: .event) { [weak self] granted, _ in
                Task { @MainActor in
                    guard granted else { return }
                    self?.loadTodayEvents()
                }
            }
        }
    }

    func loadTodayEvents() {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = eventStore.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
        self.upcomingEvents = Array(events.prefix(3))
    }
}
