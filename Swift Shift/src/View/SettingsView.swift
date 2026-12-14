import SwiftUI
import ShortcutRecorder
import Sparkle

struct SectionHeader: View {
  let title: String
  let icon: String

  var body: some View {
    Label(title, systemImage: icon)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.secondary)
      .textCase(.uppercase)
  }
}

struct SettingsView: View {
  @State private var hasPermissions = false
  @State private var hasFunctionKeyShortcut = false
  @State private var hadFunctionKeyShortcut = false
  @AppStorage(PreferenceKey.fnShortcutWarningDismissed.rawValue) var fnShortcutWarningDismissed = false
  private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

  init(hasPermissions: Bool = false) {
    self._hasPermissions = State(initialValue: hasPermissions)

    let hasFnShortcut = ShortcutType.allCases.contains { type in
      guard let shortcut = ShortcutsManager.shared.load(for: type), shortcut.keyboardEnabled else { return false }
      return shortcut.keyboardShortcut?.usesFunctionModifier == true
    }
    self._hasFunctionKeyShortcut = State(initialValue: hasFnShortcut)
    self._hadFunctionKeyShortcut = State(initialValue: hasFnShortcut)
  }

  private func refreshPermissions() {
    hasPermissions = PermissionsManager.hasAccessibilityPermission()
  }

  private func refreshFunctionKeyWarning() {
    let hasFnShortcut = ShortcutType.allCases.contains { type in
      guard let shortcut = ShortcutsManager.shared.load(for: type), shortcut.keyboardEnabled else { return false }
      return shortcut.keyboardShortcut?.usesFunctionModifier == true
    }

    if !hasFnShortcut {
      fnShortcutWarningDismissed = false
    } else if !hadFunctionKeyShortcut {
      fnShortcutWarningDismissed = false
    }

    hasFunctionKeyShortcut = hasFnShortcut
    hadFunctionKeyShortcut = hasFnShortcut
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {

      // Preferences section
      VStack(alignment: .leading, spacing: 6) {
        SectionHeader(title: "Preferences", icon: "slider.horizontal.3")
        PreferencesView()
      }

      Divider().opacity(0.5)

      // Shortcuts section
      VStack(alignment: .leading, spacing: 6) {
        SectionHeader(title: "Shortcuts", icon: "keyboard")

        if hasPermissions {
          VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 12) {
              GlobalToggleView()

              ForEach(Array(ShortcutType.allCases), id: \.self) { type in
                ShortcutView(type: type, onShortcutChanged: refreshFunctionKeyWarning)
              }
            }

            if hasFunctionKeyShortcut && !fnShortcutWarningDismissed {
              ShortcutFnWarningView {
                fnShortcutWarningDismissed = true
              }
            }
          }
          .padding(.top, 8)
        } else {
          PermissionRequestView()
            .padding(.top, 8)
        }
      }

      Divider().opacity(0.5)

      // Quit
      HStack {
        Button {
          NSApplication.shared.terminate(0)
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "power")
            Text("Quit")
            Text("⌘Q")
              .font(.caption2)
              .foregroundStyle(.tertiary)
          }
          .font(.system(size: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .keyboardShortcut("Q", modifiers: .command)
      }
    }
    .padding(14)
    .onAppear {
      refreshPermissions()
      refreshFunctionKeyWarning()
    }
    .onReceive(timer) { _ in
      refreshPermissions()
      refreshFunctionKeyWarning()
    }
  }
}

#Preview {
  SettingsView(hasPermissions: true).frame(width: MAIN_WINDOW_WIDTH)
}
