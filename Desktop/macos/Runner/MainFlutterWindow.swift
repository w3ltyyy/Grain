import Cocoa
import FlutterMacOS

/// The window of the development build on macOS: content runs under the
/// title bar, like Grain for Mac, so the showcase reaches the top edge.
class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 1400, height: 890))
    self.minSize = NSSize(width: 1000, height: 680)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    self.backgroundColor = .black
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
