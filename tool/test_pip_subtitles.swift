// Run from package-media; an optional folder receives the pictures:
// swiftc -parse-as-library ../package-media-kit-video/ios/Classes/plugin/PictureInPictureSubtitles.swift \
//   tool/test_pip_subtitles.swift -o /tmp/opx-pip-subtitles-test && /tmp/opx-pip-subtitles-test
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

@main
struct PictureInPictureSubtitlesTests {
  /// Where a grey frame has white letters, in points from the window's bottom.
  struct Drawn { var left = Int.max, right = -1, top = -1, bottom = Int.max, white = 0 }

  /// The value, or a stop that says what the system did not give.
  static func need<T>(_ value: T?, _ what: String) -> T {
    guard let value else { fatalError("no \(what)") }
    return value
  }

  static func draw(_ text: String, _ name: String, scale: CGFloat = 1,
                   window: CGSize = CGSize(width: 240, height: 135),
                   width: Int = 960, height: Int = 540) -> Drawn {
    var created: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &created)
    let frame = need(created, "pixel buffer")
    CVPixelBufferLockBaseAddress(frame, [])
    let row = CVPixelBufferGetBytesPerRow(frame)
    let data = need(CVPixelBufferGetBaseAddress(frame), "pixels")
      .assumingMemoryBound(to: UInt8.self)
    for i in 0..<row * height { data[i] = i % 4 == 3 ? 255 : 120 }
    PictureInPictureSubtitles().draw(text, scale: scale, window: window, into: frame)
    var drawn = Drawn()
    for y in 0..<height { for x in 0..<width where data[y * row + x * 4] > 240 {
      drawn.white += 1
      drawn.left = min(drawn.left, x); drawn.right = max(drawn.right, x)
      drawn.top = max(drawn.top, height - 1 - y); drawn.bottom = min(drawn.bottom, height - 1 - y)
    } }
    if CommandLine.arguments.count > 1 {
      let context = need(CGContext(data: data, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), "context")
      let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png")
      let file = need(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil), "file")
      CGImageDestinationAddImage(file, need(context.makeImage(), "image"), nil)
      CGImageDestinationFinalize(file)
    }
    return drawn
  }

  static func main() {
    // Nothing selected or spoken leaves the picture alone.
    precondition(draw("", "none").white == 0)
    precondition(draw(" \n ", "blank").white == 0)

    let one = draw("小窗里的字幕 in the window", "one")
    precondition(one.white > 500, "no letters")
    // Centered, at the bottom, and inside the 85 % that the app allows.
    precondition(abs(one.left + one.right - 960) < 12, "not centered: \(one)")
    precondition(one.bottom > 10 && one.top < 180, "not at the bottom: \(one)")

    let wrapped = draw("这是一句比较长的字幕，在小窗里需要换行才能完整显示出来 and it is long", "wrapped")
    precondition(wrapped.left >= 72 && wrapped.right <= 888, "too wide: \(wrapped)")
    precondition(wrapped.top > one.top + 40, "not wrapped: \(wrapped)")

    let large = draw("字幕 Ag", "large", scale: 2), normal = draw("字幕 Ag", "normal")
    precondition(large.top - large.bottom > (normal.top - normal.bottom) * 17 / 10, "not scaled")

    // Many lines shrink instead of losing some.
    let many = draw((1...12).map { "第 \($0) 行字幕 line" }.joined(separator: "\n"), "many", scale: 2)
    precondition(many.top < 540 && many.bottom > 10 && many.white > 500, "cut: \(many)")

    // An upright video in its upright window.
    let upright = draw("竖屏视频的字幕", "upright", window: CGSize(width: 135, height: 240),
                       width: 303, height: 540)
    precondition(upright.white > 200 && upright.left > 10 && upright.right < 293, "cut: \(upright)")
    print("Picture in Picture subtitles: all cases passed")
  }
}
