import Foundation
import MediaIndex
import Synchronization

enum Grouping {
    static let sizeBands: [(below: Int64, title: String)] = [
        (1_000_000, "Under 1 MB"), (10_000_000, "1–10 MB"), (100_000_000, "10–100 MB"),
        (1_000_000_000, "100 MB–1 GB"), (.max, "Over 1 GB"),
    ]
    static let lengthBands: [(below: Double, title: String)] = [
        (10, "Under 10 s"), (60, "10 s–1 min"), (600, "1–10 min"), (.infinity, "Over 10 min"),
    ]

    /// Sorts and groups a section's items. Leftovers (undated, unknown size, no length) form a
    /// last group in both directions, so reversing never brings them to the top.
    static func sections(_ items: [MediaItem], _ choice: SortChoice, calendar: Calendar = .current,
                         locale: Locale = .current) -> [GallerySection] {
        let up = choice.ascending
        // Items are handled by index: what a comparison reads (a name's fast key, a date) sits
        // in arrays, worked out once and only when needed, never hashed per compare.
        let before = nameOrder(items, locale: locale)
        let captured = items.map { $0.metadata.capture?.date }
        func byDate(_ a: Int, _ b: Int) -> Bool {
            let x = captured[a], y = captured[b]
            if x == y { return before(a, b) }
            guard let x else { return false }
            guard let y else { return true }
            return up ? x < y : x > y
        }
        func groups<Key: Hashable>(_ key: (Int) -> Key?, order: (Key, Key) -> Bool, within: (Int, Int) -> Bool,
                                   make: (Key) -> GallerySection.Group, rest: String) -> [GallerySection] {
            var keyed = [Key: [Int]](), leftovers = [Int]()
            for i in items.indices {
                if let k = key(i) { keyed[k, default: []].append(i) } else { leftovers.append(i) }
            }
            var result = keyed.keys.sorted(by: order).map { k in
                GallerySection(group: make(k), items: keyed[k]!.sorted(by: within).map { items[$0] })
            }
            if !leftovers.isEmpty {
                result.append(GallerySection(group: .leftover(rest), items: leftovers.sorted(by: byDate).map { items[$0] }))
            }
            return result
        }

        switch choice.order {
        case .date:
            // Undated is a day of its own, last in both directions.
            let undated = MediaItem.undatedDay
            return groups({ Optional(items[$0].day) },
                          order: { a, b in a == undated || b == undated ? b == undated && a != b : up ? a < b : a > b },
                          within: byDate, make: { .day($0) }, rest: "")
        case .added:
            let (arrivals, days, approximate, format) = arrivalDays(items, calendar: calendar)
            return groups({ days[$0] }, order: { up ? $0 < $1 : $0 > $1 },
                          within: { a, b in
                              let x = arrivals[a]!.date, y = arrivals[b]!.date
                              return x == y ? before(a, b) : up ? x < y : x > y
                          },
                          make: { day in .added(format.string(from: Date(timeIntervalSince1970: Double(day) * 86_400)),
                                                approximate: approximate.contains(day)) },
                          rest: "No date")
        case .name:
            func rank(_ letter: String) -> Int { letter == "#" ? 2 : letter == "0–9" ? 1 : 0 }
            return groups({ Optional(initial(items[$0].name)) },
                          order: { a, b in rank(a) != rank(b) ? rank(a) < rank(b) : up ? a < b : a > b },
                          within: { up ? before($0, $1) : before($1, $0) },
                          make: { .letter($0) }, rest: "")
        case .type:
            let fixed = ["Photos", "Live Photos", "Videos", "Music"]
            func rank(_ name: String) -> Int { fixed.firstIndex(of: name) ?? (name == "Other" ? 6 : 5) }
            return groups({ Optional(typeName(items[$0])) },
                          order: { a, b in rank(a) != rank(b) ? rank(a) < rank(b) : Grouping.natural(a, b) },
                          within: byDate, make: { .type($0) }, rest: "")
        case .size:
            let bands = sizeBands
            let sizes = items.map(\.size)
            return groups({ i -> Int? in
                              let item = items[i]
                              guard item.primary.stamp.sizeKnown && item.motion?.stamp.sizeKnown != false else { return nil }
                              return bands.firstIndex { sizes[i] < $0.below }
                          },
                          order: { up ? $0 < $1 : $0 > $1 },
                          within: { a, b in sizes[a] == sizes[b] ? before(a, b) : up ? sizes[a] < sizes[b] : sizes[a] > sizes[b] },
                          make: { .size($0) }, rest: "Unknown size")
        case .length:
            let bands = lengthBands
            let lengths = items.map(\.length)
            return groups({ i -> Int? in lengths[i].flatMap { length in bands.firstIndex { length < $0.below } } },
                          order: { up ? $0 < $1 : $0 > $1 },
                          within: { a, b in
                              let x = lengths[a] ?? 0, y = lengths[b] ?? 0
                              return x == y ? before(a, b) : up ? x < y : x > y
                          },
                          make: { .length($0) }, rest: "No length")
        case .folder:
            return groups({ Optional(items[$0].subfolder) },
                          order: { a, b in a.isEmpty != b.isEmpty ? a.isEmpty : up ? Grouping.natural(a, b) : Grouping.natural(b, a) },
                          within: byDate, make: { .folder($0) }, rest: "")
        }
    }

