import AVKit
// @preconcurrency: Flutter's globals (FlutterMethodNotImplemented) predate
// Swift concurrency annotations.
@preconcurrency import Flutter
import UIKit

/// Feeds the existing decoder to AVKit; never reopens the media or creates
/// a second player. CPU rendering keeps frames available in the background.
/// Main-actor isolated: it drives UIKit/AVKit UI and is only used from the
/// platform thread. AVKit calls the delegates below on the main thread; their
/// protocols are not annotated, hence the @preconcurrency conformances.
@available(iOS 15.0, *)
@MainActor
final class PictureInPictureOutput: NSObject,
    @preconcurrency AVPictureInPictureControllerDelegate,
    @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
  private let channel: FlutterMethodChannel
  private let manager: VideoOutputManager
  private var controller: AVPictureInPictureController?
  private let layer = AVSampleBufferDisplayLayer()
  private weak var output: VideoOutput?
  private var handle: Int64?
  private var pending: FlutterResult?
  private var possible: NSKeyValueObservation?
  // nonisolated(unsafe) only so the nonisolated deinit can tear these down:
  // every other access is on the main actor, and once deinit runs no other
  // reference to the object exists.
  nonisolated(unsafe) private var timeout: DispatchWorkItem?
  nonisolated(unsafe) private var timer: Timer?
  nonisolated(unsafe) private var foreground: NSObjectProtocol?
  private var lastStart: CFTimeInterval = 0
  private var restoreRequested = false
  private var timebase: CMTimebase?
  private var pool: CVPixelBufferPool?
  private var poolSize = CGSize.zero
  private var lastFrame: CFTimeInterval = 0
  private var framesOut = 0
  private weak var host: UIView?

  /// While the system window plays, AVKit draws a "playing in picture in
  /// picture" placeholder in the source layer. The app may navigate away from
  /// the player then, so keep the layer out of sight and give it the full
  /// view back only as the target of a restore animation.
  private func setLayerVisible(_ visible: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.frame = visible ? (host?.bounds ?? .zero) : CGRect(x: 0, y: 0, width: 1, height: 1)
    CATransaction.commit()
  }

  init(messenger: FlutterBinaryMessenger, manager: VideoOutputManager) {
    self.manager = manager
    channel = FlutterMethodChannel(name: "openplayx/picture_in_picture", binaryMessenger: messenger)
    super.init()
    layer.videoGravity = .resizeAspect
    CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
      sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
    layer.controlTimebase = timebase
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(false); return }
      switch call.method {
      case "isSupported": result(AVPictureInPictureController.isPictureInPictureSupported())
      case "enter": self.enter(call.arguments, result: result)
      case "exit":
        self.cancelPending()
        if let controller = self.controller, controller.isPictureInPictureActive {
          controller.stopPictureInPicture()
        } else { self.cleanup() }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    foreground = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      // Delivered on the main queue (queue: .main).
      MainActor.assumeIsolated {
        guard let self = self, self.controller == nil else { return }
        self.output?.setPictureInPictureFrames(nil)
        self.output = nil
      }
    }
  }

  private var mpv: OpaquePointer? {
    guard output != nil, let handle = handle else { return nil }
    return OpaquePointer(bitPattern: Int(handle))
  }

  private func number(_ name: String) -> Double {
    guard let mpv = mpv else { return 0 }
    var value = 0.0
    mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value)
    return value
  }

  private var canSeek: Bool {
    guard let mpv = mpv else { return false }
    var seekable: Int32 = 0
    guard mpv_get_property(mpv, "seekable", MPV_FORMAT_FLAG, &seekable) >= 0 else {
      return false
    }
    return PictureInPictureSeek.isSupported(duration: number("duration"), seekable: seekable != 0)
  }

  private func enter(_ arguments: Any?, result: @escaping FlutterResult) {
    guard pending == nil, controller == nil else {
      result(FlutterError(code: "pip_busy", message: "Picture in picture is already active", details: nil)); return
    }
    guard AVPictureInPictureController.isPictureInPictureSupported(),
      let args = arguments as? [String: Any], let raw = args["handle"] as? String,
      let handle = Int64(raw), let output = manager.output(for: handle),
      let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
      let host = window.rootViewController?.view else {
      result(FlutterError(code: "pip_unavailable", message: "Video output is not ready", details: nil)); return
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .moviePlayback)
      try session.setActive(true)
    } catch {
      result(FlutterError(code: "pip_audio", message: "Unable to activate playback audio", details: nil)); return
    }
    self.handle = handle
    self.output = output
    pending = result
    self.host = host
    layer.frame = host.bounds
    host.layer.insertSublayer(layer, at: 0)
    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: layer, playbackDelegate: self)
    let controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
    controller.requiresLinearPlayback = !canSeek
    self.controller = controller
    framesOut = 0
    output.setPictureInPictureFrames { [weak self] buffer in self?.display(buffer) }
    possible = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) {
      [weak self] _, _ in
      // AVKit reports this on the main thread (the initial value is reported
      // synchronously from here); hop there should it ever not.
      let start: @MainActor @Sendable () -> Void = { [weak self] in self?.tryStart() }
      if Thread.isMainThread {
        MainActor.assumeIsolated(start)
      } else {
        DispatchQueue.main.async(execute: start)
      }
    }
    let timeout = DispatchWorkItem { [weak self] in
      guard let self = self, self.pending != nil else { return }
      let reply = self.pending; self.pending = nil
      self.cleanup()
      reply?(FlutterError(code: "pip_timeout", message: "Picture in picture did not become ready", details: nil))
    }
    self.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timeout)
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      // Scheduled on the main run loop.
      MainActor.assumeIsolated { self.syncTime(); self.tryStart() }
    }
  }

  /// isPictureInPicturePossible is already true while the layer is still
  /// empty, and AVKit silently ignores a start request made then (and never
  /// reports a failure). Start only once a frame is enqueued, and ask again
  /// if the transition has not begun a second later.
  private func tryStart() {
    guard let controller = controller, pending != nil, framesOut > 0,
          controller.isPictureInPicturePossible, !controller.isPictureInPictureActive
    else { return }
    let now = CACurrentMediaTime()
    guard now - lastStart >= 1 else { return }
    lastStart = now
    controller.startPictureInPicture()
  }

  private func syncTime() {
    guard let timebase = timebase, let controller = controller, mpv != nil else { return }
    CMTimebaseSetTime(timebase, time: CMTime(seconds: number("time-pos"), preferredTimescale: 600))
    CMTimebaseSetRate(timebase, rate: pictureInPictureControllerIsPlaybackPaused(controller)
      ? 0 : max(0.01, number("speed")))
    controller.requiresLinearPlayback = !canSeek
    controller.invalidatePlaybackState()
  }

  private func display(_ source: CVPixelBuffer) {
    let now = CACurrentMediaTime()
    guard controller != nil, now - lastFrame >= 1.0 / 30.0 else { return }
    lastFrame = now
    // AVKit must own its buffers: the renderer reuses its triple buffer.
    let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
    if pool == nil || poolSize != CGSize(width: width, height: height) {
      poolSize = CGSize(width: width, height: height)
      let attrs: [String: Any] = [
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
      CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
    }
    guard let pool = pool else { return }
    var target: CVPixelBuffer?
    let limits = [kCVPixelBufferPoolAllocationThresholdKey as String: 6] as CFDictionary
    guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, limits, &target) == kCVReturnSuccess,
          let target = target else { return }
    CVPixelBufferLockBaseAddress(source, .readOnly)
    CVPixelBufferLockBaseAddress(target, [])
    if let src = CVPixelBufferGetBaseAddress(source), let dst = CVPixelBufferGetBaseAddress(target) {
      for row in 0..<height {
        let destination = dst.advanced(by: row * CVPixelBufferGetBytesPerRow(target))
        memcpy(destination,
               src.advanced(by: row * CVPixelBufferGetBytesPerRow(source)), width * 4)
        // mpv's bgr0 output leaves the fourth byte unused; AVKit receives
        // BGRA, so supply opaque alpha rather than interpreting padding.
        for column in 0..<width {
          destination.storeBytes(of: UInt8.max, toByteOffset: column * 4 + 3, as: UInt8.self)
        }
      }
    }
    CVPixelBufferUnlockBaseAddress(target, [])
    CVPixelBufferUnlockBaseAddress(source, .readOnly)
    var format: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
      imageBuffer: target, formatDescriptionOut: &format) == noErr, let format = format else { return }
    var timing = CMSampleTimingInfo(duration: .invalid,
      presentationTimeStamp: CMTime(seconds: number("time-pos"), preferredTimescale: 600), decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
      imageBuffer: target, formatDescription: format, sampleTiming: &timing,
      sampleBufferOut: &sample) == noErr, let sample = sample else { return }
    if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
      let values = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(values, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                           Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
    if layer.status == .failed { layer.flush() }
    if layer.isReadyForMoreMediaData {
      layer.enqueue(sample)
      framesOut += 1
      if framesOut == 1 { DispatchQueue.main.async { [weak self] in self?.tryStart() } }
    }
  }

  private func cancelPending() {
    let reply = pending; pending = nil
    reply?(FlutterError(code: "pip_cancelled", message: "Picture in picture cancelled", details: nil))
  }

  private func cleanup() {
    timeout?.cancel(); timeout = nil
    possible = nil
    timer?.invalidate(); timer = nil
    controller?.delegate = nil
    controller?.stopPictureInPicture()
    controller = nil
    lastStart = 0
    output?.setPictureInPictureFrames(nil)
    if UIApplication.shared.applicationState == .active { output = nil }
    handle = nil
    layer.flushAndRemoveImage()
    layer.removeFromSuperlayer()
    pool = nil
    channel.invokeMethod(restoreRequested ? "restoring" : "closed", arguments: false)
    restoreRequested = false
  }

  func invalidate(handle: Int64) {
    guard self.handle == handle else { return }
    cancelPending()
    cleanup()
    output = nil
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    timeout?.cancel(); timeout = nil
    let reply = pending; pending = nil
    setLayerVisible(false)
    channel.invokeMethod("changed", arguments: true)
    reply?(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { cleanup() }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
      failedToStartPictureInPictureWithError error: Error) {
    let reply = pending; pending = nil
    cleanup()
    reply?(FlutterError(code: "pip_failed", message: error.localizedDescription, details: nil))
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
      restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
    restoreRequested = true
    setLayerVisible(true)
    // Let the app put the player back before the window animates into it.
    channel.invokeMethod("restoring", arguments: false)
    completion(true) // The same mounted PlayerPage remains the restore target.
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
    guard let mpv = mpv else { return }
    mpv_set_property_string(mpv, "pause", playing ? "no" : "yes")
    syncTime()
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
    let duration = number("duration")
    return CMTimeRange(start: .zero, duration: duration > 0
      ? CMTime(seconds: duration, preferredTimescale: 600) : .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
    guard let mpv = mpv else { return true }
    var paused: Int32 = 1
    mpv_get_property(mpv, "pause", MPV_FORMAT_FLAG, &paused)
    return paused != 0
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
      didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

  func pictureInPictureController(_ controller: AVPictureInPictureController,
      skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
    // Complete on every path, including teardown, live streams and errors.
    defer { completionHandler() }
    guard let mpv = mpv,
          let target = PictureInPictureSeek.target(
            position: number("time-pos"), duration: number("duration"),
            interval: skipInterval.seconds, seekable: canSeek) else { return }
    // Use the existing decoder and preserve its pause/play state. Exact seeks
    // avoid landing at an earlier keyframe for short backwards skips.
    guard mpv_command_string(mpv, "seek \(target) absolute+exact") >= 0 else { return }
    layer.flush()
    syncTime()
  }

  deinit {
    timer?.invalidate(); timeout?.cancel()
    if let foreground = foreground { NotificationCenter.default.removeObserver(foreground) }
  }
}
