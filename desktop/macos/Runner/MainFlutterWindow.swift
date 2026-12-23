import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    stayOnlyWhereInstalled()
    self.contentViewController = FlutterViewController()
    self.title = Self.name(CommandLine.arguments.dropFirst())
    // The list of consoles is a narrow window beside the editor.
    let narrow = CommandLine.arguments.contains("--devices")
    self.contentMinSize = narrow ? NSSize(width: 380, height: 420) : NSSize(width: 840, height: 560)
    let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
    self.setContentSize(
      NSSize(width: min(narrow ? 460 : 1280, screen.width), height: min(narrow ? 700 : 800, screen.height - 28)))
    self.center()
    // Every window is a process of its own and opens again from the manager.
    self.isRestorable = false

    RegisterGeneratedPlugins(registry: self.contentViewController as! FlutterViewController)

    super.awakeFromNib()
  }

  /// An editor is named after its project folder, the last plain argument.
  private static func name(_ arguments: ArraySlice<String>) -> String {
    var own = "Arclet Studio"
    if arguments.contains("--devices") { own = "Devices — Arclet Studio" }
    if arguments.contains("--settings") { own = "Settings — Arclet Studio" }
    guard let folder = arguments.last(where: { !$0.hasPrefix("-") }) else { return own }
    return "\((folder as NSString).lastPathComponent) — \(own)"
  }

  /// From the disk image, or from Downloads, macOS runs a read-only copy whose place changes
  /// each time: updates and the connection of an agent would be lost.
  private func stayOnlyWhereInstalled() {
    let bundle = Bundle.main.bundleURL
    guard bundle.path.contains("/AppTranslocation/") || bundle.path.hasPrefix("/Volumes/"),
      (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true,
      !CommandLine.arguments.contains(where: { $0.hasPrefix("--smoke") })
    else { return }
    let ukrainian = Locale.preferredLanguages.first?.hasPrefix("uk") == true
    let alert = NSAlert()
    alert.messageText =
      ukrainian
      ? "Перетягни Arclet Studio в «Програми»"
      : "Move Arclet Studio to Applications"
    alert.informativeText =
      ukrainian
      ? "Звідси Studio не може оновлюватись. Перетягни її у Finder до папки «Програми» і відкрий звідти."
      : "Studio cannot update itself from here. Drag it to the Applications folder in Finder and open it there."
    alert.addButton(withTitle: ukrainian ? "Відкрити «Програми»" : "Open Applications")
    alert.addButton(withTitle: ukrainian ? "Закрити" : "Quit")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn {
      NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
    }
    exit(0)
  }
}
