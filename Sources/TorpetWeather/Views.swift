import Charts
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: WeatherStore
    /// Av för ögonblicksbilder: ImageRenderer ritar inte innehållet i en ScrollView.
    var scrollable = true
    @State private var contentHeight: CGFloat = 0
    /// Höjd som grafen fått utöver sin grundhöjd, tagen ur det som blir över på skärmen.
    @State private var chartExtra: CGFloat = 0
    /// Så högt som skärmen tillåter, med plats för rubrik och sidfot.
    private var maxHeight: CGFloat { max((NSScreen.main?.visibleFrame.height ?? 800) - 140, 300) }

    var body: some View {
        VStack(spacing: 0) {
            Header(store: store)
            Divider()
            if scrollable {
                // En ScrollView i menyradsfönstret saknar egen höjd och krymper till noll, så höjden mäts.
                ScrollView {
                    content.padding(14)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: HeightKey.self, value: g.size.height)
                        })
                }
                .frame(height: min(max(contentHeight, 60), maxHeight))
                .onPreferenceChange(HeightKey.self) { h in
                    contentHeight = h
                    // Grafen växer in i det som blir över, men aldrig så att det börjar scrolla.
                    // (h - chartExtra) beror inte av chartExtra, så det svänger inte.
                    let extra = min(max(maxHeight - (h - chartExtra), 0), 140).rounded(.down)
                    if abs(extra - chartExtra) >= 1 { chartExtra = extra }
                }
            } else {
                content.padding(14)
            }
            Divider()
            Footer(store: store)
        }
        .frame(width: 440)
        .id(store.language)   // ritar om allt när språket byts
        .task { await store.refresh(ifOlderThan: 120) }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let e = store.error {
                Label(e, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.showSettings || store.needsSetup {
                SettingsView(store: store)
            } else if let s = store.station {
                Overview(station: s)
                // Två kolumner: utomhus (med regn/vind) till vänster, inomhus till höger, som i översikten.
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 10) {
                        ForEach(s.modules.filter { $0.kind != .indoor && $0.kind != .extraIndoor }) { ModuleCard(module: $0) }
                    }
                    VStack(spacing: 10) {
                        ForEach(s.modules.filter { $0.kind == .indoor || $0.kind == .extraIndoor }) { ModuleCard(module: $0) }
                    }
                }
                // Termometrarna sida vid sida under kolumnerna, i samma bredd som dem.
                if !store.thermometers.isEmpty {
                    Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                        ForEach(Array(stride(from: 0, to: store.thermometers.count, by: 2)), id: \.self) { i in
                            GridRow(alignment: .top) {
                                ModuleCard(module: store.thermometers[i])
                                if i + 1 < store.thermometers.count {
                                    ModuleCard(module: store.thermometers[i + 1])
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                                }
                            }
                        }
                    }
                    if store.thermometersStale, let w = store.thermometersWrittenAt {
                        Label(L.t("Torpet El har inte uppdaterat termometrarna sedan \(Fmt.time(w)).",
                                  "Torpet El hasn't updated the thermometers since \(Fmt.time(w))."),
                              systemImage: "clock.badge.exclamationmark")
                            .font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HistoryView(store: store, station: s, extraHeight: scrollable ? chartExtra : 60)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(30)
            }
        }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct Header: View {
    @ObservedObject var store: WeatherStore

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.station?.name ?? "TorpetWeather").font(.headline)
                if let s = store.station {
                    let place = [s.city, s.altitude.map { "\(Int($0)) " + L.t("m ö.h.", "m a.s.l.") }].compactMap { $0 }.joined(separator: " · ")
                    let measured = (s.outdoor ?? s.indoor)?.measuredAt.map { L.t("Mätt ", "Measured ") + Fmt.time($0) } ?? ""
                    Text([place, measured].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if store.isLoading { ProgressView().controlSize(.small) }
            Button { Task { await store.refresh(); store.loadHistory(force: true) } } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless).help(L.t("Hämta nu", "Refresh now"))
            Button { store.showSettings.toggle() } label: {
                Image(systemName: store.showSettings ? "xmark.circle" : "gearshape")
            }
            .buttonStyle(.borderless).help(L.t("Inställningar", "Settings"))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

private struct Footer: View {
    @ObservedObject var store: WeatherStore

    var body: some View {
        HStack {
            if let f = store.fetchedAt {
                Text(L.t("Hämtad ", "Fetched ") + Fmt.ago(f)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L.t("Avsluta", "Quit")) { NSApp.terminate(nil) }.buttonStyle(.borderless).font(.caption)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }
}

private struct Overview: View {
    let station: Station

    var body: some View {
        HStack(spacing: 0) {
            big(L.t("Ute", "Outdoor"), station.outdoor, icon: "tree")
            Divider().frame(height: 54)
            big(L.t("Inne", "Indoor"), station.indoor, icon: "house")
        }
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func big(_ title: String, _ m: Module?, icon: String) -> some View {
        VStack(spacing: 2) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(Fmt.deg(m?.number("Temperature")))
                    .font(.system(size: 34, weight: .medium, design: .rounded)).monospacedDigit()
                Text(Fmt.trend(m?.values["temp_trend"]?.string)).font(.title3).foregroundStyle(.secondary)
            }
            if let m, let lo = m.number("min_temp"), let hi = m.number("max_temp") {
                Text("\(Fmt.deg(lo)) – \(Fmt.deg(hi))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ModuleCard: View {
    let module: Module

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(Fmt.moduleTitle(module), systemImage: Fmt.moduleIcon(module)).font(.subheadline.weight(.semibold))
                Spacer()
                if !module.reachable { Image(systemName: "wifi.slash").foregroundStyle(.orange) }
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                ForEach(module.rows) { r in
                    GridRow {
                        Text(r.label).foregroundStyle(.secondary).fixedSize()
                        Text(r.value).monospacedDigit().gridColumnAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.caption)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Historik

private struct HistoryView: View {
    @ObservedObject var store: WeatherStore
    let station: Station
    /// I det stora fönstret fyller grafen all plats; i popovern öppnar ett klick på den det stora fönstret.
    var big = false
    /// Extra höjd för grafen i popovern, när skärmen har plats.
    var extraHeight: CGFloat = 0

    private var options: [(SeriesKey, String)] {
        store.modules.flatMap { m in
            Measure.available(for: m).map { (SeriesKey(moduleID: m.id, measure: $0), Self.title(m, $0)) }
        }
    }

    /// "Ute · Temperatur", men bara "Regn" för regnmätaren.
    static func title(_ m: Module, _ measure: Measure) -> String {
        let t = Fmt.moduleTitle(m)
        return t == measure.label ? t : "\(t) · \(measure.label)"
    }

    var body: some View {
        let plot = Plot(store: store, station: station)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L.t("Historik", "History")).font(.subheadline.weight(.semibold))
                Spacer()
                Picker("", selection: $store.series) {
                    ForEach(options, id: \.0) { Text($0.1).tag(Optional($0.0)) }
                }
                .labelsHidden().fixedSize()
                compareMenu
            }
            Picker("", selection: $store.span) {
                ForEach(Span.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            ZStack {
                if big {
                    chart(plot).frame(minHeight: 240, maxHeight: .infinity)
                } else {
                    chart(plot).frame(height: (plot.lines.count > 1 ? 160 : 130) + extraHeight)
                        .contentShape(Rectangle())
                        .onTapGesture { ChartWindow.shared.show(store: store) }
                        .help(L.t("Klicka för att visa grafen stor", "Click to show the chart large"))
                }
                if store.historyLoading && store.history.isEmpty { ProgressView() }
                if let e = store.historyError { Text(e).font(.caption).foregroundStyle(.orange) }
                else if !store.historyLoading && store.history.isEmpty { Text(L.t("Ingen data", "No data")).font(.caption).foregroundStyle(.secondary) }
            }
            summary(plot)
        }
        .onAppear { if store.history.isEmpty { store.loadHistory() } }
    }

    private var compareMenu: some View {
        Menu {
            ForEach(options.filter { $0.0 != store.series }, id: \.0) { key, title in
                Toggle(title, isOn: Binding(get: { store.compare.contains(key) }, set: { _ in store.toggleCompare(key) }))
                    .disabled(!store.canCompare(key))
            }
            if !store.compare.isEmpty {
                Divider()
                Button(L.t("Visa bara huvudserien", "Show only the main series")) { store.compare = [] }
            }
        } label: {
            Text(store.compare.isEmpty ? L.t("Jämför", "Compare") : L.t("Jämför", "Compare") + " (\(store.compare.count))")
        }
        .fixedSize()
        .help(L.t("Rita fler serier i samma diagram. Högst två enheter: den andra får en egen axel till höger.",
                  "Draw more series in the same chart. Two units at most: the second one gets its own axis on the right."))
    }

    @ViewBuilder private func chart(_ plot: Plot) -> some View {
        Chart {
            // Staplar först, så att linjerna ritas ovanpå.
            ForEach(plot.lines.filter { $0.key.measure == .rain }) { line in
                ForEach(line.points) { p in
                    BarMark(x: .value("Tid", p.date),
                            yStart: .value("mm", plot.y(0, line)), yEnd: .value("mm", plot.y(p.value, line)))
                        .foregroundStyle(by: .value("Serie", line.name))
                        .opacity(plot.lines.count > 1 ? 0.55 : 1)
                }
            }
            ForEach(plot.lines.filter { $0.key.measure != .rain }) { line in
                if line.primary, line.points.contains(where: { $0.low != nil }), line.key.measure != .wind {
                    ForEach(line.points) { p in
                        if let lo = p.low, let hi = p.high {
                            AreaMark(x: .value("Tid", p.date), yStart: .value("Min", plot.y(lo, line)), yEnd: .value("Max", plot.y(hi, line)),
                                     series: .value("Band", line.name))
                                .foregroundStyle(line.color.opacity(0.18))
                        }
                    }
                }
                ForEach(line.points) { p in
                    LineMark(x: .value("Tid", p.date), y: .value("Värde", plot.y(p.value, line)), series: .value("Serie", line.name))
                        .foregroundStyle(by: .value("Serie", line.name))
                        .interpolationMethod(.monotone)
                }
                if line.primary, line.key.measure == .wind {
                    ForEach(line.points) { p in
                        if let g = p.high {
                            LineMark(x: .value("Tid", p.date), y: .value("Värde", plot.y(g, line)), series: .value("Serie", plot.gustName))
                                .foregroundStyle(by: .value("Serie", plot.gustName))
                        }
                    }
                }
            }
        }
        .chartForegroundStyleScale(domain: plot.legendNames, range: plot.legendColors)
        .chartLegend(plot.legendNames.count > 1 ? .visible : .hidden)
        .chartYScale(domain: plot.left.domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: big ? 8 : 4)) { v in
                AxisGridLine()
                AxisValueLabel(collisionResolution: .greedy) {
                    if let d = v.as(Date.self) { Text(axisLabel(d)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { Text(plot.left.label(d)) } }
            }
            if let right = plot.right {
                // Den högra axeln: snygga värden i sin egen enhet, utplacerade på den vänstra skalan.
                AxisMarks(position: .trailing, values: right.ticks.map { plot.toLeft($0) }) { v in
                    AxisValueLabel { if let d = v.as(Double.self) { Text(right.label(plot.fromLeft(d))) } }
                }
            }
        }
    }

    private func axisLabel(_ d: Date) -> String {
        switch store.span {
        case .day: d.formatted(.dateTime.hour().minute().locale(Fmt.locale))
        case .week: d.formatted(.dateTime.weekday(.abbreviated).locale(Fmt.locale))
        case .month: d.formatted(.dateTime.day().month(.abbreviated).locale(Fmt.locale))
        case .year: d.formatted(.dateTime.month(.abbreviated).locale(Fmt.locale))
        }
    }

    @ViewBuilder private func summary(_ plot: Plot) -> some View {
        let lines = plot.lines.filter { !$0.points.isEmpty }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines) { line in
                    HStack(spacing: 5) {
                        if lines.count > 1 {
                            Circle().fill(line.color).frame(width: 7, height: 7)
                            Text(line.name + ":")
                        }
                        Text(Self.summaryText(line))
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private static func summaryText(_ line: Plot.Line) -> String {
        let measure = line.key.measure
        let pts = line.points
        let unit = measure.unit
        let decimals = (measure == .co2 || measure == .noise || measure == .humidity) ? 0 : 1
        let f = { (v: Double) in Fmt.num(v, decimals: decimals) + (unit == "°" ? "°" : " " + unit) }
        let lo = pts.map { $0.low ?? $0.value }.min()!
        let hi = pts.map { $0.high ?? $0.value }.max()!
        let avg = pts.map(\.value).reduce(0, +) / Double(pts.count)
        switch measure {
        case .rain: return L.t("Totalt", "Total") + " \(f(pts.map(\.value).reduce(0, +)))  ·  " + L.t("Mest", "Most") + " \(f(hi))"
        case .wind: return L.t("Medel", "Average") + " \(f(avg))  ·  " + L.t("Starkaste by", "Strongest gust") + " \(f(hi))"
        default: return "Min \(f(lo))  ·  Max \(f(hi))  ·  " + L.t("Medel", "Average") + " \(f(avg))"
        }
    }
}

/// Det som ritas: serierna med namn och färg, och de två y-axlarna. Serier med samma enhet som huvudserien hör till
/// den vänstra axeln; en andra enhet får den högra, och dess värden skalas om till den vänstra axelns spann.
private struct Plot {
    struct Line: Identifiable {
        let key: SeriesKey
        let name: String
        let color: Color
        let points: [MeasurePoint]
        let primary: Bool
        let right: Bool
        var id: SeriesKey { key }
    }

    struct Axis {
        let unit: String
        let domain: ClosedRange<Double>
        let ticks: [Double]

        func label(_ v: Double) -> String {
            let decimals = (domain.upperBound - domain.lowerBound) < 4 ? 1 : 0
            return Fmt.num(v, decimals: decimals) + (unit == "°" ? "°" : " " + unit)
        }
    }

    let lines: [Line]
    let left: Axis
    let right: Axis?
    let gustName: String

    @MainActor init(store: WeatherStore, station: Station) {
        let keys = store.shownSeries
        let single = keys.count == 1
        var used: [Color] = []
        let fallback: [Color] = [.orange, .indigo, .mint, .brown, .pink, .yellow]
        let leftUnit = keys.first?.measure.unit ?? ""
        var lines: [Line] = []
        for (i, key) in keys.enumerated() {
            guard let module = store.modules.first(where: { $0.id == key.moduleID }) else { continue }
            var color = Self.color(key.measure)
            if used.contains(color) { color = fallback.first { !used.contains($0) } ?? .gray }
            used.append(color)
            let name = single && key.measure == .wind ? L.t("Medel", "Average") : HistoryView.title(module, key.measure)
            lines.append(Line(key: key, name: name, color: color, points: store.histories[key] ?? [],
                              primary: i == 0, right: key.measure.unit != leftUnit))
        }
        self.lines = lines
        let primaryName = lines.first?.name ?? ""
        gustName = single ? L.t("Byar", "Gusts") : primaryName + " · " + L.t("byar", "gusts")
        left = Self.axis(lines.filter { !$0.right }, unit: leftUnit)
        let rightLines = lines.filter(\.right)
        right = rightLines.isEmpty ? nil : Self.axis(rightLines, unit: rightLines[0].key.measure.unit)
    }

    var legendNames: [String] {
        lines.flatMap { l in l.primary && l.key.measure == .wind && l.points.contains { $0.high != nil } ? [l.name, gustName] : [l.name] }
    }

    var legendColors: [Color] {
        lines.flatMap { l in l.primary && l.key.measure == .wind && l.points.contains { $0.high != nil } ? [l.color, .orange] : [l.color] }
    }

    /// Värdet i seriens egen enhet, placerat på den vänstra axeln.
    func y(_ v: Double, _ line: Line) -> Double { line.right ? toLeft(v) : v }

    func toLeft(_ v: Double) -> Double {
        guard let r = right?.domain else { return v }
        let l = left.domain
        return l.lowerBound + (v - r.lowerBound) / (r.upperBound - r.lowerBound) * (l.upperBound - l.lowerBound)
    }

    func fromLeft(_ v: Double) -> Double {
        guard let r = right?.domain else { return v }
        let l = left.domain
        return r.lowerBound + (v - l.lowerBound) / (l.upperBound - l.lowerBound) * (r.upperBound - r.lowerBound)
    }

    /// Spannet tas från datan, med min/max och byar, så hela kurvan och ytan alltid syns.
    private static func axis(_ lines: [Line], unit: String) -> Axis {
        let values = lines.flatMap { l in
            l.points.flatMap { p in l.primary ? [p.value, p.low, p.high].compactMap { $0 } : [p.value] }
        }
        guard var lo = values.min(), var hi = values.max() else { return Axis(unit: unit, domain: 0...1, ticks: [0, 0.5, 1]) }
        let fromZero = lines.contains { $0.key.measure == .rain || $0.key.measure == .wind }
        if fromZero { lo = min(lo, 0) }
        let pad = max((hi - lo) * 0.08, 0.5)
        if !fromZero { lo -= pad }
        hi += pad
        // Ett nätt steg (1, 2 eller 5 gånger en tiopotens) och ungefär fyra streck.
        let raw = (hi - lo) / 4
        let mag = pow(10, floor(log10(raw)))
        let step = [1.0, 2, 5, 10].map { $0 * mag }.first { $0 >= raw } ?? 10 * mag
        let ticks = stride(from: (lo / step).rounded(.up) * step, through: hi, by: step).map { $0 }
        return Axis(unit: unit, domain: lo...hi, ticks: ticks)
    }

    private static func color(_ m: Measure) -> Color {
        switch m {
        case .temperature: .red
        case .humidity: .cyan
        case .co2: .green
        case .pressure: .purple
        case .noise: .gray
        case .rain: .blue
        case .wind: .teal
        }
    }
}

// MARK: - Stor graf

private struct FullChartView: View {
    @ObservedObject var store: WeatherStore

    var body: some View {
        Group {
            if let s = store.station {
                HistoryView(store: store, station: s, big: true)
            } else {
                ProgressView()
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 480)
        .id(store.language)
        // Esc stänger fönstret.
        .background(Button("") { ChartWindow.shared.close() }.keyboardShortcut(.escape, modifiers: []).opacity(0))
    }
}

/// Grafen i ett eget fönster, så stort som skärmen tillåter. Fönstrets gröna knapp går vidare till äkta helskärm.
@MainActor
final class ChartWindow {
    static let shared = ChartWindow()
    private var window: NSWindow?

    func show(store: WeatherStore) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "TorpetWeather"
            w.contentView = NSHostingView(rootView: FullChartView(store: store))
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.fullScreenPrimary]
            if let f = NSScreen.main?.visibleFrame { w.setFrame(f, display: true) }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.window = nil
                    // Tillbaka till en ren menyradsapp utan Dock-ikon.
                    NSApp.setActivationPolicy(.accessory)
                }
            }
            window = w
        }
        // En menyradsapp får inte lägga ett fönster framför andra appar. Medan fönstret är öppet är den en vanlig app
        // (med Dock-ikon), och fönstret lyfts fram när popovern har försvunnit.
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { [weak self] in
            guard let w = self?.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            w.orderFrontRegardless()
        }
    }

    func close() { window?.close() }
}

// MARK: - Inställningar

struct SettingsView: View {
    @ObservedObject var store: WeatherStore
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var refreshToken = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Netatmo").font(.subheadline.weight(.semibold))
            Text(L.t("Skapa en app på dev.netatmo.com (My apps). Kopiera client ID och client secret, och ta fram en refresh-token med Token generator, scope read_station. Använd en egen token här: Netatmo byter token vid varje förnyelse, så två ställen med samma token låser ute det ena.",
                     "Create an app at dev.netatmo.com (My apps). Copy the client ID and client secret, and generate a refresh token with the Token generator, scope read_station. Use a token of its own here: Netatmo replaces the token on every renewal, so two clients sharing one lock each other out."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Client ID", text: $clientID)
            SecureField("Client secret", text: $clientSecret)
            SecureField("Refresh token", text: $refreshToken)
            HStack {
                Link(L.t("Öppna dev.netatmo.com", "Open dev.netatmo.com"), destination: URL(string: "https://dev.netatmo.com/apps/")!).font(.caption)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button(L.t("Spara", "Save")) {
                    saving = true
                    Task {
                        await store.saveCredentials(clientID: clientID, clientSecret: clientSecret, refreshToken: refreshToken)
                        refreshToken = ""
                        saving = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(clientID.isEmpty || clientSecret.isEmpty || refreshToken.isEmpty || saving)
            }
            Divider()
            Picker(L.t("Språk", "Language"), selection: $store.language) {
                ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle(L.t("Starta vid inloggning", "Launch at login"), isOn: Binding(get: { store.launchAtLogin }, set: { store.launchAtLogin = $0 }))
            Text(L.t("Nycklarna sparas i ", "Credentials are stored in ") + CredentialStore.url.path(percentEncoded: false) + ".")
                .font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled)
        }
        .textFieldStyle(.roundedBorder)
        .task {
            if let c = await store.client.current {
                clientID = c.clientID
                clientSecret = c.clientSecret
            }
        }
    }
}
