// Run from package-media:
// swiftc ../package-media-kit-video/ios/Classes/plugin/PictureInPictureSeek.swift \
//   tool/test_pip_seek.swift -o /tmp/opx-pip-seek-test && /tmp/opx-pip-seek-test
@main
struct PictureInPictureSeekTests {
  static func main() {
    let cases: [(Double, Double, Double, Bool, Double?)] = [
      (30, 120, 10, true, 40),
      (30, 120, -10, true, 20),
      (30, 120, 15, true, 45),
      (30, 120, -15, true, 15),
      (5, 120, -10, true, 0),
      (115, 120, 10, true, 120),
      (0, 120, -10, true, 0),
      (120, 120, 10, true, 120),
      (30, 120, 0, true, 30),
      (30, 120, 10, false, nil),
      (30, 0, 10, true, nil),
      (30, .infinity, 10, true, nil),
      (30, .nan, 10, true, nil),
      (.nan, 120, 10, true, nil),
      (30, 120, .nan, true, nil),
      (30, 120, .infinity, true, nil),
    ]
    for (position, duration, interval, seekable, expected) in cases {
      let actual = PictureInPictureSeek.target(position: position, duration: duration,
        interval: interval, seekable: seekable)
      precondition(actual == expected, "Unexpected PiP seek: \(actual as Any), expected \(expected as Any)")
    }
    print("Picture in Picture seek: \(cases.count) cases passed")
  }
}
