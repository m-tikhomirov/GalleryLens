import Testing
@testable import GalleryLens

@Suite struct PathTests {
    /// Home is written "~", with one slash after it, whether its own path ends in a slash or not;
    /// a path that only starts with the same letters is left alone.
    @Test func homeAbbreviation() {
        for home in ["/Users/max", "/Users/max/"] {
            #expect("/Users/max/Pictures/Trip/".abbreviating(home: home) == "~/Pictures/Trip/")
            #expect("/Users/max".abbreviating(home: home) == "~")
            #expect("/Users/max/".abbreviating(home: home) == "~")
            #expect("/Users/maxim/Photos".abbreviating(home: home) == "/Users/maxim/Photos")
            #expect("/Volumes/Camera/DCIM".abbreviating(home: home) == "/Volumes/Camera/DCIM")
        }
    }
}
