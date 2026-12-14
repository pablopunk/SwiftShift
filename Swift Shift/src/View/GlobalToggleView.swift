import SwiftUI

struct GlobalToggleView: View {
  @AppStorage(PreferenceKey.swiftShiftEnabled.rawValue) private var isEnabled = true
  @State private var toggleShortcut = GlobalToggleManager.shared.toggleShortcut

  var body: some View {
    ShortcutCard(verticalPadding: 6) {
      HStack(spacing: 8) {
        Button(action: GlobalToggleManager.shared.toggle) {
          Image(systemName: isEnabled ? "power.circle.fill" : "power.circle")
            .font(.system(size: 15))
            .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Swift Shift")
        .accessibilityValue(isEnabled ? "On" : "Off")
        .help(isEnabled ? "Turn Swift Shift off" : "Turn Swift Shift on")

        Text("Global Toggle")
          .font(.system(size: 12, weight: .semibold))
          .accessibilityAddTraits(.isHeader)

        Spacer(minLength: 0)

        ShortcutRecorderView(shortcut: $toggleShortcut)
          .frame(width: 122)
          .help("Click to record. Press Delete while recording to clear.")
          .onChange(of: toggleShortcut, perform: saveToggleShortcut)
      }
    }
  }

  private func saveToggleShortcut(_ shortcut: KeyboardShortcut?) {
    if shortcut?.isModifierOnly == true {
      NSSound.beep()
      toggleShortcut = GlobalToggleManager.shared.toggleShortcut
      return
    }
    GlobalToggleManager.shared.saveToggleShortcut(shortcut)
  }
}

#Preview {
  GlobalToggleView().padding().frame(width: MAIN_WINDOW_WIDTH)
}
