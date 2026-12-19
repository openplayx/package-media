// @preconcurrency: Flutter's globals (FlutterMethodNotImplemented) and
// protocols (FlutterTextureRegistry) predate Swift concurrency annotations.
#if canImport(Flutter)
  @preconcurrency import Flutter
#elseif canImport(FlutterMacOS)
  @preconcurrency import FlutterMacOS
#endif

// This class creates and manipulates the different types of FlutterTexture,
// handles resizing, rendering calls, and notify Flutter when a new frame is
// available to render.
//
// To improve the user experience, a worker is used to execute heavy tasks on a
// dedicated thread.
//
// @unchecked Sendable: the instance is shared between the worker thread and
// the main thread by design. Its mutable state is confined to the worker's
// serial thread (`Worker` is lock-protected); the texture is wrapped in the
// lock-protected `SafeResizableTexture`; the main-thread blocks only touch the
// texture registry (main-thread-only, per Flutter) and `textureId`, which is
// assigned on the main thread.
public class VideoOutput: NSObject, @unchecked Sendable {
  // Will be called on the main thread
  public typealias TextureUpdateCallback = (Int64, CGSize) -> Void

  private static let isSimulator: Bool = {
    let isSim: Bool
    #if targetEnvironment(simulator)
      isSim = true
    #else
      isSim = false
    #endif
    return isSim
  }()

  private let handle: OpaquePointer
  private let enableHardwareAcceleration: Bool
  private var hdrTexture: AppleHdrTexture?
  private let registry: FlutterTextureRegistry
  private let textureUpdateCallback: TextureUpdateCallback
  private let worker: Worker = .init()
  private var width: Int64?
  private var height: Int64?
  private var texture: ResizableTextureProtocol?
  private var textureId: Int64 = -1
  private var currentSize: CGSize = CGSize.zero
  private var disposed: Bool = false
  // Invoked on the main thread (see `_updateCallback`).
  public typealias PictureInPictureFrames = @MainActor (CVPixelBuffer) -> Void
  // Only accessed on the render worker. PiP uses CPU rendering because iOS
  // forbids OpenGL ES work after the application enters the background.
  private var pipFrames: PictureInPictureFrames?
  private var pipSoftware = false

  /// Must be called on the main thread (PictureInPictureOutput is @MainActor).
  public func setPictureInPictureFrames(_ callback: PictureInPictureFrames?) {
    let foreground = MainActor.assumeIsolated {
      UIApplication.shared.applicationState == .active
    }
    worker.enqueue { [weak self] in
      guard let self = self, !self.disposed else { return }
      self.pipFrames = callback
      let software = callback != nil || (!foreground && self.pipSoftware)
      if self.pipSoftware != software, let safe = self.texture as? SafeResizableTexture {
        self.pipSoftware = software
        // Freeing the old render context makes mpv's core tear the VO down
        // and deselect the video track (client.c do_kill -> error_on_track),
        // leaving audio playing over a black picture. Remember the track and
        // select it again once the replacement context exists.
        var vid: Int64 = 0
        let hadVideo = mpv_get_property(self.handle, "vid", MPV_FORMAT_INT64, &vid) >= 0
        safe.replace {
          let update: @Sendable () -> Void = { [weak self] in self?.updateCallback() }
          if software || VideoOutput.isSimulator || !self.enableHardwareAcceleration {
            // Background PiP retains the existing safe CPU renderer. Its
            // buffers are SDR; never label them as HDR or retain a PQ target.
            for name in ["target-prim", "target-trc", "target-peak", "dither-depth"] {
              mpv_set_property_string(self.handle, name, "auto")
            }
            return TextureSW(handle: self.handle, updateCallback: update)
          }
          if let previous = self.hdrTexture {
            var replacement: AppleHdrTexture?
            DispatchQueue.main.sync {
              replacement = MainActor.assumeIsolated {
                AppleHdrTexture(handle: Int64(Int(bitPattern: self.handle)),
                  nativeView: previous.nativeView, updateCallback: update)
              }
            }
            self.hdrTexture = replacement
            if let replacement = replacement { return replacement }
          }
          return TextureHW(handle: self.handle, updateCallback: update)
            ?? TextureSW(handle: self.handle, updateCallback: update)
        }
        // Runs on mpv's dispatch queue after do_kill, so the deselection has
        // already happened; re-selecting reinitialises the VO on the new context.
        if hadVideo {
          mpv_set_property(self.handle, "vid", MPV_FORMAT_INT64, &vid)
        }
        self.currentSize = .zero
      }
      if let hdr = self.hdrTexture {
        DispatchQueue.main.sync { hdr.nativeView.activeHdr = !software }
      }
      self._updateCallback()
    }
  }

