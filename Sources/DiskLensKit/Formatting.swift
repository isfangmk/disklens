import Foundation

/// Finder-style decimal byte formatting (1 KB = 1,000 bytes), with trimmed
/// trailing zeros and stable output across locales.
public enum ByteFormat {
    public static func parts(_ bytes: UInt64) -> (number: String, unit: String) {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        if bytes < 1000 {
            return ("\(bytes)", "B")
        }
        var value = Double(bytes)
        var unitIndex = 0
        while value >= 1000 && unitIndex < units.count - 1 {
            value /= 1000
            unitIndex += 1
        }

        var decimals: Int
        if value >= 100 { decimals = 0 }
        else if value >= 10 { decimals = 1 }
        else { decimals = 2 }

        var rounded = roundTo(value, decimals: decimals)
        // Rounding can push a value like 999.6 MB up to 1000 MB: promote it.
        if rounded >= 1000 && unitIndex < units.count - 1 {
            unitIndex += 1
            value /= 1000
            if value >= 100 { decimals = 0 }
            else if value >= 10 { decimals = 1 }
            else { decimals = 2 }
            rounded = roundTo(value, decimals: decimals)
        }

        var text = String(format: "%.\(decimals)f", rounded)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return (text, units[unitIndex])
    }

    public static func string(_ bytes: UInt64) -> String {
        let p = parts(bytes)
        return "\(p.number) \(p.unit)"
    }

    private static func roundTo(_ value: Double, decimals: Int) -> Double {
        let factor = pow(10.0, Double(decimals))
        return (value * factor).rounded() / factor
    }
}

/// Signed byte formatting for scan comparisons, e.g. `+1.5 GB` or `-320 MB`.
public enum SignedByteFormat {
    public static func string(_ delta: Int64) -> String {
        if delta == 0 { return "0 B" }
        if delta > 0 { return "+" + ByteFormat.string(UInt64(delta)) }
        let magnitude = delta == Int64.min ? UInt64(Int64.max) + 1 : UInt64(-delta)
        return "-" + ByteFormat.string(magnitude)
    }
}

public enum PercentageFormat {
    public static func string(_ fraction: Double) -> String {
        guard fraction.isFinite, fraction > 0 else { return "0%" }
        let percent = fraction * 100
        if percent >= 10 { return String(format: "%.0f%%", percent) }
        if percent >= 1 { return String(format: "%.1f%%", percent) }
        if percent >= 0.1 { return String(format: "%.2f%%", percent) }
        return "<0.1%"
    }
}

/// Signed integer formatting for scan comparisons, e.g. `+12` or `-3`.
public enum SignedCountFormat {
    public static func string(_ delta: Int) -> String {
        if delta == 0 { return "0" }
        return delta > 0 ? "+" + CountFormat.string(delta) : CountFormat.string(delta)
    }
}

public enum CountFormat {
    /// Adds thousands separators without allocating a NumberFormatter.
    public static func string(_ value: Int) -> String {
        let negative = value < 0
        var digits = Array(String(value.magnitude))
        var output = ""
        var counter = 0
        while let last = digits.popLast() {
            if counter > 0 && counter % 3 == 0 {
                output.append(",")
            }
            output.append(last)
            counter += 1
        }
        if negative { output.append("-") }
        return String(output.reversed())
    }
}

public enum DurationFormat {
    public static func string(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0 秒" }
        if seconds < 1 {
            return String(format: "%.2f 秒", seconds)
        }
        if seconds < 10 {
            return String(format: "%.1f 秒", seconds)
        }
        if seconds < 60 {
            return String(format: "%.0f 秒", seconds)
        }
        let total = Int(seconds.rounded())
        let minutes = total / 60
        let remaining = total % 60
        if minutes >= 60 {
            return "\(minutes / 60) 小时 \(minutes % 60) 分"
        }
        return "\(minutes) 分 \(remaining) 秒"
    }
}

public enum DateFormat {
    /// Calendar date used in lists and cleanup rows: `M月d日` within the
    /// current year, `yyyy-MM-dd` otherwise. Uses a fixed Gregorian calendar
    /// so the output is stable across locales and test environments.
    public static func shortDate(_ date: Date, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let currentYear = calendar.component(.year, from: now)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return "—" }
        if year == currentYear { return "\(month)月\(day)日" }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Date and time used for comparing snapshots: `今天 HH:mm`,
    /// `昨天 HH:mm`, `M月d日 HH:mm` within the current year or
    /// `yyyy年M月d日 HH:mm` otherwise.
    public static func timestamp(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "今天 \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(time)"
        }
        formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            ? "M月d日 HH:mm"
            : "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    public static func relative(_ date: Date, now: Date = Date()) -> String {
        let interval = now.timeIntervalSince(date)
        if interval < 45 { return "刚刚" }
        if interval < 3600 { return "\(max(1, Int(interval / 60))) 分钟前" }

        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
            return "今天 \(formatter.string(from: date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            formatter.dateFormat = "HH:mm"
            return "昨天 \(formatter.string(from: date))"
        }
        formatter.dateFormat = calendar.component(.year, from: date) == calendar.component(.year, from: now) ? "M月d日" : "yyyy年M月d日"
        return formatter.string(from: date)
    }
}
