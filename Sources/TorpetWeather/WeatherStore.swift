import SwiftUI
import Foundation
import ServiceManagement

struct SeriesKey: Hashable {
    let moduleID: String
    let measure: Measure
}

@MainActor
final class WeatherStore: ObservableObject {
    @Published var station: Station?
    /// Torpet El's Tuya thermometers, read from its files (TuyaArchive.swift). Empty without Torpet El.
    @Published var thermometers: [Module] = []
    /// When Torpet El last wrote its files.
    @Published var thermometersWrittenAt: Date?
    @Published var fetchedAt: Date?
    @Published var error: String?
    @Published var isLoading = false
    @Published var needsSetup = false
    @Published var showSettings = false
    @Published var language: AppLanguage = L.lang {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: L.key) }
    }

    /// Huvudserien, den som styr vänster y-axel.
    @Published var series: SeriesKey? {
        didSet {
            guard series != oldValue else { return }
            let kept = Self.pruned(compare, primary: series)
            if kept != compare { compare = kept } else { loadHistory() }
        }
    }
    /// Serier som ritas ovanpå huvudserien. Högst två enheter totalt: en till vänster, en till höger.
    @Published var compare: [SeriesKey] = [] { didSet { if compare != oldValue { loadHistory() } } }
    @Published var span: Span = .day { didSet { if span != oldValue { loadHistory() } } }
    @Published var histories: [SeriesKey: [MeasurePoint]] = [:]
    @Published var historyError: String?
    @Published var historyLoading = false
    /// Vilken temperatur menyraden visar just nu; räknas upp var sjunde minut.
    @Published private var menuIndex = 0

    let client = NetatmoClient()
    private var historyCache: [String: (points: [MeasurePoint], at: Date)] = [:]
    private var historyTask: Task<Void, Never>?
    private var started = false
    /// För ögonblicksbilder: aldrig mot nätet.
    var offline = false

    /// Netatmo-stationen skickar data var tionde minut.
    private let interval: TimeInterval = 10 * 60
    /// Menyraden växlar mellan ute och inne så här ofta.
    private let menuCycle: TimeInterval = 7 * 60

    func start() {
        guard !started else { return }
        started = true
        Task {
            needsSetup = !(await client.isConfigured)
            showSettings = needsSetup
            while true {
                await refresh()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
        Task {
            while true {
                try? await Task.sleep(for: .seconds(menuCycle))
                menuIndex += 1
            }
        }
    }

    /// Hämtar om data är äldre än `ifOlderThan` sekunder.
    func refresh(ifOlderThan age: TimeInterval = 0) async {
        if offline { return }
        // Just files on disk, so read every time, whatever Netatmo's age.
        await loadThermometers()
        if let f = fetchedAt, Date().timeIntervalSince(f) < age { return }
        guard await client.isConfigured, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let stations = try await client.stations()
            guard let s = stations.first else { throw NetatmoError.noStation }
            let previous = station.map(Self.latestMeasurement)
            station = s
            fetchedAt = Date()
            error = nil
            if series == nil, let m = s.outdoor ?? s.indoor { series = SeriesKey(moduleID: m.id, measure: .temperature) }
            // Nya mätvärden: släng dygnscachen så att grafen hänger med utan att man trycker på hämta.
            // Längre perioder behåller sin timcache; en ny tiominuterspunkt syns knappt där.
            else if let previous, Self.latestMeasurement(s) != previous {
                historyCache = historyCache.filter { !$0.key.hasSuffix("|\(Span.day.rawValue)") }
                loadHistory()
            }
        } catch NetatmoError.tokenRejected {
            error = NetatmoError.tokenRejected.errorDescription
            needsSetup = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The station's modules followed by the thermometers.
    var modules: [Module] { (station?.modules ?? []) + thermometers }

    /// True when Torpet El has written before, but not for a while: the thermometers may be out of date.
    var thermometersStale: Bool {
        thermometersWrittenAt.map { Date().timeIntervalSince($0) > TuyaArchive.staleAfter } ?? false
    }

    private func loadThermometers() async {
        let loaded = await Task.detached { TuyaArchive.load() }.value
        let previous = thermometers.compactMap(\.measuredAt).max()
        thermometers = loaded?.modules ?? []
        thermometersWrittenAt = loaded?.writtenAt
        // A new reading: the chart follows if it shows a thermometer.
        if previous != nil, thermometers.compactMap(\.measuredAt).max() != previous,
           shownSeries.contains(where: { k in thermometers.contains { $0.id == k.moduleID } }) {
            loadHistory()
        }
    }

    private static func latestMeasurement(_ s: Station) -> Date? {
        s.modules.compactMap(\.measuredAt).max()
    }

    /// Huvudseriens punkter.
    var history: [MeasurePoint] { series.flatMap { histories[$0] } ?? [] }

    /// Huvudserien följd av jämförelserna, i den ordning de valdes.
    var shownSeries: [SeriesKey] { series.map { [$0] + compare } ?? [] }

    /// Om serien kan läggas till utan att det blir en tredje enhet.
    func canCompare(_ key: SeriesKey) -> Bool {
        guard let series, key != series else { return false }
        if compare.contains(key) { return true }
        return Set(shownSeries.map(\.measure.unit) + [key.measure.unit]).count <= 2
    }

    func toggleCompare(_ key: SeriesKey) {
        if let i = compare.firstIndex(of: key) { compare.remove(at: i) }
        else if canCompare(key) { compare.append(key) }
    }

    /// Tar bort huvudserien och det som skulle ge fler än två enheter.
    private static func pruned(_ keys: [SeriesKey], primary: SeriesKey?) -> [SeriesKey] {
        guard let primary else { return [] }
        var units = [primary.measure.unit]
        return keys.filter { k in
            guard k != primary else { return false }
            if units.contains(k.measure.unit) { return true }
            if units.count < 2 { units.append(k.measure.unit); return true }
            return false
        }
    }

    private static func cacheKey(_ k: SeriesKey, _ span: Span) -> String {
        "\(k.moduleID)|\(k.measure.rawValue)|\(span.rawValue)"
    }

    func loadHistory(force: Bool = false) {
        if offline { return }
        guard station != nil, series != nil else { return }
        let modules = self.modules
        let span = self.span
        // Dygnet hämtas om efter 10 min, längre perioder efter en timme.
        let maxAge: TimeInterval = span == .day ? 600 : 3600
        var found: [SeriesKey: [MeasurePoint]] = [:]
        var missing: [(SeriesKey, Module)] = []
        for key in shownSeries {
            let module = modules.first { $0.id == key.moduleID }
            // A thermometer's history is read from disk every time: it's cheap, and always current.
            if !force, module?.kind != .tuya, let c = historyCache[Self.cacheKey(key, span)], Date().timeIntervalSince(c.at) < maxAge {
                found[key] = c.points
            } else if let module {
                missing.append((key, module))
            }
        }
        historyTask?.cancel()
        if missing.isEmpty {
            histories = found
            historyError = nil
            historyLoading = false
            return
        }
        historyLoading = true
        let client = self.client
        historyTask = Task {
            var result = found
            var firstError: String?
            await withTaskGroup(of: (SeriesKey, Result<[MeasurePoint], Error>).self) { group in
                for (key, module) in missing {
                    group.addTask {
                        if module.kind == .tuya {
                            return (key, .success(TuyaArchive.history(module.id, measure: key.measure, span: span)))
                        }
                        do { return (key, .success(try await client.measure(key.measure, module: module, span: span))) }
                        catch { return (key, .failure(error)) }
                    }
                }
                for await (key, r) in group {
                    switch r {
                    case .success(let points):
                        result[key] = points
                        if !thermometers.contains(where: { $0.id == key.moduleID }) {
                            historyCache[Self.cacheKey(key, span)] = (points, Date())
                        }
                    case .failure(let error):
                        firstError = firstError ?? error.localizedDescription
                    }
                }
            }
            guard !Task.isCancelled else { return }
            histories = result
            historyError = firstError
            historyLoading = false
        }
    }

    func saveCredentials(clientID: String, clientSecret: String, refreshToken: String) async {
        let c = Credentials(clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                            clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines),
                            refreshToken: refreshToken.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            try await client.configure(c)
            needsSetup = false
            showSettings = false
            historyCache = [:]
            await refresh()
            loadHistory(force: true)
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Menyraden

    /// Temperatur för menyraden: (SF Symbol, värde). Växlar mellan ute och inne, ute först.
    private var menuParts: [(icon: String, value: String)] {
        guard let s = station else { return [] }
        var parts: [(icon: String, value: String)] = []
        if let t = s.outdoor?.number("Temperature") { parts.append(("tree", Fmt.deg(t))) }
        if let t = s.indoor?.number("Temperature") { parts.append(("house", Fmt.deg(t))) }
        guard !parts.isEmpty else { return [] }
        return [parts[menuIndex % parts.count]]
    }

    private var menuFallback: String {
        station == nil ? (needsSetup ? "TorpetWeather –" : "TorpetWeather …") : "TorpetWeather –"
    }

    /// Menyraden visar inte symboler inuti Text, så etiketten ritas som en mallbild
    /// (template) som systemet färgar för ljust/mörkt läge.
    var menuLabel: some View {
        let parts = menuParts
        return Group {
            if parts.isEmpty {
                Text(menuFallback)
            } else if let img = Self.menuImage(parts) {
                Image(nsImage: img)
            } else {
                Text(menuTitle)
            }
        }
    }

    private static func menuImage(_ parts: [(icon: String, value: String)]) -> NSImage? {
        let view = HStack(spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                HStack(spacing: 3) {
                    Image(systemName: p.icon)
                    Text(p.value).monospacedDigit().lineLimit(1).fixedSize()
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.black)
        .padding(.vertical, 1)
        .fixedSize()
        let r = ImageRenderer(content: view)
        r.scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let img = r.nsImage else { return nil }
        img.isTemplate = true
        return img
    }

    var menuTitle: String {
        let parts = menuParts
        return parts.isEmpty ? menuFallback : parts.map { "[\($0.icon)] \($0.value)" }.joined(separator: "  ")
    }

    // MARK: Starta vid inloggning

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                self.error = L.t("Kunde inte ändra start vid inloggning: ", "Couldn't change launch at login: ") + error.localizedDescription
            }
            objectWillChange.send()
        }
    }
}
