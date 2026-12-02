#if DEBUG
import AppKit
import SwiftUI

@MainActor
enum Snapshot {
    static func render(to path: String, sample: String) {
        let store = WeatherStore()
        store.offline = true
        guard let data = FileManager.default.contents(atPath: sample),
              let station = try? NetatmoClient.parseStations(data).first else {
            print("Kunde inte läsa \(sample)"); return
        }
        store.station = station
        store.fetchedAt = Date().addingTimeInterval(-180)
        let key = SeriesKey(moduleID: station.outdoor!.id, measure: .temperature)
        store.series = key
        let now = Date()
        store.histories[key] = (0..<48).map { i in
            let t = Double(i) / 47
            return MeasurePoint(date: now.addingTimeInterval(-86_400 * (1 - t)),
                                value: 4 + 4 * sin(t * .pi * 2 - 1.2) + Double(i % 3) * 0.1, low: nil, high: nil)
        }
        // Torpet El's thermometers: from -tuya <dir>, or Samples/sensors next to the sample.
        let args = CommandLine.arguments
        let tuyaDir = args.firstIndex(of: "-tuya").flatMap { args.indices.contains($0 + 1) ? URL(fileURLWithPath: args[$0 + 1]) : nil }
            ?? URL(fileURLWithPath: sample).deletingLastPathComponent().appendingPathComponent("sensors")
        if let t = TuyaArchive.load(dir: tuyaDir) {
            store.thermometers = t.modules
            store.thermometersWrittenAt = Date()
            if let m = t.modules.first {
                let k = SeriesKey(moduleID: m.id, measure: .temperature)
                let points = TuyaArchive.history(m.id, measure: .temperature, span: .day, dir: tuyaDir)
                if !points.isEmpty {
                    store.compare = [k]
                    store.histories[k] = points
                }
            }
        }
        // Ritas i ett riktigt fönster så att knappar och menyer kommer med, till skillnad från ImageRenderer.
        _ = NSApplication.shared
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: PopoverView(store: store, scrollable: false)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("Kunde inte rita"); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { print("Kunde inte rita"); return }
        try? png.write(to: URL(fileURLWithPath: path))
        print("Sparade \(path) (meny: \(store.menuTitle))")
    }
}
#endif
