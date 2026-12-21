import Foundation
import Testing
@testable import GalleryLens

@Suite struct CopyTests {
    /// A day's title carries its year unless it's this year, both years read in the calendar the
    /// title is shown in: Gregorian, and Buddhist (2024 is 2567 there), with today held still.
    @Test func dayTitlesShowTheYearUnlessItsThisOne() throws {
        let english = Locale(identifier: "en_US")
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .gmt
        let june2024 = try #require(gregorian.date(from: DateComponents(year: 2024, month: 6, day: 1)))
        let june2026 = try #require(gregorian.date(from: DateComponents(year: 2026, month: 6, day: 1)))
        #expect(!Copy.day("2024-10-19", now: june2024, calendar: gregorian, locale: english).contains("2024"))
        #expect(Copy.day("2024-10-19", now: june2026, calendar: gregorian, locale: english).contains("2024"))
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = .gmt
        #expect(!Copy.day("2024-10-19", now: june2024, calendar: buddhist, locale: english).contains("2567"))
        #expect(Copy.day("2024-10-19", now: june2026, calendar: buddhist, locale: english).contains("2567"))
        // The day itself is the one its key names, whatever the calendar.
        #expect(Copy.day("2024-10-19", now: june2024, calendar: gregorian, locale: english).contains("19"))
    }

    /// The same year number in two eras is two years: October 1996 is Heisei 8 and June 2026
    /// Reiwa 8 in the Japanese calendar, so the 1996 day shows its year, and its era.
    @Test func dayTitlesTellErasApart() throws {
        let english = Locale(identifier: "en_US")
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .gmt
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = .gmt
        let june1996 = try #require(gregorian.date(from: DateComponents(year: 1996, month: 6, day: 1)))
        let june2026 = try #require(gregorian.date(from: DateComponents(year: 2026, month: 6, day: 1)))
        #expect(japanese.dateComponents([.era, .year], from: june1996).year == japanese.dateComponents([.era, .year], from: june2026).year)
        let sameYear = Copy.day("1996-10-19", now: june1996, calendar: japanese, locale: english)
        let years = Copy.day("1996-10-19", now: june2026, calendar: japanese, locale: english)
        #expect(years != sameYear && years.contains("8") && years.count > sameYear.count)
    }
}