    /// Finder's order of two items by index, exactly: the fast key where both names have one and
    /// they differ, else localizedStandardCompare itself (other characters, or "2" against
    /// "002"). Each name's fast key is worked out the first time it's needed, and kept.
    private static func nameOrder(_ items: [MediaItem], locale: Locale) -> (Int, Int) -> Bool {
        let fast = fastNames(for: locale)
        var keys = [String??](repeating: nil, count: items.count)
        func key(_ i: Int) -> String? {
            if let known = keys[i] { return known }
            let made = fast ? naturalKey(items[i].name) : nil
            keys[i] = .some(made)
            return made
        }
        return { a, b in
            if let x = key(a), let y = key(b), x != y { return x < y }
            return finder(items[a].name, items[b].name, locale)
        }
    }

    /// Each item's arrival, its local day as a number, the days with an approximate arrival, and
    /// the formatter for a day's id. The day comes from the zone's offset per quarter hour (its
    /// changes fall on those) rather than calendar arithmetic per item.
    private static func arrivalDays(_ items: [MediaItem], calendar: Calendar)
        -> (arrivals: [(date: Date, approximate: Bool)?], days: [Int?], approximate: Set<Int>, format: DateFormatter) {
        let zone = calendar.timeZone
        var offsets = [Int: Int]()
        func offset(_ date: Date) -> Int {
            let quarter = Int((date.timeIntervalSince1970 / 900).rounded(.down))
            if let known = offsets[quarter] { return known }
            let found = zone.secondsFromGMT(for: date)
            offsets[quarter] = found
            return found
        }
        let arrivals = items.map(\.arrival)
        let days = arrivals.map { arrival in
            arrival.map { Int((($0.date.timeIntervalSince1970 + Double(offset($0.date))) / 86_400).rounded(.down)) }
        }
        let approximate = Set(items.indices.compactMap { i in arrivals[i]?.approximate == true ? days[i] : nil })
        // The day's id is Gregorian and locale-free, as a capture day's is, whatever calendar the
        // Mac uses; only the header localizes it.
        let format = DateFormatter()
        format.calendar = Calendar(identifier: .gregorian)
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        return (arrivals, days, approximate, format)
    }

    /// Finder's order: "IMG_2" before "IMG_10", case and accents set aside.
    private static func natural(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }

    /// Finder's order in a locale: localizedStandardCompare for the Mac's own, the same options
    /// spelled out for another.
    static func finder(_ a: String, _ b: String, _ locale: Locale) -> Bool {
        if locale.identifier == Locale.current.identifier { return a.localizedStandardCompare(b) == .orderedAscending }
        return a.compare(b, options: [.caseInsensitive, .numeric, .widthInsensitive, .forcedOrdering], range: nil, locale: locale)
            == .orderedAscending
    }

