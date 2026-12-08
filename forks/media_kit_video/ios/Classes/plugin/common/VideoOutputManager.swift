#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

public class VideoOutputManager: NSObject {
  private var hdrTextures = [Int64: AppleHdrTexture]()

  @MainActor
  func prepareHdr(handle: Int64) -> Bool {
    #if targetEnvironment(simulator)
    return false
    #else
    if hdrTextures[handle] != nil { return true }
    let texture = AppleHdrTexture(handle: handle, updateCallback: { [weak self] in
      DispatchQueue.main.async { self?.videoOutputs[handle]?.updateCallback() }
    })
    hdrTextures[handle] = texture
    if texture == nil, let pointer = OpaquePointer(bitPattern: Int(handle)) {
      for name in ["target-prim", "target-trc", "target-peak", "dither-depth"] {
        mpv_set_property_string(pointer, name, "auto")
      }
      mpv_set_property_string(pointer, "vid", "auto")
    }
    return texture != nil
    #endif
  }

  @MainActor
  func hdrView(for handle: Int64) -> AppleHdrView? { hdrTextures[handle]?.nativeView }

  private let registry: FlutterTextureRegistry
  private var videoOutputs = [Int64: VideoOutput]()

  init(registry: FlutterTextureRegistry) {
    self.registry = registry
  }

  public func output(for handle: Int64) -> VideoOutput? {
    videoOutputs[handle]
  }

  public func create(
    handle: Int64,
    configuration: VideoOutputConfiguration,
    textureUpdateCallback: @escaping VideoOutput.TextureUpdateCallback
  ) {
    guard let videoOutput = VideoOutput(
      handle: handle,
      configuration: configuration,
      registry: self.registry,
      hdrTexture: hdrTextures[handle],
      textureUpdateCallback: textureUpdateCallback
    ) else {
      NSLog("VideoOutputManager: invalid handle: \(handle)")
      return
    }

    self.videoOutputs[handle] = videoOutput
  }

  public func setSize(
    handle: Int64,
    width: Int64?,
    height: Int64?
  ) {
    guard let videoOutput = self.videoOutputs[handle] else {
      return
    }

    videoOutput.setSize(
      width: width,
      height: height
    )
  }

  public func destroy(
    handle: Int64
  ) {
    let videoOutput = self.videoOutputs[handle]
    if videoOutput == nil {
      return
    }

    self.videoOutputs[handle] = nil
    hdrTextures[handle] = nil
  }
}
