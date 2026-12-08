import AVFoundation
import AVKit
import CoreImage
import Metal
import OpenGLES
import UIKit
@preconcurrency import Flutter

/// tvOS does not expose CAMetalLayer EDR. Deliver tagged 10-bit PQ sample
/// buffers to AVFoundation instead, including match-content display criteria.
@MainActor
final class AppleHdrView: UIView, FlutterPlatformView {
  override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
  let device: MTLDevice
  private let imageContext: CIContext
  private var pool: CVPixelBufferPool?
  private var size = CGSize.zero
  let targetTransfer = "pq"
  var transport = "float readback"
  var onResize: (() -> Void)?
  private(set) var framesPresented = 0
  private var format: CMVideoFormatDescription?
  private var matched = false
  private weak var displayWindow: UIWindow?
  private var previousCriteria: AVDisplayCriteria?
  var displayLayer: AVSampleBufferDisplayLayer? { layer as? AVSampleBufferDisplayLayer }

  init?(hdr: Bool) {
    guard let device = MTLCreateSystemDefaultDevice(),
          let workingColorSpace = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020) else { return nil }
    self.device = device
    imageContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false,
      .workingColorSpace: workingColorSpace])
    super.init(frame: .zero)
    guard let displayLayer = displayLayer else { return nil }
    isUserInteractionEnabled = false
    backgroundColor = .black
    displayLayer.videoGravity = .resizeAspect
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }
  func view() -> UIView { self }
  // This is a signal-domain ceiling, not a measurement of the TV. AVFoundation
  // performs the final display mapping; keep the entire PQ range available.
  var renderPixelSize: CGSize {
    guard let window = window else { return .zero }
    let screen = window.screen
    let pixels = screen.currentMode?.size ?? screen.nativeBounds.size
    let visible = convert(bounds, to: window).size
    return CGSize(width: visible.width * pixels.width / screen.bounds.width,
      height: visible.height * pixels.height / screen.bounds.height)
  }
  var headroom: Double { 10000 / 203.0 }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      displayLayer?.flushAndRemoveImage()
      displayWindow?.avDisplayManager.preferredDisplayCriteria = previousCriteria
      displayWindow = nil; matched = false
    }
  }

  func present(_ texture: MTLTexture, completion: @escaping @Sendable () -> Void = {}) {
    defer { completion() }
    guard window != nil, UIApplication.shared.applicationState == .active,
          let linear = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020),
          let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ),
          let image = CIImage(mtlTexture: texture, options: [.colorSpace: pq]) else { return }
    let dimensions = CGSize(width: texture.width, height: texture.height)
    if size != dimensions {
      size = dimensions
      let attrs: [String: Any] = [kCVPixelBufferWidthKey as String: texture.width,
        kCVPixelBufferHeightKey as String: texture.height,
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
      CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
      format = nil; matched = false
    }
    guard let pool = pool else { return }
    var pixelBuffer: CVPixelBuffer?
    let limits = [kCVPixelBufferPoolAllocationThresholdKey as String: 4] as CFDictionary
    guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, limits, &pixelBuffer) == kCVReturnSuccess,
          let pixelBuffer = pixelBuffer else { return }
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
    imageContext.render(image, to: pixelBuffer, bounds: CGRect(origin: .zero, size: dimensions), colorSpace: pq)
    if format == nil { CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format) }
    guard let format = format else { return }
    if !matched, #available(tvOS 17.0, *), let window = window {
      displayWindow = window
      previousCriteria = window.avDisplayManager.preferredDisplayCriteria
      window.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: 0, formatDescription: format)
      matched = true
    }
    var sample: CMSampleBuffer?
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid)
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer,
      formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
      let sample = sample else { return }
    if let array = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
      let entry = unsafeBitCast(CFArrayGetValueAtIndex(array, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(entry, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    if let displayLayer = displayLayer {
      if displayLayer.status == .failed { displayLayer.flush() }
      if displayLayer.isReadyForMoreMediaData {
        displayLayer.enqueue(sample); framesPresented += 1
      }
    }
  }

  func status() -> [String: Any] {
    ["transport": transport, "nativeSurface": true, "attachedToWindow": window != nil,
     "headroom": 1, "tenBit": true, "hdrSignalled": false,
     "pqFramesDelivered": framesPresented, "displayLayerStatus": displayLayer?.status.rawValue ?? -1, "displayMatchRequested": matched,
     "renderer": "mpv / AVFoundation 10-bit PQ",
     "fallbackReason": "PQ delivery active; HDMI HDR mode requires display verification"]
  }
}

/// An ES 3 half-float FBO retains values >1. Metal presents the resulting linear
/// light on an EDR layer. The bounded upload bridges the existing GLES mpv build
/// without requiring a second decoder or reopening SMB/network media.
final class AppleHdrTexture: NSObject, ResizableTextureProtocol, @unchecked Sendable {
  let nativeView: AppleHdrView
  private let handle: OpaquePointer
  private let context: EAGLContext
  private let device: MTLDevice
  private let contextLock = NSRecursiveLock()
  private var glCache: CVOpenGLESTextureCache?
  private var metalCache: CVMetalTextureCache?
  private var sharedPool: HdrSharedPool?
  private var renderContext: OpaquePointer?
  private var texture: GLuint = 0
  private var fbo: GLuint = 0
  private var size = CGSize.zero
  private var sourceSize = CGSize.zero
  private var bytes = Data()
  private let pendingFrames = DispatchSemaphore(value: 2)
  private var disposedFlag = false
  private var disposed: Bool {
    contextLock.lock(); defer { contextLock.unlock() }
    return disposedFlag
  }
  private var peak: Int = 0
  private let updateCallback: @Sendable () -> Void

  @MainActor
  init?(handle: Int64, nativeView: AppleHdrView? = nil, updateCallback: @escaping @Sendable () -> Void) {
    guard let pointer = OpaquePointer(bitPattern: Int(handle)),
          let view = nativeView ?? AppleHdrView(hdr: true), let context = EAGLContext(api: .openGLES3) else { return nil }
    self.handle = pointer
    self.context = context
    self.nativeView = view
    self.device = view.device
    self.updateCallback = updateCallback
    super.init()
    EAGLContext.setCurrent(context)
    defer { EAGLContext.setCurrent(nil) }
    CVOpenGLESTextureCacheCreate(kCFAllocatorDefault, nil, context, nil, &glCache)
    CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &metalCache)
    // Validate the actual render target, not only an extension string.
    guard allocate(CGSize(width: 2, height: 2)) else { return nil }
    if sharedPool == nil {
      glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
      bytes.withUnsafeMutableBytes {
        glReadPixels(0, 0, 2, 2, GLenum(GL_RGBA), GLenum(GL_FLOAT), $0.baseAddress)
      }
      let readable = glGetError() == GLenum(GL_NO_ERROR)
      glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
      guard readable else { return nil }
    }
    var initParams = mpv_opengl_init_params(get_proc_address: { _, name in
      guard let name = name else { return nil }
      let bundle = CFBundleGetBundleWithIdentifier("com.apple.opengles" as CFString)
      return CFBundleGetFunctionPointerForName(bundle, String(cString: name) as CFString)
    }, get_proc_address_ctx: nil)
    guard let api = strdup("opengl") else { return nil }
    defer { free(api) }
    guard let renderer = strdup("gpu") else { return nil }
    defer { free(renderer) }
    let result = withUnsafeMutablePointer(to: &initParams) { pointer -> Int32 in
      var params = [
        mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(api)),
        mpv_render_param(type: MPV_RENDER_PARAM_RENDERER, data: UnsafeMutableRawPointer(renderer)),
        mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: UnsafeMutableRawPointer(pointer)),
        mpv_render_param()]
      return mpv_render_context_create(&renderContext, self.handle, &params)
    }
    guard result >= 0 else { return nil }
    for (name, value) in [("target-prim", "bt.2020"), ("target-trc", view.targetTransfer),
                          ("target-peak", "203"), ("tone-mapping", "bt.2390"),
                          ("hdr-compute-peak", "no"), ("dither-depth", "no")] {
      guard mpv_set_property_string(self.handle, name, value) >= 0 else { return nil }
    }
    self.nativeView.onResize = { [weak self] in self?.updateCallback() }
    mpv_render_context_set_update_callback(renderContext, { pointer in
      guard let pointer = pointer else { return }
      Unmanaged<AppleHdrTexture>.fromOpaque(pointer).takeUnretainedValue().updateCallback()
    }, Unmanaged.passUnretained(self).toOpaque())
  }

  deinit { disposeRenderContext() }
  func disposeRenderContext() {
    contextLock.lock()
    defer { contextLock.unlock() }
    guard !disposedFlag else { return }
    disposedFlag = true
    EAGLContext.setCurrent(context)
    if let renderContext = renderContext {
      mpv_render_context_set_update_callback(renderContext, nil, nil)
      mpv_render_context_free(renderContext)
    }
    renderContext = nil
    sharedPool = nil
    glDeleteFramebuffers(1, &fbo)
    glDeleteTextures(1, &texture)
    EAGLContext.setCurrent(nil)
  }

  private func allocate(_ newSize: CGSize) -> Bool {
    glDeleteFramebuffers(1, &fbo); glDeleteTextures(1, &texture)
    glGenTextures(1, &texture); glBindTexture(GLenum(GL_TEXTURE_2D), texture)
    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
    glTexImage2D(GLenum(GL_TEXTURE_2D), 0, GL_RGBA16F, GLsizei(newSize.width), GLsizei(newSize.height),
                 0, GLenum(GL_RGBA), GLenum(GL_HALF_FLOAT), nil)
    glGenFramebuffers(1, &fbo); glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
    glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), texture, 0)
    let complete = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE)
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
    if complete {
      size = newSize
      sharedPool = nil
      if let glCache = glCache, let metalCache = metalCache {
        var frames: [HdrSharedFrame] = []
        for _ in 0..<3 {
          if let frame = HdrSharedFrame(size: size, context: context, lock: contextLock,
              glCache: glCache, metalCache: metalCache) { frames.append(frame) }
        }
        if frames.count == 3 { sharedPool = HdrSharedPool(frames) }
        while glGetError() != GLenum(GL_NO_ERROR) {}
        let transport = sharedPool == nil ? "float readback" : "IOSurface zero-copy"
        DispatchQueue.main.async { [weak self] in self?.nativeView.transport = transport }
      }
      if sharedPool == nil {
        bytes = Data(count: Int(size.width * size.height) * 16)
      } else {
        bytes = Data()
        glDeleteFramebuffers(1, &fbo); glDeleteTextures(1, &texture)
        fbo = 0; texture = 0
      }
    }
    return complete
  }

  func resize(_ size: CGSize) { sourceSize = size }

  func render(_ requestedSize: CGSize) {
    var displayPeak = 203
    var visible = false
    var pixelSize = CGSize.zero
    DispatchQueue.main.sync {
      visible = self.nativeView.window != nil && UIApplication.shared.applicationState == .active
      pixelSize = self.nativeView.renderPixelSize
      displayPeak = Int((203 * self.nativeView.headroom).rounded()).clamped(to: 203...10000)
    }
    guard visible else { return }
    contextLock.lock()
    defer { contextLock.unlock() }
    guard !disposedFlag, let renderContext = renderContext, requestedSize == sourceSize,
          sourceSize.width > 0, sourceSize.height > 0, pixelSize.width > 0, pixelSize.height > 0 else { return }
    EAGLContext.setCurrent(context)
    defer { EAGLContext.setCurrent(nil) }
    // Resolve at the visible display footprint, preserving source aspect ratio.
    // This also bounds allocations for 8K sources on a phone-sized surface.
    let scale = min(1, min(pixelSize.width / sourceSize.width, pixelSize.height / sourceSize.height))
    let targetSize = CGSize(width: max(2, floor(sourceSize.width * scale / 2) * 2), height: max(2, floor(sourceSize.height * scale / 2) * 2))
    if targetSize != size, !allocate(targetSize) { return }
    let pool = sharedPool
    let shared = pool?.take()
    if pool != nil && shared == nil { return }
    if shared == nil && pendingFrames.wait(timeout: .now()) != .success { return }
    if displayPeak != peak {
      mpv_set_property_string(handle, "target-peak", String(displayPeak))
      peak = displayPeak
    }
    var target = mpv_opengl_fbo(fbo: Int32(shared?.framebuffer ?? fbo), w: Int32(size.width), h: Int32(size.height), internal_format: Int32(GL_RGBA16F))
    withUnsafeMutablePointer(to: &target) { pointer in
      var params = [mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: UnsafeMutableRawPointer(pointer)), mpv_render_param()]
      mpv_render_context_render(renderContext, &params)
    }
    if let shared = shared, let pool = pool {
      // IOSurface is shared by GLES and Metal. Finish GLES writes before Metal
      // samples it, then recycle only after the Metal command completes.
      glFinish()
      DispatchQueue.main.async { [weak self] in
        guard let self = self, !self.disposed else { pool.put(shared); return }
        self.nativeView.present(shared.metalTexture) { pool.put(shared) }
      }
      return
    }
    while glGetError() != GLenum(GL_NO_ERROR) {}
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo)
    bytes.withUnsafeMutableBytes { buffer in
      glReadPixels(0, 0, GLsizei(size.width), GLsizei(size.height), GLenum(GL_RGBA), GLenum(GL_FLOAT), buffer.baseAddress)
    }
    let error = glGetError()
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
    guard error == GLenum(GL_NO_ERROR) else { pendingFrames.signal(); return }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float,
      width: Int(size.width), height: Int(size.height), mipmapped: false)
    descriptor.storageMode = .shared
    guard let frame = device.makeTexture(descriptor: descriptor) else { pendingFrames.signal(); return }
    bytes.withUnsafeBytes { buffer in
      guard let baseAddress = buffer.baseAddress else { return }
      frame.replace(region: MTLRegionMake2D(0, 0, Int(size.width), Int(size.height)), mipmapLevel: 0,
        withBytes: baseAddress, bytesPerRow: Int(size.width) * 16)
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if !self.disposed { self.nativeView.present(frame) }
      self.pendingFrames.signal()
    }
  }

  // A registered dummy id keeps the existing controller lifecycle intact.
  // HDR pixels are displayed exclusively by the native view.
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? { nil }
}


