
// Added by tool/patch_platforms.sh (from tool/macos/FileDrag.swift).
// Songs dragged out of Lemon's window become a real Mac file drag, so Finder
// (or any app that takes files) gets copies of them. lib/file_drag.dart says
// when a drag starts and which files it carries, over the lemon/file_drag channel.
class LemonFileDrag: NSObject, NSDraggingSource {
  private static var shared: LemonFileDrag?

  static func register(with controller: FlutterViewController) {
    shared = LemonFileDrag(controller)
    dragFromBackground(controller.view)
  }

  /// Lets songs be dragged while another app (usually Finder) is in front. desktop_drop
  /// covers the window with a view that has the Mac's defaults: the first press only
  /// brings the window forward, over the Finder window the songs are meant for. With
  /// these two, the press counts and the window comes forward when the button is let go,
  /// unless it was a file drag.
  private static func dragFromBackground(_ view: NSView) {
    let yes: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
    for cover in view.subviews where String(describing: type(of: cover)) == "DropTarget" {
      for name in [#selector(NSView.acceptsFirstMouse(for:)), #selector(NSView.shouldDelayWindowOrdering(for:))] {
        guard let method = class_getInstanceMethod(NSView.self, name) else { continue }
        class_replaceMethod(type(of: cover), name, imp_implementationWithBlock(yes), method_getTypeEncoding(method))
      }
    }
  }

  private let controller: FlutterViewController
  private let channel: FlutterMethodChannel
  private var monitor: Any?

  private init(_ controller: FlutterViewController) {
    self.controller = controller
    channel = FlutterMethodChannel(name: "lemon/file_drag", binaryMessenger: controller.engine.binaryMessenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "watch": result(self?.watch() ?? false)
      case "start": result(self?.start(call.arguments as? [String] ?? []) ?? false)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Follows a drag inside Lemon until the button comes up, and says once when
  /// it goes off the window or over another window in front of it.
  private func watch() -> Bool {
    unwatch()
    guard NSEvent.pressedMouseButtons & 1 != 0 else { return false }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
      guard let self = self else { return event }
      if event.type == .leftMouseUp {
        self.unwatch()
      } else if !self.isOverWindow(NSEvent.mouseLocation) {
        self.unwatch()
        self.channel.invokeMethod("left", arguments: nil)
      }
      return event
    }
    return true
  }

  private func unwatch() {
    if let m = monitor { NSEvent.removeMonitor(m) }
    monitor = nil
  }

  private func isOverWindow(_ screenPoint: NSPoint) -> Bool {
    guard let window = controller.view.window else { return false }
    return NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0) == window.windowNumber
  }

  private func start(_ paths: [String]) -> Bool {
    let view = controller.view
    // The button may have come up while the request was on its way.
    guard !paths.isEmpty, NSEvent.pressedMouseButtons & 1 != 0, let window = view.window,
      let event = mouse(.leftMouseDragged, at: window.mouseLocationOutsideOfEventStream)
    else { return false }
    let at = view.convert(event.locationInWindow, from: nil)
    let frame = NSRect(x: at.x - 16, y: at.y - 16, width: 32, height: 32)
    let items = paths.enumerated().map { i, path -> NSDraggingItem in
      let item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path))
      // A few icons are enough to look like a pile; the Mac adds the count.
      item.setDraggingFrame(frame, contents: i < 3 ? NSWorkspace.shared.icon(forFile: path) : nil)
      return item
    }
    let session = view.beginDraggingSession(with: items, event: event, source: self)
    session.draggingFormation = .pile
    return true
  }

  // Only ever a copy: on the same disk Finder would otherwise move the songs
  // out of the music folder.
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
    -> NSDragOperation
  {
    return .copy
  }

  func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { return true }

  // The Mac keeps the mouse to itself during a file drag. Passing it on lets the
  // drag inside Lemon carry on, so coming back to drop on a playlist still works.
  func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
    if let e = mouse(.leftMouseDragged, at: inWindow(screenPoint)) { controller.mouseDragged(with: e) }
  }

  func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
    // No operation: Escape, or nothing took the files. Let go outside the window, where nothing takes the songs.
    let at = operation.isEmpty ? Self.outside : inWindow(screenPoint)
    if let e = mouse(.leftMouseDragged, at: at) { controller.mouseDragged(with: e) }
    if let e = mouse(.leftMouseUp, at: at) { controller.mouseUp(with: e) }
    channel.invokeMethod("ended", arguments: nil)
  }

  private static let outside = NSPoint(x: -1000, y: -1000)

  /// [screenPoint] in the window, or a point outside it when another window is in front there.
  private func inWindow(_ screenPoint: NSPoint) -> NSPoint {
    guard let window = controller.view.window, isOverWindow(screenPoint) else { return Self.outside }
    return window.convertPoint(fromScreen: screenPoint)
  }

  private func mouse(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
    return NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: controller.view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
      pressure: type == .leftMouseUp ? 0 : 1)
  }
}