    /// Names that tell collations apart: contractions (Czech and Slovak "ch", Hungarian "cs",
    /// "gy", "ny", "sz", "zs", Danish "aa", Welsh "ll", "ph", "rh", "th", "dd", "ff", "ng"),
    /// Turkish dotless i, Lithuanian y, Swedish v and w, Estonian z, the separators and digits.
    private static let probes = ["a", "aa", "ab", "ach", "ah", "ai", "aj", "ay", "az", "av", "aw", "b", "c", "cs", "cz", "ch",
                                 "ci", "d", "dd", "de", "dz", "dzs", "e", "f", "ff", "fg", "g", "gy", "gz", "h", "hz", "i", "I",
                                 "ia", "Ia", "ib", "Ib", "iz", "j", "k", "l", "ll", "lm", "ly", "m", "n", "ng", "nh", "ny", "nz",
                                 "o", "oe", "of", "p", "ph", "pi", "q", "r", "rh", "ri", "s", "sa", "sz", "t", "th", "ti", "ty",
                                 "tz", "u", "v", "va", "w", "wa", "x", "y", "ya", "z", "zs", "zz", "1", "2", "10", "a b", "a_b",
                                 "a-b", "a.b", "ab1", "ab01"]
    private static let fastByLocale = Mutex([String: Bool]())

    /// Whether naturalKey orders names exactly as Finder does in this locale: checked once, on
    /// every pair of the probe names. Where it doesn't (Czech puts "ch" after "h"), every name is
    /// compared by Finder's order itself.
    static func fastNames(for locale: Locale) -> Bool {
        if let known = fastByLocale.withLock({ $0[locale.identifier] }) { return known }
        let keys = probes.map { naturalKey($0) }
        var agrees = true
        outer: for i in probes.indices {
            for j in probes.indices where i != j {
                guard let x = keys[i], let y = keys[j], x != y else { continue }
                if (x < y) != finder(probes[i], probes[j], locale) { agrees = false; break outer }
            }
        }
        fastByLocale.withLock { $0[locale.identifier] = agrees }
        return agrees
    }

    /// A key that sorts as Finder does with a plain comparison, for names made only of ASCII
    /// letters, digits, spaces, "_", "-" and "." (nil for any other): letters case-folded, each
    /// run of digits as its length then its digits (leading zeros dropped), so "IMG_2" comes
    /// before "IMG_10" and long runs compare as numbers; the four separators coded in Finder's
    /// order, before digits, before letters. Checked against localizedStandardCompare.
    static func naturalKey(_ name: String) -> String? {
        var key = "", digits = ""
        func flush() -> Bool {
            guard !digits.isEmpty else { return true }
            var trimmed = String(digits.drop { $0 == "0" })
            if trimmed.isEmpty { trimmed = "0" }
            guard trimmed.count < 100 else { return false }
            key += "\u{10}" + (trimmed.count < 10 ? "0" : "") + String(trimmed.count) + trimmed
            digits = ""
            return true
        }
        for character in name {
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            guard flush() else { return nil }
            switch character {
            case " ": key.append("\u{2}")
            case "_": key.append("\u{3}")
            case "-": key.append("\u{4}")
            case ".": key.append("\u{5}")
            default:
                guard character.isASCII, character.isLetter else { return nil }
                key += character.lowercased()
            }
        }
        return flush() ? key : nil
    }

    /// "A"–"Z" (accents folded), "0–9", or "#".
    static func initial(_ name: String) -> String {
        guard let first = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).first else { return "#" }
        if first.isNumber { return "0–9" }
        let upper = String(first).uppercased()
        return upper.count == 1 && ("A"..."Z").contains(upper) ? upper : "#"
    }

    private static func typeName(_ item: MediaItem) -> String {
        switch item.kind {
        case .still: "Photos"
        case .live: "Live Photos"
        case .video: "Videos"
        case .audio: "Music"
        case .document:
            // "PDF document" → "PDF", "Pages Document" → "Pages": one group per kind.
            item.metadata.kindName.map { name in
                let short = name.replacingOccurrences(of: " document", with: "", options: .caseInsensitive)
                return short.prefix(1).uppercased() + short.dropFirst()
            } ?? "Documents"
        case .other: "Other"
        }
    }
}
