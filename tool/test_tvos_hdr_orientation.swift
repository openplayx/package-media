// Compile with the shipping tvOS AppleHdrFrameImage.swift on a Metal Mac.
// Read raw CVPixelBuffer rows; no Flutter/desktop/system screenshot is used.
import Foundation
import CoreImage
import CoreVideo
import Metal

@main
struct TvOSHdrOrientationTest {
  static func main() throws {
    guard let device = MTLCreateSystemDefaultDevice(),
          let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ),
          let linear = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020) else {
      fatalError("Metal / BT.2020 color spaces unavailable")
    }
    let context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false,
      .workingColorSpace: linear])
    for (width, height) in [(16, 8), (8, 16)] {
      for format in [MTLPixelFormat.rgba16Float, .rgba32Float] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
          fatalError("Failed to allocate source texture")
        }
        let quadrants: [[Float]] = [[0.5, 0, 0, 1], [0, 0.5, 0, 1],
                                    [0, 0, 0.5, 1], [0.5, 0.5, 0, 1]]
        var pixels = [Float]()
        for y in 0..<height {
          for x in 0..<width {
            pixels += quadrants[(y < height / 2 ? 0 : 2) + (x < width / 2 ? 0 : 1)]
          }
        }
        if format == .rgba16Float {
          let half = pixels.map { Float16($0) }
          half.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { fatalError("Empty source") }
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
              withBytes: base, bytesPerRow: width * 8)
          }
        } else {
          pixels.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { fatalError("Empty source") }
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
              withBytes: base, bytesPerRow: width * 16)
          }
        }
        guard let image = AppleHdrFrameImage.image(from: texture, colorSpace: pq) else {
          fatalError("Failed to import source texture")
        }
        for pixelFormat in [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange] {
          var output: CVPixelBuffer?
          let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true,
          ]
          guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, pixelFormat,
              attributes as CFDictionary, &output) == kCVReturnSuccess, let output = output else {
            fatalError("Failed to allocate destination pixel buffer")
          }
          CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey,
            kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
          CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey,
            kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
          CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey,
            kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
          context.render(image, to: output,
            bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: pq)
          CVPixelBufferLockBaseAddress(output, .readOnly)
          defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
          let points = [(width / 4, height / 4), (3 * width / 4, height / 4),
                        (width / 4, 3 * height / 4), (3 * width / 4, 3 * height / 4)]
          let actual = points.map { x, y in rgb(output, x: x, y: y, format: pixelFormat) }
          let matches = [
            actual[0][0] > actual[0][1] + 0.15 && actual[0][0] > actual[0][2] + 0.15,
            actual[1][1] > actual[1][0] + 0.15 && actual[1][1] > actual[1][2] + 0.15,
            actual[2][2] > actual[2][0] + 0.15 && actual[2][2] > actual[2][1] + 0.15,
            actual[3][0] > actual[3][2] + 0.15 && actual[3][1] > actual[3][2] + 0.15,
          ]
          guard !matches.contains(false) else {
            print("FAIL tvOS pixel rows \(width)x\(height) \(format) CV=\(pixelFormat): \(actual)")
            exit(1)
          }
          print("PASS tvOS pixel rows \(width)x\(height) \(format) CV=\(pixelFormat)")
        }
      }
    }
  }

  static func rgb(_ buffer: CVPixelBuffer, x: Int, y: Int, format: OSType) -> [Double] {
    if format == kCVPixelFormatType_32BGRA {
      guard let address = CVPixelBufferGetBaseAddress(buffer) else { fatalError("Missing BGRA data") }
      let p = address.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4)
        .assumingMemoryBound(to: UInt8.self)
      return [Double(p[2]) / 255, Double(p[1]) / 255, Double(p[0]) / 255]
    }
    guard let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
          let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
      fatalError("Missing ten-bit planes")
    }
    let luma = yBase.advanced(by: y * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0))
      .assumingMemoryBound(to: UInt16.self)
    let chroma = uvBase.advanced(by: (y / 2) * CVPixelBufferGetBytesPerRowOfPlane(buffer, 1))
      .assumingMemoryBound(to: UInt16.self)
    let yy = (Double(luma[x] >> 6) - 64) / 876
    let cb = (Double(chroma[(x / 2) * 2] >> 6) - 512) / 896
    let cr = (Double(chroma[(x / 2) * 2 + 1] >> 6) - 512) / 896
    let r = yy + 1.4746 * cr
    let b = yy + 1.8814 * cb
    let g = (yy - 0.2627 * r - 0.0593 * b) / 0.6780
    return [r, g, b]
  }
}