private final class HdrSharedPool: @unchecked Sendable {
  private let lock = NSLock()
  private var frames: [HdrSharedFrame]
  init(_ frames: [HdrSharedFrame]) { self.frames = frames }
  func take() -> HdrSharedFrame? {
    lock.lock(); defer { lock.unlock() }
    return frames.isEmpty ? nil : frames.removeLast()
  }
  func put(_ frame: HdrSharedFrame) { lock.lock(); frames.append(frame); lock.unlock() }
}

private final class HdrSharedFrame: @unchecked Sendable {
  let buffer: CVPixelBuffer
  let glTexture: CVOpenGLESTexture
  let cvMetalTexture: CVMetalTexture
  let metalTexture: MTLTexture
  var framebuffer: GLuint = 0
  private let context: EAGLContext
  private let lock: NSRecursiveLock

  init?(size: CGSize, context: EAGLContext, lock: NSRecursiveLock,
        glCache: CVOpenGLESTextureCache, metalCache: CVMetalTextureCache) {
    self.context = context; self.lock = lock
    let width = Int(size.width), height = Int(size.height)
    let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:],
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferOpenGLESCompatibilityKey as String: true]
    var pixelBuffer: CVPixelBuffer?
    guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_64RGBAHalf,
        attrs as CFDictionary, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer = pixelBuffer else { return nil }
    var gl: CVOpenGLESTexture?
    guard CVOpenGLESTextureCacheCreateTextureFromImage(kCFAllocatorDefault, glCache, pixelBuffer, nil,
      GLenum(GL_TEXTURE_2D), GL_RGBA16F, GLsizei(width), GLsizei(height), GLenum(GL_RGBA),
      GLenum(GL_HALF_FLOAT), 0, &gl) == kCVReturnSuccess, let gl = gl else { return nil }
    var metal: CVMetalTexture?
    guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, metalCache, pixelBuffer, nil,
      .rgba16Float, width, height, 0, &metal) == kCVReturnSuccess,
      let metal = metal, let texture = CVMetalTextureGetTexture(metal) else { return nil }
    buffer = pixelBuffer; glTexture = gl; cvMetalTexture = metal; metalTexture = texture
    glBindTexture(GLenum(GL_TEXTURE_2D), CVOpenGLESTextureGetName(gl))
    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
    glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
    glGenFramebuffers(1, &framebuffer)
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), framebuffer)
    glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), CVOpenGLESTextureGetName(gl), 0)
    let ready = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE)
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
    guard ready else { return nil }
  }
  deinit {
    lock.lock(); defer { lock.unlock() }
    let previous = EAGLContext.current()
    EAGLContext.setCurrent(context)
    glDeleteFramebuffers(1, &framebuffer)
    EAGLContext.setCurrent(previous)
  }
}

private extension Int {
  func clamped(to range: ClosedRange<Int>) -> Int { Swift.min(range.upperBound, Swift.max(range.lowerBound, self)) }
}

@MainActor
final class AppleHdrViewFactory: NSObject, @preconcurrency FlutterPlatformViewFactory {
  private let manager: VideoOutputManager
  init(manager: VideoOutputManager) { self.manager = manager }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    let raw = (args as? [String: Any])?["handle"] as? String ?? ""
    if let handle = Int64(raw), let view = manager.hdrView(for: handle) { return view }
    return EmptyHdrView()
  }
}

@MainActor
private final class EmptyHdrView: NSObject, @preconcurrency FlutterPlatformView {
  func view() -> UIView { UIView() }
}
