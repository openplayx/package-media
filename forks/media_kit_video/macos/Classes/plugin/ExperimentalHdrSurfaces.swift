import AppKit
import FlutterMacOS
import QuartzCore

/// Hosts mpv's Cocoa display layer without passing it
/// through Flutter's 8-bit external texture interface.
@MainActor
final class ExperimentalHdrSurfaces {
  static let viewType = "com.openplayx/experimental-hdr-surface"
  private static weak var activeView: NSView?
  private var nextId: Int64 = 1
  private var views: [Int64: NSView] = [:]

  func handle(_ call: FlutterMethodCall, result: FlutterResult) -> Bool {
    guard call.method.hasPrefix("ExperimentalHdr.") else { return false }
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "ExperimentalHdr.Create":
      guard Self.activeView == nil else {
        result(FlutterError(code: "native_output_in_use", message: "A Cocoa playback surface is already active", details: nil))
        return true
      }
      let id = nextId
      nextId += 1
      let view = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
      view.wantsLayer = true
      view.layer?.backgroundColor = NSColor.black.cgColor
      views[id] = view
      Self.activeView = view
      let address = UInt(bitPattern: Unmanaged.passUnretained(view).toOpaque())
      result(["id": id, "wid": String(address)])
    case "ExperimentalHdr.Status":
      guard let id = args["id"] as? Int64, let view = views[id] else {
        result(FlutterError(code: "unknown_surface", message: "HDR surface is disposed", details: nil))
        return true
      }
      var layers: [[String: Any]] = []
      func visit(_ layer: CALayer) {
        var entry: [String: Any] = [
          "class": NSStringFromClass(type(of: layer)),
          "contentsFormat": layer.contentsFormat.rawValue,
          "halfFloat": layer.contentsFormat == .RGBA16Float,
        ]
        if layer.responds(to: NSSelectorFromString("wantsExtendedDynamicRangeContent")) {
          entry["wantsEDR"] = layer.value(forKey: "wantsExtendedDynamicRangeContent")
        }
        layers.append(entry)
        layer.sublayers?.forEach(visit)
      }
      if let layer = view.layer { visit(layer) }
      let screen = view.window?.screen ?? NSScreen.main
      result([
        "id": id, "attachedToWindow": view.window != nil,
        "nativeSubviews": view.subviews.count,
        "screen": screen?.localizedName ?? "unknown",
        "headroom": screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1,
        "potentialHeadroom": screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1,
        "layers": layers,
      ])
    case "ExperimentalHdr.Dispose":
      if let id = args["id"] as? Int64, let view = views.removeValue(forKey: id) {
        view.removeFromSuperview()
        if Self.activeView === view { Self.activeView = nil }
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
    return true
  }

  func view(id: Int64) -> NSView? { views[id] }
}

@MainActor
final class ExperimentalHdrViewFactory: NSObject, @preconcurrency FlutterPlatformViewFactory {
  private let manager: ExperimentalHdrSurfaces
  init(manager: ExperimentalHdrSurfaces) { self.manager = manager }
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    guard let id = (args as? [String: Any])?["id"] as? Int64,
          let view = manager.view(id: id) else { return NSView() }
    return view
  }
  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }
}
