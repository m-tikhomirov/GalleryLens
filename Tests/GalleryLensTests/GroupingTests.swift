import AppKit
import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

private let gmt: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}()

private func ids(_ sections: [GallerySection]) -> [[String]] { sections.map { $0.items.map(\.id) } }

@Suite struct GroupingTests {
    @Test func dayWithTwoOffsets() throws {
        func item(_ id: String, _ instant: Int, _ hours: Int, _ source: DateSource) -> MediaItem {
            var m = Metadata(kind: .still)
            m.capture = Capture(Date(timeIntervalSince1970: Double(instant * 60)),
                                zone: TimeZone(secondsFromGMT: hours * 3600)!, source: source)
            let stamp = FileStamp(url: URL(fileURLWithPath: "/tmp/" + id), size: 1, modified: nil, created: nil, inode: 1)
            return MediaItem(id: id, primary: MediaFile(stamp: stamp, metadata: m))
        }
        let a = item("first", 360, 4, .exif)
        let b = item("second", 390, 3, .modification)
        let span = try #require(GallerySection(group: .day(a.day), items: [a,b]).localRange)
        #expect(span.0 == b.metadata.capture && span.1 == a.metadata.capture)
    }

    /// 5,000 items, many sharing a day or an arrival, sort and group in every order and direction
    /// within the budget.
    @Test func sortingFiveThousandIsQuick() {
        let items = (0..<5000).map { i -> MediaItem in
            var m = Metadata(kind: i % 3 == 0 ? .video : .still)
            (m.width, m.height) = (1000 + i % 7 * 100, 800)
            m.duration = i % 3 == 0 ? Double(i % 700) : nil
            m.capture = Capture(Date(timeIntervalSince1970: Double(i) * 3_600), zone: .gmt, source: .exif)
            let stamp = FileStamp(url: URL(fileURLWithPath: "/tmp/s/IMG_\(i * 7 % 5000).jpg"), size: Int64(i * 9_999), modified: nil,
                                  created: Date(timeIntervalSince1970: Double(i % 40) * 86_400 + Double(i % 7) * 3_600),
                                  inode: UInt64(i))
            return MediaItem(id: "f\(i % 9)/IMG_\(i).jpg", primary: MediaFile(stamp: stamp, metadata: m))
        }
        // The budget is 20 ms in a release build; a debug build only has to stay sane.
        #if DEBUG
        let budget = Duration.milliseconds(250)
        #else
        let budget = Duration.milliseconds(20)
        #endif
        for order in SortOrder.allCases {
            for up in [true, false] {
                let start = ContinuousClock.now
                let sections = Grouping.sections(items, SortChoice(order: order, ascending: up))
                let took = start.duration(to: .now)
                print("Sort", order.rawValue, up ? "up" : "down", took, sections.count)
                #expect(sections.reduce(0) { $0 + $1.items.count } == 5000)
                // And in order: the order's key runs the chosen way across groups (leftovers, keyless,
                // last), and within each group where the group is set by something else.
                let flat = sections.flatMap(\.items)
                #expect(Set(flat.map(\.id)).count == 5000)
                func runs<T: Comparable>(_ list: [MediaItem], _ key: (MediaItem) -> T?, way: Bool = up) -> Bool {
                    let keys = list.compactMap(key)
                    return zip(keys, keys.dropFirst()).allSatisfy { way ? $0 <= $1 : $0 >= $1 }
                }
                switch order {
                case .date: #expect(runs(flat) { $0.metadata.capture?.date })
                case .added: #expect(runs(flat) { $0.arrival?.date })
                case .size: #expect(runs(flat) { $0.size })
                case .length: #expect(runs(flat) { $0.length } && flat.drop { $0.length != nil }.allSatisfy { $0.length == nil })
                case .name:
                    #expect(zip(flat, flat.dropFirst()).allSatisfy {
                        $0.name.localizedStandardCompare($1.name) == (up ? .orderedAscending : .orderedDescending)
                    })
                case .type, .folder:
                    #expect(sections.allSatisfy { runs($0.items) { $0.metadata.capture?.date } })
                }
                #expect(took < budget, "\(order.rawValue) took \(took)")
            }
        }
    }

    @MainActor @Test func everyOrderGroupsBothWays() {
        let a = file("b/IMG_10.jpg", day: 2, size: 50_000_000), b = file("IMG_2.jpg", day: 1, size: 500)
        let c = file("a/cat.jpg", day: 2, hour: 9, size: 5_000_000), undated = file("zebra.jpg", day: nil, size: 2_000)
        let items = [a, b, c, undated]
        // Date: days oldest first, Undated last both ways.
        #expect(ids(Grouping.sections(items, SortChoice(order: .date), calendar: gmt)) == [["IMG_2.jpg"], ["a/cat.jpg", "b/IMG_10.jpg"], ["zebra.jpg"]])
        #expect(ids(Grouping.sections(items, SortChoice(order: .date, ascending: false), calendar: gmt)) ==
                [["b/IMG_10.jpg", "a/cat.jpg"], ["IMG_2.jpg"], ["zebra.jpg"]])
        // Name: letters, natural order inside ("IMG_2" before "IMG_10"), digits then "#" after.
        let named = Grouping.sections(items, SortChoice(order: .name), calendar: gmt)
        #expect(named.map(\.id) == ["name:C", "name:I", "name:Z"])
        #expect(ids(named)[1] == ["IMG_2.jpg", "b/IMG_10.jpg"])
        #expect(Grouping.sections(items, SortChoice(order: .name, ascending: false), calendar: gmt).map(\.id) == ["name:Z", "name:I", "name:C"])
        // Size: bands largest first by default, and back.
        #expect(Grouping.sections(items, SortChoice(order: .size), calendar: gmt).map(\.id) == ["size:2", "size:1", "size:0"])
        #expect(ids(Grouping.sections(items, SortChoice(order: .size, ascending: true), calendar: gmt)).first == ["IMG_2.jpg", "zebra.jpg"])
        // Folder: top level first, then natural path order.
        #expect(Grouping.sections(items, SortChoice(order: .folder), calendar: gmt).map(\.id) == ["folder:", "folder:a", "folder:b"])
        // Type: a fixed group order; reversing turns each group newest first.
        let typed = [file("v.mov", .video, day: 1), file("s.jpg", .still, day: 3), file("t.jpg", .still, day: 2), file("l.heic", .live, day: 1)]
        #expect(Grouping.sections(typed, SortChoice(order: .type), calendar: gmt).map(\.id) == ["type:Photos", "type:Live Photos", "type:Videos"])
        #expect(ids(Grouping.sections(typed, SortChoice(order: .type, ascending: false), calendar: gmt)).first == ["s.jpg", "t.jpg"])
    }

    @MainActor @Test func namesSortNaturally() {
        let items = ["IMG_10.jpg", "img_2.jpg", "IMG_1.jpg"].map { file($0) }
        let sorted = Grouping.sections(items, SortChoice(order: .name), calendar: gmt).flatMap(\.items).map(\.name)
        #expect(sorted == ["IMG_1.jpg", "img_2.jpg", "IMG_10.jpg"])
        #expect(Grouping.naturalKey("IMG_2") != nil && Grouping.naturalKey("Ünder") == nil)
        #expect(Grouping.initial("Ünder") == "U" && Grouping.initial("2024 trip") == "0–9" && Grouping.initial("_x") == "#")
    }

    /// Leftovers (no length, unknown size, no arrival) stay last whichever way the order runs; a
    /// Live Photo is one item, sized by both files and as long as its motion.
    @MainActor @Test func leftoversLastAndLivePairsAsOne() {
        let short = file("short.mov", .video, length: 5), long = file("long.mov", .video, length: 700)
        let live = file("live.heic", .live, size: 600_000, motion: 2.5), still = file("still.jpg")
        for up in [true, false] {
            let sections = Grouping.sections([short, long, live, still], SortChoice(order: .length, ascending: up), calendar: gmt)
            #expect(sections.last?.id == "rest:No length" && sections.last?.items == [still])
        }
        #expect(live.length == 2.5 && live.size == 1_200_000)
        let bands = Grouping.sections([short, long, live], SortChoice(order: .length), calendar: gmt)
        #expect(bands.map(\.id) == ["length:3", "length:0"])
        // Band edges: just under and at each boundary.
        #expect(Grouping.sizeBands.firstIndex { 999_999 < $0.below } == 0 && Grouping.sizeBands.firstIndex { 1_000_000 < $0.below } == 1)
        #expect(Grouping.lengthBands.firstIndex { 9.99 < $0.below } == 0 && Grouping.lengthBands.firstIndex { 10 < $0.below } == 1)
        #expect(Grouping.lengthBands.firstIndex { 600 < $0.below } == 3)
        let package = FileStamp(url: URL(fileURLWithPath: "/private/tmp/sorts/Big.pages"), size: 9, modified: nil, created: nil,
                                inode: 1, isPackage: true)
        let unknown = MediaItem(id: "Big.pages", primary: MediaFile(stamp: package, metadata: Metadata(kind: .document)))
        #expect(Grouping.sections([unknown, still], SortChoice(order: .size, ascending: true), calendar: gmt).last?.id == "rest:Unknown size")
    }

    /// Added runs both ways: days newest first by default, and within a day by the moment each
    /// arrived; a file with no arrival at all stays in a last group either way.
    @MainActor @Test func addedRunsBothWays() {
        func at(_ day: Int, _ hour: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400 + Double(hour) * 3_600) }
        let morning = file("z morning.jpg", added: at(10, 9)), evening = file("a evening.jpg", added: at(10, 15))
        let early = file("early.jpg", added: at(3, 12)), lost = file("lost.jpg")
        let items = [lost, early, evening, morning]
        let newest = Grouping.sections(items, SortChoice(order: .added), calendar: gmt)
        #expect(newest.map(\.id) == ["added:1970-01-11", "added:1970-01-04", "rest:No date"])
        #expect(ids(newest) == [["a evening.jpg", "z morning.jpg"], ["early.jpg"], ["lost.jpg"]])
        let oldest = Grouping.sections(items, SortChoice(order: .added, ascending: true), calendar: gmt)
        #expect(oldest.map(\.id) == ["added:1970-01-04", "added:1970-01-11", "rest:No date"])
        #expect(ids(oldest) == [["early.jpg"], ["z morning.jpg", "a evening.jpg"], ["lost.jpg"]])
    }

    /// Every size and length boundary, just under and at it, lands in its band through the grouping.
    @MainActor @Test func everyBandEdgeGroups() {
        let sizes: [Int64] = [999_999, 1_000_000, 9_999_999, 10_000_000, 99_999_999, 100_000_000, 999_999_999, 1_000_000_000]
        let sized = sizes.map { file("s\($0).jpg", size: $0) }
        let bySize = Grouping.sections(sized, SortChoice(order: .size, ascending: true), calendar: gmt)
        #expect(bySize.map(\.id) == ["size:0", "size:1", "size:2", "size:3", "size:4"])
        #expect(bySize.map { $0.items.map(\.size) } == [[999_999], [1_000_000, 9_999_999], [10_000_000, 99_999_999],
                                                         [100_000_000, 999_999_999], [1_000_000_000]])
        let lengths = [9.99, 10, 59.99, 60, 599.99, 600]
        let clips = lengths.map { file("v\($0).mov", .video, length: $0) }
        let byLength = Grouping.sections(clips, SortChoice(order: .length, ascending: true), calendar: gmt)
        #expect(byLength.map(\.id) == ["length:0", "length:1", "length:2", "length:3"])
        #expect(byLength.map { $0.items.compactMap(\.length) } == [[9.99], [10, 59.99], [60, 599.99], [600]])
    }

    /// Added is when the file arrived in the folder, not when it was made; where the volume keeps
    /// no arrival, the creation date stands in and the group says so.
    @MainActor @Test func addedFollowsArrival() {
        let today = Date(timeIntervalSince1970: 20 * 86_400 + 3_600)
        let moved = file("moved.jpg", created: Date(timeIntervalSince1970: 3_600), added: today)
        let made = file("made.jpg", created: Date(timeIntervalSince1970: 5 * 86_400))
        let sections = Grouping.sections([moved, made], SortChoice(order: .added), calendar: gmt)
        #expect(sections.map(\.id) == ["added:1970-01-21", "added:1970-01-06"])
        #expect(sections[0].group == .added("1970-01-21", approximate: false))
        #expect(sections[1].group == .added("1970-01-06", approximate: true))
        #expect(sections[1].subtitle == "1 item · by creation date")
    }

    /// Name order is Finder's, exactly: punctuation, leading zeros, long digit runs, accents.
    @MainActor @Test func nameOrderIsFinders() {
        let names = ["IMG_2.jpg", "IMG_002.jpg", "img_10.jpg", "IMG_99999999999999999999.jpg", "IMG_100000000000000000000.jpg",
                     "a-b.jpg", "a_b.jpg", "a.b.jpg", "a b.jpg", "ab.jpg", "Äpfel.jpg", "apfel 2.jpg", "apple (1).jpg", "apple.jpg",
                     "Zebra.jpg", "zebra~.jpg", "0001.jpg", "1.jpg", "10.jpg", "#tag.jpg", "日本.jpg"]
        let items = names.map { file($0) }
        for up in [true, false] {
            for section in Grouping.sections(items, SortChoice(order: .name, ascending: up), calendar: gmt) {
                let shown = section.items.map(\.name)
                let finder = shown.sorted { up ? $0.localizedStandardCompare($1) == .orderedAscending
                                               : $1.localizedStandardCompare($0) == .orderedAscending }
                #expect(shown == finder, "\(section.id) \(up)")
            }
        }
    }

    /// Added's days are calendar dates whatever calendar the Mac uses.
    @MainActor @Test func addedDaysAreGregorian() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = .gmt
        let moved = file("moved.jpg", added: Date(timeIntervalSince1970: 20 * 86_400 + 3_600))
        #expect(Grouping.sections([moved], SortChoice(order: .added), calendar: buddhist).map(\.id) == ["added:1970-01-21"])
    }

    /// Where a locale's collation differs from the fast keys (Czech: "ch" after "h"), names sort by
    /// that collation throughout.
    @MainActor @Test func namesFollowTheLocale() {
        let czech = Locale(identifier: "cs_CZ")
        #expect(!Grouping.fastNames(for: czech) && Grouping.fastNames(for: Locale(identifier: "en_US")))
        let items = ["ach.jpg", "ah.jpg", "ai.jpg", "a10.jpg", "a9.jpg"].map { file($0) }
        let shown = Grouping.sections(items, SortChoice(order: .name), calendar: gmt, locale: czech).flatMap(\.items).map(\.name)
        let expected = items.map(\.name).sorted { Grouping.finder($0, $1, czech) }
        #expect(shown == expected && shown.firstIndex(of: "ah.jpg")! < shown.firstIndex(of: "ach.jpg")!)
    }
}
