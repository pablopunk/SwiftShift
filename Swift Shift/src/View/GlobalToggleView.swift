import SwiftUI

struct GlobalToggleView: View {
  @State private var isEnabled = GlobalToggleManager.shared.isEnabled
  @State private var toggleShortcut = GlobalToggleManager.shared.toggleShortcut

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      PreferenceToggle(
        isOn: Binding(get: { isEnabled }, set: GlobalToggleManager.shared.setEnabled),
        title: "Enable Swift Shift",
        subtitle: isEnabled ? "Move and resize shortcuts are active" : "All shortcuts are paused",
        icon: isEnabled ? "power.circle.fill" : "power.circle"
      )

      HStack(spacing: 8) {
        Image(systemName: "command")
          .font(.system(size: 13))
          .foregroundStyle(.tint)
          .frame(width: 18)
        Text("Toggle shortcut")
          .font(.system(size: 12, weight: .medium))
        Spacer()
        ShortcutRecorderView(shortcut: $toggleShortcut)
          .frame(width: 130)
          .onChange(of: toggleShortcut, perform: saveToggleShortcut)
        Button {
          toggleShortcut = nil
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 13))
            .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
      }
      .frame(minHeight: 28)
    }
    .onReceive(NotificationCenter.default.publisher(for: .swiftShiftEnabledDidChange)) { _ in
      isEnabled = GlobalToggleManager.shared.isEnabled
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
