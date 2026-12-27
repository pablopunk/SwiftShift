import SwiftUI
import AppKit
import Sparkle

@main
struct NudgeApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
  @AppStorage("showMenuBarIcon") var showMenuBarIcon = true
  @AppStorage(PreferenceKey.swiftShiftEnabled.rawValue) var swiftShiftEnabled = true

  @AppStorage(PreferenceKey.outlinedMenuBarIcon.rawValue) var outlinedMenuBarIcon = false

  // Vector template images (PDF): adapt to light/dark menu bars, crisp at any scale.
  private static let negativeIcon = templateIcon(named: "MenuBarIcon")
  private static let outlinedIcon = templateIcon(named: "MenuBarIconOutlined")
  private static let dimmedNegativeIcon = dimmed(negativeIcon)
  private static let dimmedOutlinedIcon = dimmed(outlinedIcon)

  private static func templateIcon(named name: String) -> NSImage {
    let image = NSImage(named: name) ?? NSImage()
    image.isTemplate = true
    return image
  }

  private static func dimmed(_ source: NSImage) -> NSImage {
    let image = NSImage(size: source.size, flipped: false) { rect in
      source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.35)
      return true
    }
    image.isTemplate = true
    return image
  }

  private var currentMenuBarIcon: NSImage {
    switch (outlinedMenuBarIcon, swiftShiftEnabled) {
    case (false, true): return Self.negativeIcon
    case (false, false): return Self.dimmedNegativeIcon
    case (true, true): return Self.outlinedIcon
    case (true, false): return Self.dimmedOutlinedIcon
    }
  }

  var body: some Scene {
    MenuBarExtra(isInserted: $showMenuBarIcon) {
      AppView()
    } label: {
      Image(nsImage: currentMenuBarIcon)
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
