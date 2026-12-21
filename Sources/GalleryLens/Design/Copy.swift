import Foundation
import MediaIndex

enum Copy {
    static func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }

    /// Day sections are local calendar days ("2024-10-19"). Formatting them at GMT midnight
    /// prints exactly that day, whatever zone the Mac is in. The year shows unless it's this one:
    /// the day's era and year and today's are both read in the calendar the date is shown in,
    /// today's where the Mac is. Where eras differ (Heisei 8 against Reiwa 8), the era shows too.
    static func day(_ id: String, now: Date = .now, calendar: Calendar = .autoupdatingCurrent,
                    locale: Locale = .autoupdatingCurrent) -> String {
        guard let date = dayDate(id) else { return id }
        var shown = calendar
        shown.timeZone = .gmt
        var style = Date.FormatStyle(locale: locale, calendar: shown, timeZone: .gmt).weekday(.wide).day().month(.wide)
        let day = shown.dateComponents([.era, .year], from: date), today = calendar.dateComponents([.era, .year], from: now)
        if day.era != today.era { style = style.era().year() } else if day.year != today.year { style = style.year() }
        return date.formatted(style)
    }

    static func range(_ first: String, _ last: String) -> String? {
        guard let a = dayDate(first), let b = dayDate(last) else { return nil }
        let style = Date.FormatStyle(timeZone: .gmt).day().month(.abbreviated).year()
        if a == b { return a.formatted(style) }
        return (a..<b.addingTimeInterval(1)).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }

    static func time(_ capture: Capture) -> String {
        capture.date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: capture.zone))
    }

    static func moment(_ capture: Capture) -> String {
        capture.date.formatted(Date.FormatStyle(date: .long, time: .shortened, timeZone: capture.zone))
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }

    static func kind(_ item: MediaItem) -> String {
        switch item.kind {
        case .live: "Live Photo"
        case .video: "Video"
        case .still: "Photo"
        case .audio: item.metadata.kindName ?? "Audio"
        case .document: item.metadata.kindName ?? "Document"
        case .other: item.metadata.kindName ?? "File"
        }
    }

    /// "UTC+04:00", the offset the camera recorded.
    static func offset(_ capture: Capture) -> String {
        let seconds = abs(capture.offset), sign = capture.offset < 0 ? "−" : "+"
        return String(format: "UTC%@%02d:%02d", sign, seconds / 3600, seconds / 60 % 60)
    }

    static func coordinates(_ c: Coordinates) -> String {
        func part(_ value: Double, _ positive: String, _ negative: String) -> String {
            String(format: "%.4f° %@", abs(value), value < 0 ? negative : positive)
        }
        return "\(part(c.latitude, "N", "S")), \(part(c.longitude, "E", "W"))"
    }

    static func aperture(_ value: Double) -> String { String(format: "ƒ/%.2g", value) }

    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        return seconds >= 1 ? String(format: "%.1f s", seconds) : "1/\(Int((1 / seconds).rounded())) s"
    }

    static func iso(_ value: Double) -> String { "ISO \(Int(value.rounded()))" }

    static func pixels(_ metadata: Metadata) -> String {
        let megapixels = Double(metadata.width * metadata.height) / 1_000_000
        let size = "\(metadata.width.formatted()) × \(metadata.height.formatted())"
        return megapixels >= 1 ? "\(size) · \(megapixels.formatted(.number.precision(.fractionLength(1)))) MP" : size
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    /// "Fri 18", for a day's story ring; "18 Oct" when the folder spans months, so two
    /// Saturdays the 19th can't be confused.
    static func shortDay(_ id: String, withMonth: Bool = false) -> String {
        guard let date = dayDate(id) else { return id }
        let style = Date.FormatStyle(timeZone: .gmt)
        return date.formatted(withMonth ? style.day().month(.abbreviated) : style.weekday(.abbreviated).day())
    }

    /// "Fri 18 Oct", over the counter while a photo is open.
    static func heading(_ id: String) -> String {
        guard let date = dayDate(id) else { return id }
        return date.formatted(Date.FormatStyle(timeZone: .gmt).weekday(.abbreviated).day().month(.abbreviated))
    }


    private static func dayDate(_ id: String) -> Date? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
