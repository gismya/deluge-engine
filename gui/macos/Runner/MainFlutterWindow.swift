import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = NSRect(x: self.frame.origin.x, y: self.frame.origin.y, width: 1280, height: 800)
    self.contentViewController = flutterViewController
    // The Flutter view's minimum (minSize would count the title bar, so the
    // view could shrink to about 640×532). test/small_window_test.dart lays
    // the screens out at this size.
    self.contentMinSize = NSSize(width: 640, height: 560)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
