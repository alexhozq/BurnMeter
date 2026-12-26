import Foundation

struct QuotaWindow: Sendable {
    let remaining: Double?
    let reset: Date?

    func label(at now: Date) -> String {
        if let reset, reset <= now { return "待更新" }
        guard let remaining else { return "—" }
        if remaining == 0 { return "已用尽 0%" }
        if remaining < 1 { return "<1%" }
        return "\(Int(remaining.rounded()))%"
    }
}

struct QuotaSnapshot: Sendable {
    var windows: [String: QuotaWindow] = [:]
    var plan: String?
    var balance: String?
    let updated: Date
}

enum QuotaParser {
    typealias Object = [String: Any]

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    static func number(_ value: Any?, in range: ClosedRange<Double>) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              range.contains(n.doubleValue) else { return nil }
        return n.doubleValue
    }

    static func antigravity(_ data: Data, at now: Date = Date()) -> QuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              let command = root["command"] as? Object, let body = command["data"] as? Object,
              let groups = body["groups"] as? [Object] else { return nil }
        var result = QuotaSnapshot(plan: body["plan_name"] as? String, updated: now)
        for group in groups {
            for bucket in group["buckets"] as? [Object] ?? [] {
                guard let id = bucket["id"] as? String,
                      (bucket["window"] as? String).map({ id.hasSuffix("-" + $0) }) ?? true,
                      ["gemini-weekly","gemini-5h","3p-weekly","3p-5h"].contains(id) else { continue }
                result.windows[id] = QuotaWindow(remaining: number(bucket["remaining_fraction"], in: 0...1).map { Decimal(string: String($0)).map { NSDecimalNumber(decimal: $0 * 100).doubleValue } ?? $0 * 100 },
                                                 reset: date(bucket["reset_time"]))
            }
        }
        return result.windows.isEmpty ? nil : result
    }

    static func codex(_ data: Data) -> QuotaSnapshot? {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? Object,
              event["type"] as? String == "event_msg", let payload = event["payload"] as? Object,
              payload["type"] as? String == "token_count", let limits = payload["rate_limits"] as? Object,
              limits["limit_id"] as? String == "codex", let updated = date(event["timestamp"]) else { return nil }
        let credits = limits["credits"] as? Object
        var result = QuotaSnapshot(plan: (limits["plan_type"] as? String)?.capitalized,
                                   balance: credits?["unlimited"] as? Bool == true ? "不限" : credits?["balance"] as? String,
                                   updated: updated)
        for key in ["primary","secondary"] {
            guard let w = limits[key] as? Object,
                  let minsNum = number(w["window_minutes"], in: 0...Double.greatestFiniteMagnitude),
                  minsNum == 300 || minsNum == 10080 else { continue }
            let mins = Int(minsNum)
            result.windows[String(mins)] = QuotaWindow(remaining: number(w["used_percent"], in: 0...100).map { 100 - $0 },
                                                      reset: number(w["resets_at"], in: 0...Double.greatestFiniteMagnitude).map(Date.init(timeIntervalSince1970:)))
        }
        return result.windows.isEmpty ? nil : result
    }
}
