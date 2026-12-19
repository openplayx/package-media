// Run from package-media on macOS:
// swiftc -parse-as-library tool/test_apple_hdr_orientation.swift -o /tmp/opx-hdr-orientation
// /tmp/opx-hdr-orientation
// Render the shipping iOS Metal shader offscreen, using top-down RGBA rows
// matching both the GLES readback upload and shared IOSurface transport.
import Foundation
import Metal

@main
struct AppleHdrOrientationTest {
  static func main() throws {
    let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
      : "../package-media-kit-video/ios/Classes/plugin/AppleHdrOutput.swift"
    let source = try String(contentsOfFile: path, encoding: .utf8)
    let shader = source.components(separatedBy: "let shader = \"\"\"")[1]
      .components(separatedBy: "\"\"\"")[0]
    guard let device = MTLCreateSystemDefaultDevice(),
          let queue = device.makeCommandQueue() else {
      fatalError("Metal device unavailable")
    }
    let library = try device.makeLibrary(source: shader, options: nil)
    let pipelineDescriptor = MTLRenderPipelineDescriptor()
    pipelineDescriptor.vertexFunction = library.makeFunction(name: "hdr_vertex")
    pipelineDescriptor.fragmentFunction = library.makeFunction(name: "hdr_fragment")
    pipelineDescriptor.colorAttachments[0].pixelFormat = .rgba16Float
    let pipeline = try device.makeRenderPipelineState(descriptor: pipelineDescriptor)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .rgba16Float, width: 2, height: 2, mipmapped: false)
    descriptor.storageMode = .shared
    descriptor.usage = [.shaderRead, .renderTarget]
    guard let input = device.makeTexture(descriptor: descriptor),
          let output = device.makeTexture(descriptor: descriptor) else {
      fatalError("Failed to create Metal textures")
    }
    // Upper-left red, upper-right green, lower-left blue, lower-right yellow.
    let expected: [Float16] = [1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1, 1, 1, 0, 1]
    expected.withUnsafeBytes { bytes in
      guard let baseAddress = bytes.baseAddress else {
        fatalError("Empty input pixel buffer")
      }
      input.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0,
        withBytes: baseAddress, bytesPerRow: 16)
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = output
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    guard let command = queue.makeCommandBuffer(),
          let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
      fatalError("Failed to create Metal command encoder")
    }
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentTexture(input, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    if let error = command.error { throw error }
    var actual = [Float16](repeating: 0, count: 16)
    actual.withUnsafeMutableBytes { bytes in
      guard let baseAddress = bytes.baseAddress else {
        fatalError("Empty output pixel buffer")
      }
      output.getBytes(baseAddress, bytesPerRow: 16,
        from: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0)
    }
    let pixels = stride(from: 0, to: 16, by: 4).map { Array(actual[$0..<$0 + 3]) }
    guard zip(actual, expected).allSatisfy({ abs(Float($0) - Float($1)) < 0.01 }) else {
      print("FAIL: Metal display quadrants: \(pixels); expected red/green above blue/yellow")
      exit(1)
    }
    print("PASS: Metal display quadrants preserve top/bottom and left/right: \(pixels)")
  }
}
