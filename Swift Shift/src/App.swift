import SwiftUI
import AppKit
import Sparkle

@main
struct SwiftShiftApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
  @AppStorage("showMenuBarIcon") var showMenuBarIcon = true
  @AppStorage(PreferenceKey.swiftShiftEnabled.rawValue) var swiftShiftEnabled = true

  private static let menuBarIcon = NSImage(named: "MenuBarIcon") ?? NSImage()
  private static let dimmedMenuBarIcon: NSImage = {
    let source = menuBarIcon
    let image = NSImage(size: source.size, flipped: false) { rect in
      source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.35)
      return true
    }
    image.isTemplate = true
    return image
  }()

  var body: some Scene {
    MenuBarExtra(isInserted: $showMenuBarIcon) {
      AppView()
    } label: {
      Image(nsImage: swiftShiftEnabled ? Self.menuBarIcon : Self.dimmedMenuBarIcon)
        .renderingMode(.template)
    }
    .menuBarExtraStyle(.window)
    .windowResizability(.contentMinSize)
    .defaultSize(width: 400, height: 400)
    .commands {
      CommandGroup(after: .appInfo) {
        CheckUpdatesButton()
      }
    }
  }
}
