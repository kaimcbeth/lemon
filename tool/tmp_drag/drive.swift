import Cocoa
import Vision
// drive find <text>            -> "x y" on screen
// drive drag x y x y ... [esc] -> press at the first point, visit the rest, release (or Escape)
let a = Array(CommandLine.arguments.dropFirst())
func shot() -> CGImage {
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "/tmp/ocr.png"]
  try! p.run(); p.waitUntilExit()
  return NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: "/tmp/ocr.png")))!.cgImage!
}
if a[0] == "find" {
  let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false
  try! VNImageRequestHandler(cgImage: shot()).perform([r])
  let b = CGDisplayBounds(CGMainDisplayID())
  let all = (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
  for (s, box) in all where s.contains(a[1]) {
    print(Int(box.midX * b.width), Int((1 - box.midY) * b.height)); exit(0)
  }
  FileHandle.standardError.write("no \(a[1]) in \(all.map { $0.0 })\n".data(using: .utf8)!); exit(1)
}
let esc = a.last == "esc"
let n = a.dropFirst().compactMap(Double.init)
let pts = stride(from: 0, to: n.count - 1, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) }
func post(_ t: CGEventType, _ p: CGPoint) {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(12000)
}
post(.mouseMoved, pts[0]); usleep(300000); post(.leftMouseDown, pts[0]); usleep(200000)
var last = pts[0]
for (i, p) in pts.dropFirst().enumerated() {
  for s in 1...50 { let f = Double(s) / 50; post(.leftMouseDragged, CGPoint(x: last.x + (p.x - last.x) * f, y: last.y + (p.y - last.y) * f)) }
  last = p; usleep(700000)
  if i == 0, ProcessInfo.processInfo.environment["RAISE"] != nil {
    let o = Process(); o.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); o.arguments = ["-e", "tell application \"Finder\" to activate"]
    try! o.run(); o.waitUntilExit(); usleep(700000)
  }
  let c = Process(); c.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); c.arguments = ["-x", "-C", "/tmp/way\(i).png"]; try! c.run(); c.waitUntilExit()
}
if esc { for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: d)!.post(tap: .cghidEventTap); usleep(100000) }; usleep(500000) }
post(.leftMouseUp, last); usleep(1500000)
