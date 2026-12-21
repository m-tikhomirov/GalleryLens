import AppKit
import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct ScrollMotionTests {
    /// Middle-click scrolling: still near the press, then faster with distance either way, to a cap.
    @Test func middleClickScrollingSpeedsUpWithDistance() {
        #expect(AutoScroll.speed(distance: 0) == 0 && AutoScroll.speed(distance: AutoScroll.still) == 0)
        #expect(AutoScroll.speed(distance: -AutoScroll.still) == 0)
        let near = AutoScroll.speed(distance: 40), far = AutoScroll.speed(distance: 200)
        #expect(near > 0 && far > near && AutoScroll.speed(distance: -200) == -far)
        #expect(AutoScroll.speed(distance: 100_000) == AutoScroll.fastest)
    }

    /// A middle click let go at once leaves it running; held a while, or moved with, letting go ends it.
    @Test func middleClickScrollingEndsOnlyAfterADrag() {
        #expect(!AutoScroll.endsOnRelease(held: .milliseconds(120), wandered: false))
        #expect(AutoScroll.endsOnRelease(held: .milliseconds(120), wandered: true))
        #expect(AutoScroll.endsOnRelease(held: .milliseconds(600), wandered: false))
    }

    /// A quick drag let go before any display frame has seen the pointer move still ends it on
    /// release, whichever way it went; a click, a few points' jitter, leaves it running.
    @MainActor @Test func aQuickDragEndsOnReleaseWithNoFrameBetween() {
        let auto = AutoScroll()
        auto.showsCursor = false
        auto.pointer = { CGPoint(x: 100, y: 100) }
        auto.start(in: NSScrollView(), from: CGPoint(x: 100, y: 100), when: 50)
        defer { auto.stop() }
        #expect(auto.endsOnRelease(at: CGPoint(x: 160, y: 100), when: 50.1))
        #expect(auto.endsOnRelease(at: CGPoint(x: 100, y: 40), when: 50.1))
        #expect(!auto.endsOnRelease(at: CGPoint(x: 102, y: 101), when: 50.1))
    }

    /// How long the button was held is the events' times apart: a still hold of 400 ms handed
    /// over back to back (the main thread busy all along) ends it, and a 200 ms click handed
    /// over late doesn't.
    @MainActor @Test func aHoldIsTimedByItsEvents() {
        let auto = AutoScroll()
        auto.showsCursor = false
        auto.pointer = { CGPoint(x: 100, y: 100) }
        auto.start(in: NSScrollView(), from: CGPoint(x: 100, y: 100), when: 50)
        defer { auto.stop() }
        #expect(auto.endsOnRelease(at: CGPoint(x: 100, y: 100), when: 50.4))
        #expect(!auto.endsOnRelease(at: CGPoint(x: 100, y: 100), when: 50.2))
    }

    /// The still point is where the button went down, even when the pointer has already reached
    /// the release point by the time the press is handled: that drag still ends on release.
    @MainActor @Test func theStillPointIsThePressNotThePointerLater() {
        let auto = AutoScroll()
        auto.showsCursor = false
        auto.pointer = { CGPoint(x: 160, y: 100) }
        auto.start(in: NSScrollView(), from: CGPoint(x: 100, y: 100), when: 50)
        defer { auto.stop() }
        #expect(auto.endsOnRelease(at: CGPoint(x: 160, y: 100), when: 50.1))
    }

    /// A wheel step of 30 points, eased frame by frame at 60 Hz and at 120 Hz: it never goes
    /// back, is still on its way 60 ms in, and lands exactly on its target.
    @Test func aWheelStepEasesAndLandsExactly() {
        for hertz in [60.0, 120.0] {
            var y: CGFloat = 0, places: [CGFloat] = [0]
            while y != 30, places.count < 200 {
                y = WheelGlide.eased(from: y, to: 30, dt: 1 / hertz)
                places.append(y)
            }
            let at60ms = places[min(places.count - 1, Int((0.06 * hertz).rounded(.up)))]
            #expect(zip(places, places.dropFirst()).allSatisfy { $0 <= $1 }, "\(hertz) Hz")
            #expect(at60ms < 30 && y == 30, "\(hertz) Hz: \(at60ms) at 60 ms, \(y) at the end")
        }
        // Down as well, and nothing to do when it's there.
        #expect(WheelGlide.eased(from: 30, to: 0, dt: 1 / 60) < 30 && WheelGlide.eased(from: 30, to: 30, dt: 1 / 60) == 30)
    }
}
