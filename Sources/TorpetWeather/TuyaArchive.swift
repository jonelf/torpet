import Foundation

// The cottage's Tuya thermometers, read from the files Torpet El writes (github.com/jonelf/torpet-el, README:
// "The thermometers on disk"). No network: Torpet El fetches from its cloud and keeps the archive.
//
//   ~/Library/Application Support/TorpetEl/sensors/
//     latest.json                 latest values, rewritten as a whole on every refresh (every two minutes)
//     <sensor id>/<yyyy-MM>.csv   t,temp,humidity,online per reading, one file per sensor and month (UTC)

struct TuyaReading: Sendable {
    let t: TimeInterval
    let temp: Double?
    let humidity: Double?
    let online: Bool
}

enum TuyaArchive {
    static let supportedVersion = 1
    /// Torpet El writes every two minutes; older than this, and it probably isn't running.
    static let staleAfter: TimeInterval = 15 * 60

    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TorpetEl/sensors")
    }

    struct Latest: Decodable, Sendable {
        struct S: Decodable, Sendable {
            let id: String
            let name: String
            let online: Bool?
            let temp: Double?
            let humidity: Double?
            /// low, middle or high.
            let battery: String?
            let batteryPercent: Double?
            let measuredAt: Double?
        }
        let version: Int
        let writtenAt: Double
        let sensors: [S]
    }

    /// The thermometers as modules, with today's min and max from the archive. Nil if Torpet El hasn't written anything.
    static func load(dir: URL = dir, now: Date = Date()) -> (modules: [Module], writtenAt: Date)? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("latest.json")),
              let latest = try? JSONDecoder().decode(Latest.self, from: data),
              latest.version <= supportedVersion else { return nil }
        let midnight = Calendar.current.startOfDay(for: now)
        let modules = latest.sensors.map { s in
            var values: [String: JSONValue] = [:]
            if let t = s.temp { values["Temperature"] = .number(t) }
            if let h = s.humidity { values["Humidity"] = .number(h) }
            if let m = s.measuredAt { values["time_utc"] = .number(m) }
            let today = readings(s.id, from: midnight, to: now, dir: dir).filter(\.online)
            if let lo = today.filter({ $0.temp != nil }).min(by: { $0.temp! < $1.temp! }),
               let hi = today.filter({ $0.temp != nil }).max(by: { $0.temp! < $1.temp! }) {
                values["min_temp"] = .number(lo.temp!)
                values["date_min_temp"] = .number(lo.t)
                values["max_temp"] = .number(hi.temp!)
                values["date_max_temp"] = .number(hi.t)
            }
            return Module(
                id: s.id, deviceID: s.id, type: Module.tuyaType, name: s.name, values: values,
                dataTypes: ["Temperature", "Humidity"], battery: s.batteryPercent.map { Int($0) }, rfStatus: nil,
                wifiStatus: nil, reachable: s.online ?? true, lastSeen: s.measuredAt.map { Date(timeIntervalSince1970: $0) },
                batteryLevel: s.battery)
        }
        return (modules, Date(timeIntervalSince1970: latest.writtenAt))
    }

    /// The readings in [from, to], in time order. Lines that aren't whole readings (the header, a line being written)
    /// are skipped.
    static func readings(_ id: String, from: Date, to: Date, dir: URL = dir) -> [TuyaReading] {
        let folder = dir.appendingPathComponent(id)
        let lo = from.timeIntervalSince1970, hi = to.timeIntervalSince1970
        var out: [TuyaReading] = []
        for month in months(from: from, to: to) {
            guard let text = try? String(contentsOf: folder.appendingPathComponent("\(month).csv"), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                let f = line.split(separator: ",", omittingEmptySubsequences: false)
                guard f.count == 4, let t = Double(f[0]), t >= lo, t <= hi else { continue }
                out.append(TuyaReading(t: t, temp: Double(f[1]), humidity: Double(f[2]), online: f[3] == "1"))
            }
        }
        return out.sorted { $0.t < $1.t }
    }

    /// The names of the month files (UTC) that cover [from, to].
    private static func months(from: Date, to: Date) -> [String] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var c = cal.dateComponents([.year, .month], from: from)
        let end = cal.dateComponents([.year, .month], from: to)
        var out: [String] = []
        while (c.year!, c.month!) <= (end.year!, end.month!) {
            out.append(String(format: "%04d-%02d", c.year!, c.month!))
            c.month! += 1
            if c.month! > 12 { c.month = 1; c.year! += 1 }
        }
        return out
    }

    /// History like Netatmo's getmeasure: every reading for a day, hourly means for a week, three-hour means for a
    /// month, daily means for a year. Temperature over a month or a year is the day's min–max, as for Netatmo.
    /// Readings from while the sensor was offline are its last report over again, so they're left out.
    static func history(_ id: String, measure: Measure, span: Span, end: Date = Date(), dir: URL = dir) -> [MeasurePoint] {
        let rows = readings(id, from: end.addingTimeInterval(-span.seconds), to: end, dir: dir).filter(\.online)
        let values: [(t: TimeInterval, v: Double)] = rows.compactMap { r in
            switch measure {
            case .temperature: r.temp.map { (r.t, $0) }
            case .humidity: r.humidity.map { (r.t, $0) }
            default: nil
            }
        }
        if span == .day {
            return values.map { MeasurePoint(date: Date(timeIntervalSince1970: $0.t), value: $0.v, low: nil, high: nil) }
        }
        let cal = Calendar.current
        let daily = span == .year || (measure == .temperature && span == .month)
        let step: TimeInterval = span == .week ? 3600 : 3 * 3600
        // Each bucket starts at local midnight for days, or on a whole hour (UTC-aligned) for the shorter ones.
        let bucket: (TimeInterval) -> TimeInterval = daily
            ? { cal.startOfDay(for: Date(timeIntervalSince1970: $0)).timeIntervalSince1970 }
            : { ($0 / step).rounded(.down) * step }
        var groups: [TimeInterval: [Double]] = [:]
        for (t, v) in values { groups[bucket(t), default: []].append(v) }
        return groups.keys.sorted().map { k in
            let vs = groups[k]!
            let date = Date(timeIntervalSince1970: k)
            if measure == .temperature && daily {
                let lo = vs.min()!, hi = vs.max()!
                return MeasurePoint(date: date, value: (lo + hi) / 2, low: lo, high: hi)
            }
            return MeasurePoint(date: date, value: vs.reduce(0, +) / Double(vs.count), low: nil, high: nil)
        }
    }
}
