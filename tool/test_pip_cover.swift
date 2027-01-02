// Run from package-media:
// swiftc ../package-media-kit-video/ios/Classes/plugin/PictureInPictureCover.swift \
//   tool/test_pip_cover.swift -o /tmp/opx-pip-cover-test && /tmp/opx-pip-cover-test
@main
struct PictureInPictureCoverTests {
  static func main() {
    var cover = PictureInPictureCover()
    precondition(cover.shows(seeking: true, now: 0), "Nothing is covered before another video opens")

    // The size is known long before the first picture, and a frame drawn just
    // before the player reports that one is still the last video's.
    cover.close()
    precondition(!cover.shows(seeking: true, now: 10))
    precondition(!cover.shows(seeking: true, now: 12))
    precondition(!cover.shows(seeking: false, now: 12.01))
    precondition(cover.covers)
    precondition(cover.shows(seeking: false, now: 12.07))
    precondition(cover.shows(seeking: true, now: 12.1), "A jump in the video never covers it")

    // A jump to where the viewer was starts the wait for the picture again.
    cover.close()
    precondition(!cover.shows(seeking: false, now: 20))
    precondition(!cover.shows(seeking: true, now: 20.04))
    precondition(!cover.shows(seeking: false, now: 20.2))
    precondition(cover.shows(seeking: false, now: 20.26))

    // Another one before the first picture; what came before does not count.
    cover.close()
    precondition(!cover.shows(seeking: false, now: 30))
    cover.close()
    precondition(!cover.shows(seeking: false, now: 30.2))

    // A player that never reports the first picture.
    cover.close()
    precondition(!cover.shows(seeking: true, now: 40))
    precondition(!cover.shows(seeking: true, now: 44.9))
    precondition(cover.shows(seeking: true, now: 45))
    print("Picture in Picture cover: passed")
  }
}