  /// Fails when `handle` is not a valid mpv handle (zero).
  init?(
    handle: Int64,
    configuration: VideoOutputConfiguration,
    registry: FlutterTextureRegistry,
    hdrTexture: AppleHdrTexture? = nil,
    textureUpdateCallback: @escaping TextureUpdateCallback
  ) {
    guard let handle = OpaquePointer(bitPattern: Int(handle)) else {
      assertionFailure("handle casting")
      return nil
    }

    self.hdrTexture = hdrTexture
    self.handle = handle
    width = configuration.width
    height = configuration.height
    enableHardwareAcceleration = configuration.enableHardwareAcceleration
    self.registry = registry
    self.textureUpdateCallback = textureUpdateCallback

    super.init()

    worker.enqueue {
      self._init()
    }
  }

  deinit {
    worker.cancel()

    disposed = true
    disposeTextureId()
  }

  public func setSize(width: Int64?, height: Int64?) {
    worker.enqueue {
      self.width = width
      self.height = height
      if width == 0 || height == 0 {
        self.clearFrame()
        return
      }
      self._updateCallback()
    }
  }

  private func clearFrame() {
    guard currentSize != .zero else { return }
    currentSize = .zero
    DispatchQueue.main.sync {
      if let hdr = self.hdrTexture {
        hdr.nativeView.clearFrame()
      } else {
        // Flutter can cache the last pixel buffer for a texture ID. Publish
        // a fresh ID and force the next video to allocate new buffers.
        let previousId = self.textureId
        self.registerTextureId()
        self.registry.unregisterTexture(previousId)
      }
    }
  }

  private func _init() {
    let enableHardwareAcceleration =
      VideoOutput.isSimulator ? false : enableHardwareAcceleration

    NSLog(
      "VideoOutput: enableHardwareAcceleration: \(enableHardwareAcceleration)"
    )

    if VideoOutput.isSimulator {
      NSLog(
        "VideoOutput: warning: hardware rendering is disabled in the iOS simulator, due to an incompatibility with OpenGL ES"
      )
    }

    let textureHW: TextureHW? =
      enableHardwareAcceleration && hdrTexture == nil
      ? TextureHW(
        handle: handle,
        // Use `weak self` to prevent memory leaks
        updateCallback: { [weak self]() in
          guard let that = self else {
            return
          }
          that.updateCallback()
        }
      )
      : nil

    if let hdr = hdrTexture {
      texture = SafeResizableTexture(hdr)
    } else if let textureHW = textureHW {
      texture = SafeResizableTexture(textureHW)
    } else {
      if enableHardwareAcceleration {
        NSLog("VideoOutput: hardware rendering unavailable, using software")
      }
      texture = SafeResizableTexture(
        TextureSW(
          handle: handle,
          // Use `weak self` to prevent memory leaks
          updateCallback: { [weak self]() in
            guard let that = self else {
              return
            }
            that.updateCallback()
          }
        )
      )
    }

    DispatchQueue.main.sync { [weak self]() in
      guard let that = self else {
        return
      }
      that.registerTextureId()
    }
  }

  // Must be run on the main thread
  private func registerTextureId() {
    guard let texture = texture else {
      return
    }
    // Textures must be registered on the platform thread.
    textureId = registry.register(texture)
    // textureUpdateCallback must run on the main thread
    textureUpdateCallback(textureId, CGSize(width: 0, height: 0))
  }

  private func disposeTextureId() {
    let registry_ = self.registry
    let textureId_ = self.textureId
    textureId = -1
    DispatchQueue.main.async {
      // Textures must be unregistered on the platform thread
      registry_.unregisterTexture(textureId_)
    }
  }

  public func updateCallback() {
    worker.enqueue {
      self._updateCallback()
    }
  }

  private func _updateCallback() {
    var size = videoSize
    if pipSoftware, size.width > 0, size.height > 0 {
      let scale = min(1.0, min(960.0 / size.width, 540.0 / size.height))
      size = CGSize(width: max(2, floor(size.width * scale)),
                    height: max(2, floor(size.height * scale)))
    }

    if size.width == 0 || size.height == 0 {
      return
    }

    if currentSize != size {
      currentSize = size

      texture?.resize(size)
      DispatchQueue.main.sync { [weak self] in
        guard let that = self else { return }
        // textureUpdateCallback must run on the main thread
        that.textureUpdateCallback(that.textureId, size)
      }
    }

    if disposed {
      return
    }

    texture?.render(size)
    DispatchQueue.main.sync { [weak self] in
      guard let that = self else { return }
      // Textures must be marked as available from the main thread
      that.registry.textureFrameAvailable(that.textureId)
      if let callback = that.pipFrames,
         let buffer = that.texture?.copyPixelBuffer()?.takeRetainedValue() {
        // DispatchQueue.main.sync runs this block on the main thread.
        MainActor.assumeIsolated { callback(buffer) }
      }
    }
  }

  private var videoSize: CGSize {
    // The controller pushes display dimensions from mpv's video-params
    // event. The render worker must not query the mpv core synchronously.
    guard let width = width, let height = height else { return .zero }
    return CGSize(width: Double(width), height: Double(height))
  }
}
