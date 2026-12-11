import CoreImage
import Metal

/// Convert the bridge's top-down Metal rows to Core Image's bottom-left
/// coordinates before rendering into an AVFoundation pixel buffer. Both the
/// IOSurface and float-readback transports use this same row ordering.
enum AppleHdrFrameImage {
  static func image(from texture: MTLTexture, colorSpace: CGColorSpace) -> CIImage? {
    guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) else {
      return nil
    }
    return image.oriented(.downMirrored)
  }
}
