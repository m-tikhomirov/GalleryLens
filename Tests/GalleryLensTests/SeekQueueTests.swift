import CoreGraphics
import Foundation
import Observation
import Testing
@testable import MediaIndex
@testable import GalleryLens

@Suite struct SeekQueueTests {
    /// A seek parked until its group is laid out never fires after a newer one landed, and a wheel
    /// right after a jump voids that jump's landing check.
    @MainActor @Test func olderSeeksNeverWin() {
        let queue = SeekQueue()
        let a = queue.ask("a", anchor: .center, animated: true)
        #expect(queue.admit(a))
        queue.park(a)
        let b = queue.ask("b", anchor: .center, animated: true)
        #expect(queue.admit(b))
        #expect(queue.unpark() == nil)

        let jump = queue.ask("far", anchor: .center, animated: false)
        #expect(queue.admit(jump) && queue.isCurrent(jump.request))
        queue.userTookOver()
        #expect(!queue.isCurrent(jump.request))

        // During a glide, later seeks wait, latest only; the user scrolling drops them.
        let short = queue.ask("next", anchor: .center, animated: true)
        #expect(queue.admit(short))
        let glide = queue.startGlide()
        #expect(!queue.admit(queue.ask("x", anchor: .center, animated: true)))
        let last = queue.ask("y", anchor: .center, animated: true)
        #expect(!queue.admit(last))
        #expect(queue.endGlide(glide) == last && !queue.gliding)
        let again = queue.startGlide()
        #expect(!queue.admit(queue.ask("z", anchor: .center, animated: true)))
        queue.userTookOver()
        #expect(queue.endGlide(again) == nil && queue.waiting == nil)
        // A parked seek voided by the user stays void.
        let late = queue.ask("w", anchor: nil, animated: false)
        queue.park(late)
        queue.userTookOver()
        #expect(queue.unpark() == nil && !queue.admit(late))
    }
}
