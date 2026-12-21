import AppKit
import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct ArrangementTests {
    @MainActor @Test func gallery() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        let items = [mock("a", .still), mock("b", .live), mock("c", .video, day: 1), mock("d", .other, day: 1)]
        model.replace(items)
        #expect(model.selectedID == "a")
        #expect(model.sections.map(\.id) == ["1970-01-01","1970-01-02"])
        #expect(Filter.allCases.map(model.count) == [3,2,1,1,0,0,4])
        #expect(model.filter == .gallery && model.sections.flatMap(\.items).map(\.id) == ["a","b","c"])
        model.move(1)
        model.hoveredID = "c"
        #expect(model.selectedID == "b" && model.focus?.id == "c")
        model.setFilter(.photos)
        #expect(model.filtered.map(\.id) == ["a","b"] && model.selectedID == "b")
        model.replace([items[1],items[2]])
        #expect(model.selectedID == "b")
        // Photos has nothing left: Gallery stands in, and Photos is still what was asked for.
        model.replace([items[2]])
        #expect(model.filter == .gallery && model.requestedFilter == .photos && model.selectedID == "c")
        model.replace([])
        #expect(model.selected == nil)
    }

    /// An order that doesn't apply falls back to Date, oldest first, without forgetting the
    /// folder's choice: Length outside the sections that play, Folder without subfolders.
    @MainActor @Test func unavailableOrdersFallBackToDate() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sorts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let prefs = Preferences(ephemeral: true)
        let clips = [file("a.mov", .video, length: 30), file("b.mov", .video, length: 300), file("p.jpg")]
        @MainActor func open() async throws -> ViewerModel {
            let m = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in nil })
            m.receive(OpenRequest(dir))
            for _ in 0..<200 where m.loading { try await Task.sleep(for: .milliseconds(10)) }
            m.replace(clips)
            return m
        }
        let first = try await open()
        #expect(first.sort == .standard)
        first.setFilter(.videos)
        first.setSort(.length)
        first.reverseSort()
        #expect(first.sort == SortChoice(order: .length, ascending: true) && first.filtered.map(\.id) == ["a.mov", "b.mov"])
        first.stop()

        // Reopened: Gallery can't sort by Length, so Date; Videos brings Length back, shortest first.
        let again = try await open()
        #expect(again.savedSort == SortChoice(order: .length, ascending: true))
        #expect(again.filter == .gallery && again.sort == .standard)
        again.setFilter(.videos)
        #expect(again.sort == SortChoice(order: .length, ascending: true))
        // A batch that briefly empties Videos falls back to Date and keeps the choice.
        again.replace([file("p.jpg")])
        #expect(again.sort == .standard && again.savedSort.order == .length)
        again.replace(clips)
        #expect(again.filter == .videos && again.sort.order == .length)
        // Folder applies only with subfolders.
        #expect(!SortOrder.folder.available(in: .gallery, recursive: false) && SortOrder.folder.available(in: .gallery, recursive: true))
        again.stop()
    }

    /// The deck, the keyboard and a slideshow walk the order in effect, and the selection survives
    /// a regroup.
    @MainActor @Test func everythingFollowsTheOrder() async throws {
        let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in blankImage() })
        defer { m.stop() }
        let c = file("c.jpg", day: 1), a = file("a.jpg", day: 2), b = file("b.jpg", day: 3)
        m.replace([c, a, b])
        m.select(a)
        m.setSort(.name)
        #expect(m.filtered.map(\.id) == ["a.jpg", "b.jpg", "c.jpg"] && m.selectedID == "a.jpg")
        m.move(1)
        #expect(m.selectedID == "b.jpg")
        m.activate(c)
        #expect(m.stageItems.map(\.id) == ["a.jpg", "b.jpg", "c.jpg"])
        m.reverseSort()
        #expect(m.stageItems.map(\.id) == ["c.jpg", "b.jpg", "a.jpg"] && m.selectedID == "c.jpg" && m.onStage)

        // Mid-show the order changes: the show re-sorts and carries on from the slide showing.
        m.closeStage()
        m.setSort(.date)
        m.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        m.slideshow?.advance(1)
        #expect(m.selectedID == "a.jpg")
        m.setSort(.name)
        #expect(m.slideshow != nil && m.selectedID == "a.jpg" && m.stageItems.map(\.id) == ["a.jpg", "b.jpg", "c.jpg"])
    }

    /// The hero's rings are capture days in every order; a group's Play plays that group.
    @MainActor @Test func daysAndGroupsPlayTheirOwn() {
        let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil })
        defer { m.stop() }
        let aDay1 = file("apple.jpg", day: 1), zDay1 = file("zoo.jpg", day: 1), aDay2 = file("ant.jpg", day: 2)
        let long = file("long.mov", .video, day: 1, length: 300), short = file("short.mov", .video, day: 1, length: 20)
        let song = file("song.m4a", .audio, day: 1, length: 200)
        m.replace([zDay1, aDay1, aDay2, long, short, song])
        m.setSort(.name)
        // A day spanning two name groups plays the whole day, in name order.
        #expect(m.slides(day: "1970-01-02").map(\.id) == ["apple.jpg", "long.mov", "short.mov", "zoo.jpg"])
        // A group spanning two days plays only that group.
        #expect(m.slides(group: "name:A").map(\.id) == ["ant.jpg", "apple.jpg"])
        #expect(m.days == ["1970-01-02", "1970-01-03"])
        // Videos by Length: a day's ring plays its videos, longest first; a day without is off.
        m.setFilter(.videos)
        m.setSort(.length)
        #expect(m.slides(day: "1970-01-02").map(\.id) == ["long.mov", "short.mov"])
        #expect(m.slides(day: "1970-01-03").isEmpty)
        m.startSlideshow(day: "1970-01-02") { _ in try await Task.sleep(for: .seconds(60)) }
        m.slideshow?.advance(1)
        m.endSlideshow()
        #expect(m.onStage && m.selectedID == "short.mov")
        // In Music every ring is off.
        m.closeStage()
        m.setFilter(.music)
        #expect(m.days.allSatisfy { m.slides(day: $0).isEmpty })
    }

    /// A big folder sorts off the main actor; a provisional batch's sort that's overtaken by the
    /// final one never lands after it.
    @MainActor @Test func anOvertakenSortIsDropped() async throws {
        let m = ViewerModel(preferences: Preferences(ephemeral: true), deck: PhotoDeck { _ in nil })
        defer { m.stop() }
        let provisional = (0..<1_500).map { file("p\($0).jpg", day: $0 % 30) }
        let final = (0..<1_600).map { file("f\($0).jpg", day: $0 % 30) }
        m.replace(provisional)
        m.replace(final)
        for _ in 0..<300 where m.items.count != 1_600 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.items.count == 1_600 && m.filtered.count == 1_600 && m.filtered.allSatisfy { $0.id.hasPrefix("f") })
    }

    /// A final publication still being sorted is the source for any regroup asked for meanwhile:
    /// a sort or section change never drops it, and a restart drops it with everything else.
    @MainActor @Test func aPendingPublicationIsNeverLost() async throws {
        let m = bigModel()
        defer { m.stop() }
        let early = (0..<512).map { file("e\($0).jpg", day: $0 % 9) }
        m.replace(early)
        let final = (0..<1_500).map { file(String(format: "f%04d.jpg", 1_499 - $0), day: $0 % 9) }
            + (0..<20).map { file("d\($0).txt", .document, day: 1) }
        m.replace(final, arrival: true)
        // The list shows once sorted; the arrival with it.
        #expect(m.items.count == 512 && m.watchRevision == 0)
        m.setSort(.name)
        // The deal asked for here survives the publication that was already pending: it lands with
        // the change of order rather than ending it.
        let dealt = m.regroup.generation
        try await settle(m)
        #expect(m.items.count == 1_520 && m.watchRevision == 1)
        #expect(m.regroup.generation == dealt)
        #expect(m.filtered.count == 1_500 && m.filtered.first?.id == "f0000.jpg" && m.sort.order == .name)
        // A publication newer than the change of order does end its deal.
        m.reverseSort()
        let reversed = m.regroup.generation
        m.replace(final + [file("h.jpg")])
        try await settle(m)
        #expect(m.regroup.generation > reversed)
        m.reverseSort()
        try await settle(m)
        // A section change meanwhile commits with the publication too.
        m.replace(final + [file("g.jpg")])
        m.setFilter(.documents)
        try await settle(m)
        #expect(m.items.count == 1_521 && m.filter == .documents && m.filtered.count == 20)
        // Stopping (leaving the folder, a restart) drops the sort under way.
        m.replace(early + [file("late.jpg")] + (0..<1_000).map { file("x\($0).jpg") })
        m.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.items.count == 1_521 && !m.arranging)
    }

    /// Whatever was chosen while a big section sorted stands when it lands: a file opened from
    /// elsewhere, or a step on the deck.
    @MainActor @Test func theLatestChoiceSurvivesASort() async throws {
        let m = bigModel()
        defer { m.stop() }
        let photo = file("photo.jpg", day: 1)
        let papers = (0..<1_200).map { file(String(format: "paper %04d.pdf", $0), .document, day: 2) }
        m.replace([photo] + papers)
        m.activate(photo)
        #expect(m.onStage && m.selected == photo)
        // Opening the 500th paper moves to Documents, which sorts off the main actor.
        m.activate(papers[500])
        try await settle(m)
        #expect(m.filter == .documents && m.selected == papers[500] && m.onStage)
        #expect(m.stageItems.count == 1_200 && m.stageItems.contains(papers[500]))
        // A step while the order changes is kept.
        m.setSort(.name)
        m.step(1)
        let stepped = m.selectedID
        try await settle(m)
        #expect(m.selectedID == stepped && m.onStage)
    }

    /// A tap on the highlighted Date pill while it shows only as the fallback saves Date.
    @MainActor @Test func tappingTheFallbackPillSavesIt() async throws {
        let m = bigModel()
        defer { m.stop() }
        m.replace([file("a.mov", .video, length: 3), file("b.mov", .video, length: 30), file("p.jpg")])
        m.setFilter(.videos)
        m.setSort(.length)
        m.setFilter(.gallery)
        #expect(m.sort == .standard && m.savedSort.order == .length)
        SortSwitch.pick(.date, in: m)
        try await Task.sleep(for: .milliseconds(50))
        #expect(m.savedSort == .standard)
        m.setFilter(.videos)
        #expect(m.sort == .standard)
    }

    /// New content or another section ends a deal under way.
    @MainActor @Test func aPublicationEndsADeal() {
        let m = bigModel()
        defer { m.stop() }
        m.replace([file("a.jpg"), file("b.jpg")])
        m.regroup.active = true
        m.regroup.cards = [RegroupState.Card(id: "a.jpg", tone: .placeholder(for: "a"), center: .zero, size: .zero)]
        let generation = m.regroup.generation
        m.replace([file("a.jpg"), file("c.jpg")])
        #expect(!m.regroup.active && m.regroup.cards.isEmpty && m.regroup.generation > generation)
    }

    /// The hero keeps every dated day of the folder: in Videos a photo-only day stays, dimmed.
    @MainActor @Test func theHeroKeepsEveryDay() {
        let m = bigModel()
        defer { m.stop() }
        m.replace([file("photo.jpg", day: 1), file("clip.mov", .video, day: 2, length: 5)])
        m.setFilter(.videos)
        #expect(m.days == ["1970-01-02", "1970-01-03"])
        #expect(m.slides(day: "1970-01-02").isEmpty && !m.slides(day: "1970-01-03").isEmpty)
    }

    /// A pending section can't take an explicitly opened file away, nor outlive a change back to
    /// the section showing; both asked for without yielding.
    @MainActor @Test func aPendingSectionFollowsTheLatestRequest() async throws {
        let m = bigModel()
        defer { m.stop() }
        let paper = file("paper.pdf", .document, day: 1)
        // Only documents so far: Gallery is asked for, Documents shows.
        m.replace([paper])
        #expect(m.requestedFilter == .gallery && m.filter == .documents)
        let photos = (0..<1_200).map { file(String(format: "p%04d.jpg", $0), day: 2) }
        m.replace([paper] + photos)
        m.activate(paper)
        try await settle(m)
        #expect(m.filter == .documents && m.selected == paper && m.onStage && m.stageItems == [paper])

        m.closeStage()
        m.setFilter(.gallery)
        try await settle(m)
        #expect(m.filter == .gallery)
        m.replace([paper] + photos + (0..<1_100).map { file("d\($0).txt", .document, day: 3) })
        try await settle(m)
        m.setFilter(.documents)
        m.setFilter(.gallery)
        try await settle(m)
        #expect(m.filter == .gallery && m.requestedFilter == .gallery && m.filtered.count == 1_200)
    }

    /// Picking the order that's showing as a fallback saves it: Date chosen in Gallery stays Date
    /// back in Videos.
    @MainActor @Test func choosingTheFallbackSavesIt() {
        let m = bigModel()
        defer { m.stop() }
        m.replace([file("a.mov", .video, length: 3), file("b.mov", .video, length: 30), file("p.jpg")])
        m.setFilter(.videos)
        m.setSort(.length)
        m.setFilter(.gallery)
        #expect(m.sort == .standard && m.savedSort.order == .length)
        m.setSort(.date)
        #expect(m.savedSort == .standard)
        m.setFilter(.videos)
        #expect(m.sort == .standard)
    }

    /// Folder, saved reversed, comes back reversed when subfolders are included again.
    @MainActor @Test func folderReturnsWithSubfolders() {
        let m = bigModel()
        defer { m.stop() }
        let nested = [file("top.jpg"), file("a/one.jpg"), file("b/two.jpg")]
        m.recursive = true
        m.replace(nested)
        m.setSort(.folder)
        m.reverseSort()
        #expect(m.sort == SortChoice(order: .folder, ascending: false) && m.sections.map(\.id) == ["folder:", "folder:b", "folder:a"])
        m.recursive = false
        m.replace([nested[0]])
        #expect(m.sort == .standard && m.savedSort == SortChoice(order: .folder, ascending: false))
        m.recursive = true
        m.replace(nested)
        #expect(m.sort == SortChoice(order: .folder, ascending: false) && m.sections.map(\.id) == ["folder:", "folder:b", "folder:a"])
    }

    /// Folder, chosen and reversed with subfolders, is saved for the folder: reopened without
    /// subfolders it shows Date and keeps the choice, and including them brings it back reversed.
    @MainActor @Test func folderReopensReversedWithSubfolders() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "sorts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let prefs = Preferences(ephemeral: true)
        let nested = [file("top.jpg"), file("a/one.jpg"), file("b/two.jpg")]
        @MainActor func loaded(_ m: ViewerModel) async throws {
            for _ in 0..<200 where m.loading { try await Task.sleep(for: .milliseconds(10)) }
        }
        let first = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in nil })
        first.receive(OpenRequest(dir))
        try await loaded(first)
        first.toggleSubfolders()
        try await loaded(first)
        first.replace(nested)
        first.setSort(.folder)
        first.reverseSort()
        #expect(first.sort == SortChoice(order: .folder, ascending: false))
        first.stop()

        let again = ViewerModel(preferences: prefs, deck: PhotoDeck { _ in nil })
        again.receive(OpenRequest(dir))
        try await loaded(again)
        again.replace([nested[0]])
        #expect(!again.recursive && again.sort == .standard && again.savedSort == SortChoice(order: .folder, ascending: false))
        again.toggleSubfolders()
        try await loaded(again)
        again.replace(nested)
        #expect(again.sort == SortChoice(order: .folder, ascending: false) && again.sections.map(\.id) == ["folder:", "folder:b", "folder:a"])
        again.stop()
    }

    /// Return on an item in a section sorted its own way opens it there: the section, the order and
    /// the deck's neighbours on either side are the ones the gallery showed.
    @MainActor @Test func returnKeepsSectionOrderAndNeighbours() {
        let photo = file("photo.jpg", day: 1)
        let clips = [file("short.mov", .video, length: 5), file("mid.mov", .video, length: 30), file("long.mov", .video, length: 300)]
        let lives = [file("l1.heic", .live, motion: 1.5), file("l2.heic", .live, motion: 2.5), file("l3.heic", .live, motion: 3)]
        let papers = [file("b paper.pdf", .document), file("d paper.pdf", .document)]
        let others = [file("a.jpg"), file("c.jpg"), file("e.jpg")]
        for (section, order, target, expected) in [
            (Filter.videos, SortOrder.length, "mid.mov", ["long.mov", "mid.mov", "short.mov"]),
            (.live, .length, "l2.heic", ["l3.heic", "l2.heic", "l1.heic"]),
            (.all, .name, "b paper.pdf", ["a.jpg", "b paper.pdf", "c.jpg", "d paper.pdf", "e.jpg", "l1.heic", "l2.heic", "l3.heic",
                                          "long.mov", "mid.mov", "photo.jpg", "short.mov"]),
        ] {
            let m = bigModel()
            defer { m.stop() }
            m.replace([photo] + clips + lives + papers + others)
            m.setFilter(section)
            m.setSort(order)
            let shown = m.filtered.map(\.id)
            #expect(shown == expected, "\(section)")
            guard let index = shown.firstIndex(of: target), index > 0, index + 1 < shown.count,
                  let item = m.filtered.first(where: { $0.id == target }) else { Issue.record("\(section): \(target) not inside"); continue }
            m.select(item)
            #expect(m.key(keyDown(36, "\r")))
            #expect(m.onStage && m.filter == section && m.sort.order == order && m.selected?.id == target, "\(section)")
            #expect(m.filtered.map(\.id) == shown, "\(section)")
            #expect(m.key(keyDown(124)) && m.selected?.id == shown[index + 1], "\(section)")
            #expect(m.key(keyDown(123)) && m.key(keyDown(123)) && m.selected?.id == shown[index - 1], "\(section)")
        }
    }

    /// Leaving a section while a sort is under way cleans up first: a photo open on stage goes back
    /// to the new section's grid; nothing else opens.
    @MainActor @Test func aSectionChangeMidSortClosesTheStage() async throws {
        let m = bigModel()
        defer { m.stop() }
        let paper = file("paper.pdf", .document, day: 1)
        let photos = (0..<1_200).map { file(String(format: "p%04d.jpg", $0), day: 2) }
        m.replace([paper] + photos)
        try await settle(m)
        m.activate(photos[3])
        m.setSort(.name)
        m.setFilter(.documents)
        #expect(!m.onStage)
        try await settle(m)
        #expect(m.filter == .documents && !m.onStage && m.selected == paper && m.sort.order == .name)
    }

    /// Choosing the Date fallback while the asked-for section still sorts by the saved order lands
    /// Date there: the groups are days.
    @MainActor @Test func theFallbackChoiceReachesAPendingSort() async throws {
        let m = bigModel()
        defer { m.stop() }
        let clips = (0..<1_200).map { file(String(format: "c%04d.mov", $0), .video, day: $0 % 5, length: Double($0 % 700)) }
        m.replace(clips + [file("p.jpg")])
        try await settle(m)
        m.setFilter(.videos)
        try await settle(m)
        m.setSort(.length)
        try await settle(m)
        m.setFilter(.gallery)
        try await settle(m)
        #expect(m.sort == .standard)
        m.setFilter(.videos)
        m.setSort(.date)
        try await settle(m)
        #expect(m.filter == .videos && m.savedSort == .standard && m.sort == .standard)
        #expect(m.sections.allSatisfy { $0.day != nil })
    }

    /// A switch to another section starts on its first item; a rescan of the same section keeps
    /// the selection's place.
    @MainActor @Test func anotherSectionStartsAtItsFirst() {
        let m = bigModel()
        defer { m.stop() }
        let photos = (0..<200).map { file(String(format: "p%03d.jpg", $0), day: 1) }
        let papers = (0..<20).map { file(String(format: "d%02d.txt", $0), .document, day: 2) }
        m.replace(photos + papers)
        m.select(photos[100])
        m.setFilter(.documents)
        #expect(m.selected == papers[0])
        m.setFilter(.gallery)
        m.select(photos[100])
        m.replace(photos.filter { $0 != photos[100] } + papers)
        #expect(m.selected == photos[101])
    }

    /// Asking again for the section showing, or pinning it, while a change of order sorts doesn't
    /// lose the deal: the order's revision still advances.
    @MainActor @Test func aRepeatedRequestKeepsTheDeal() async throws {
        let m = bigModel()
        defer { m.stop() }
        let photos = (0..<1_200).map { file(String(format: "p%04d.jpg", 1_199 - $0), day: $0 % 9) }
        m.replace(photos)
        try await settle(m)
        var revision = m.sortRevision
        m.setSort(.name)
        m.setFilter(.gallery)
        try await settle(m)
        #expect(m.sortRevision == revision + 1 && m.filtered.first?.id == "p0000.jpg")
        revision = m.sortRevision
        m.reverseSort()
        m.pinShowing()
        try await settle(m)
        #expect(m.sortRevision == revision + 1 && m.filtered.first?.id == "p1199.jpg")
    }

    /// A day group's Play fixes its members: a photo published on that day later doesn't join.
    @MainActor @Test func aDayGroupsShowKeepsItsMembers() {
        let m = bigModel()
        defer { m.stop() }
        let first = file("x.jpg", day: 1), second = file("y.jpg", day: 1), elsewhere = file("z.jpg", day: 2)
        m.replace([first, second, elsewhere])
        m.select(second)
        m.startSlideshow(group: "1970-01-02") { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.selected == first && m.slideshow?.members == [first.id, second.id])
        m.setSort(.name)
        m.replace([first, second, elsewhere, file("w.jpg", day: 1)])
        #expect(m.stageItems.map(\.id) == ["x.jpg", "y.jpg"])
    }

    /// A show in All that folds into Gallery (its last document gone) keeps the order showing and
    /// follows a later change of it.
    @MainActor @Test func aFoldedShowKeepsTheOrderShowing() async throws {
        let m = bigModel()
        defer { m.stop() }
        let z = file("z.jpg", day: 1), a = file("a.jpg", day: 2), paper = file("paper.pdf", .document, day: 3)
        m.replace([z, a, paper])
        m.setFilter(.all)
        m.setSort(.name)
        m.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.slideshow?.scope == .all)
        m.replace([z, a])
        #expect(m.filter == .gallery && m.slideshow != nil)
        #expect(m.stageItems.map(\.id) == ["a.jpg", "z.jpg"])
        m.reverseSort()
        #expect(m.stageItems.map(\.id) == ["z.jpg", "a.jpg"])

        // At scale: a show in All of 5,000 photos and a PDF, the PDF removed under it. Through each
        // change of order (sorted off the main actor) the show keeps the gallery's order exactly.
        m.endSlideshow(closing: true)
        let photos = (0..<5_000).map { file(String(format: "p%04d.jpg", 4_999 - $0), day: $0 % 40, hour: $0 % 24) }
        m.replace(photos + [paper])
        try await settle(m)
        m.setFilter(.all)
        try await settle(m)
        m.startSlideshow { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.slideshow?.scope == .all)
        m.replace(photos)
        try await settle(m)
        #expect(m.filter == .gallery && m.slideshow != nil && m.filtered.count == 5_000)
        #expect(m.stageItems.map(\.id) == m.filtered.map(\.id))
        for order in [SortOrder.date, .name, .size] {
            m.setSort(order)
            try await settle(m)
            #expect(m.sort.order == order && m.stageItems.map(\.id) == m.filtered.map(\.id), "\(order)")
            m.reverseSort()
            try await settle(m)
            #expect(m.stageItems.map(\.id) == m.filtered.map(\.id), "\(order) reversed")
        }
    }

    /// The sections on offer are observed: a photo-only folder gaining its first PDF tells the dock.
    @MainActor @Test func availabilityIsObserved() {
        let m = bigModel()
        defer { m.stop() }
        m.replace([file("a.jpg"), file("b.jpg")])
        #expect(!m.visibleFilters.contains(.documents))
        final class Flag: @unchecked Sendable { var raised = false }
        let changed = Flag()
        withObservationTracking { _ = m.visibleFilters } onChange: { changed.raised = true }
        m.replace([file("a.jpg"), file("b.jpg"), file("c.pdf", .document)])
        #expect(changed.raised && m.visibleFilters.contains(.documents))
    }

    /// A slideshow asked for while a publication is pending is checked again after its pin commits
    /// that publication: a group whose members all went doesn't start; one whose first went starts
    /// on the next.
    @MainActor @Test func aShowLooksAgainAfterItsPin() {
        let m = bigModel()
        defer { m.stop() }
        let a = file("A.jpg", day: 1), b = file("B.jpg", day: 2), paper = file("paper.pdf", .document, day: 3)
        m.replace([a, b, paper])
        m.setFilter(.all)
        m.replace([a, b])
        #expect(m.filter == .gallery && m.requestedFilter == .all)
        let papers = (0..<1_200).map { file(String(format: "d%04d.pdf", $0), .document, day: 4) }
        m.replace([b] + papers)
        m.startSlideshow(group: "1970-01-02") { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.slideshow == nil && !m.onStage)

        // Two members, the first gone with the pin: the show starts on the other.
        let a2 = file("A2.jpg", day: 1)
        m.setFilter(.all)
        m.replace([a, a2, b])
        #expect(m.filter == .gallery)
        m.replace([a2, b] + papers)
        m.startSlideshow(group: "1970-01-02") { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.slideshow != nil && m.selected == a2)

        // Three members, the first gone and the last selected: the group starts on its first left,
        // not on the selection.
        m.endSlideshow(closing: true)
        let a3 = file("A3.jpg", day: 1)
        m.setFilter(.all)
        m.replace([a, a2, a3, b])
        #expect(m.filter == .gallery && m.requestedFilter == .all)
        m.select(a3)
        m.replace([a2, a3, b] + papers)
        m.startSlideshow(group: "1970-01-02") { _ in try await Task.sleep(for: .seconds(60)) }
        #expect(m.slideshow != nil && m.selected == a2)
    }

    /// Right after a change of order, before any new report, ↓ doesn't go by the old layout's frames.
    @MainActor @Test func downAfterAReversalUsesTheNewOrder() {
        let m = bigModel()
        defer { m.stop() }
        let names = (1...8).map { (n: Int) in file("A\(n).jpg", day: n) }
        m.replace(names)
        m.setSort(.name)
        let revision = m.contentRevision
        m.registerFrame("A1.jpg", CGRect(x: 0, y: 0, width: 100, height: 100), serial: 1, revision: revision)
        m.registerFrame("A5.jpg", CGRect(x: 0, y: 200, width: 100, height: 100), serial: 2, revision: revision)
        m.select(names[0])
        m.reverseSort()
        #expect(m.frames.isEmpty)
        m.vertical(1)
        // A1 is last now: nothing below it.
        #expect(m.selected == names[0])
    }

    /// A section no bigger than `offMainSort` is sorted and handed over inside the call.
    @MainActor @Test func aSmallSectionSortsInTheCall() {
        let arranger = Arranger()
        var applied: [GallerySection]?
        arranger.arrange((0..<Arranger.offMainSort).map { mock("s\($0)", .still) }, SortChoice(order: .name)) { applied = $0 }
        #expect(applied?.reduce(0) { $0 + $1.items.count } == Arranger.offMainSort && !arranger.arranging)
    }

    /// Of two requests, only the latest lands: a big sort held back is dropped when a small one
    /// is asked for after it, and one asked for after cancel() never lands. Each is superseded or
    /// cancelled before the main actor is let go, so the hold (debug builds only) just widens
    /// the window.
    @MainActor @Test func onlyTheLatestSortApplies() async throws {
        let arranger = Arranger()
        #if DEBUG
        arranger.delay = .milliseconds(200)
        #endif
        let big = (0...Arranger.offMainSort).map { mock("b\($0)", .still) }
        var landed: [Int] = []
        arranger.arrange(big, SortChoice(order: .name)) { landed.append($0.reduce(0) { $0 + $1.items.count }) }
        #expect(arranger.arranging && landed.isEmpty)
        arranger.arrange([mock("a", .still)], SortChoice(order: .name)) { landed.append($0.reduce(0) { $0 + $1.items.count }) }
        #expect(!arranger.arranging && landed == [1])
        arranger.arrange(big, SortChoice(order: .name)) { landed.append($0.reduce(0) { $0 + $1.items.count }) }
        arranger.cancel()
        try await Task.sleep(for: .milliseconds(600))
        #expect(!arranger.arranging && landed == [1])
        #if DEBUG
        arranger.delay = nil
        #endif
        arranger.arrange(big, SortChoice(order: .name)) { landed.append($0.reduce(0) { $0 + $1.items.count }) }
        try await eventually { !arranger.arranging }
        #expect(landed == [1, big.count])
    }

    /// A list without the hovered item lets the hover go.
    @MainActor @Test func aHoveredItemThatLeavesIsLetGo() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        model.replace([mock("a", .still), mock("b", .still)])
        model.hoveredID = "b"
        model.replace([mock("a", .still), mock("b", .still), mock("c", .still)])
        #expect(model.hoveredID == "b")
        model.replace([mock("a", .still)])
        #expect(model.hoveredID == nil)
    }

    /// A preview stops when its item changes under it (the file rewritten), and plays on when
    /// the list changes around it.
    @MainActor @Test func aPreviewStopsWhenItsItemChanges() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true), preview: Preview())
        defer { model.stop() }
        let clip = mock("clip.mov", .video)
        model.replace([clip, mock("a", .still)])
        model.preview.start(clip, owner: model)
        model.replace([clip, mock("a", .still), mock("b", .still)])
        #expect(model.preview.item == clip)
        var rewritten = Metadata(kind: .video)
        rewritten.duration = 12
        model.replace([MediaItem(id: clip.id, primary: MediaFile(stamp: clip.primary.stamp, metadata: rewritten)), mock("a", .still)])
        #expect(model.preview.item == nil)
    }

    /// An unreadable mark lasts as long as its item is in the folder: gone with it, it doesn't
    /// come back when the item does.
    @MainActor @Test func failuresFollowTheItems() {
        let model = ViewerModel(preferences: Preferences(ephemeral: true))
        let a = mock("a", .still), b = mock("b", .still)
        model.replace([a, b])
        model.markFailed(a)
        model.replace([a, b, mock("c", .still)])
        #expect(model.failed(a))
        model.replace([b])
        model.replace([a, b])
        #expect(!model.failed(a))
    }
}
