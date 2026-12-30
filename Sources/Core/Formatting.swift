import Foundation

#if os(Linux)
extension String {
    /// Use the English source strings when running the portable report tests.
    init(localized value: String, comment: String? = nil) { self = value }
}
#endif

enum Format {
    /// "2h 05m", "45m", "<1m".
    static func duration(minutes: Int) -> String {
        if minutes <= 0 { return String(localized: "<1m", comment: "Less than a minute, short") }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return String(localized: "\(m)m", comment: "Minutes, short") }
        if h >= 24 { return String(localized: "\(h / 24)d \(h % 24)h", comment: "Days and hours, short") }
        return String(localized: "\(h)h \(String(format: "%02d", m))m", comment: "Hours and two-digit minutes, short")
    }

    static func duration(seconds: TimeInterval) -> String {
        duration(minutes: Int((seconds / 60).rounded()))
    }

    /// Use the Mac’s local clock format. A later day needs a day or date alongside the time.
    static func finish(_ date: Date, now: Date = Date(), compact: Bool = false) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return time }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day
        if days == 1, !compact {
            return String(localized: "tomorrow \(time)", comment: "Finish time, such as “tomorrow 08:10”")
        }
        if let days, (1...6).contains(days) {
            return date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    static func temperature(_ value: Double) -> String { "\(Int(value.rounded()))°" }

    /// "≈ 810 g", "1 kg"; `approximate` for measured amounts (the AMS estimates what's left).
    static func grams(_ value: Int, approximate: Bool = true) -> String {
        let text: String
        if value >= 1000 {
            let kg = (Double(value) / 1000).formatted(.number.precision(.fractionLength(0...2)))
            text = "\(kg) kg"
        } else {
            text = "\(value) g"
        }
        return approximate ? "≈\u{2009}" + text : text
    }
}

#if canImport(SwiftUI)
import SwiftUI

extension Color {
    /// `RRGGBB` or `RRGGBBAA`. Fully transparent colours (unset slots) come back nil.
    init?(bambuHex hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6 || clean.count == 8, let value = UInt64(clean, radix: 16) else { return nil }
        let r, g, b, a: Double
        if clean.count == 8 {
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        } else {
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        }
        if a == 0 { return nil }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: max(a, 0.35))
    }
}

/// Perceived brightness of a `RRGGBBAA` colour, 0-1, for picking legible text on a swatch.
func bambuLuminance(_ hex: String) -> Double {
    let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard clean.count >= 6, let value = UInt64(clean.prefix(6), radix: 16) else { return 0.5 }
    let r = Double((value >> 16) & 0xFF) / 255, g = Double((value >> 8) & 0xFF) / 255, b = Double(value & 0xFF) / 255
    return 0.299 * r + 0.587 * g + 0.114 * b
}
#endif
