import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct IgnoredAppsTabView: View {
  @State private var ignoredApps: [String] = []
  @State private var ignoredProcesses: [String] = []
  @State private var appNames: [String: String] = [:]
  @State private var notice: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // Header
      VStack(alignment: .leading, spacing: 4) {
        SectionHeader(title: "Ignored Apps", icon: "eye.slash")
        Text("These apps won't respond to Swift Shift shortcuts. Games are ignored by default.")
          .font(.system(size: 11))
          .foregroundStyle(.tertiary)
      }

      // Add buttons
      HStack(spacing: 12) {
        Button {
          selectApp()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "plus.circle.fill")
            Text("Add Application")
          }
          .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)

        Button {
          addActiveApp()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "app.badge.fill")
            Text("Add active app")
          }
          .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .help("Adds the frontmost app, even if it is not in /Applications (e.g. Minecraft game window)")

        Button {
          addWindowUnderCursor()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "cursorarrow.click.2")
            Text("Add window under cursor")
          }
          .font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .help("Picks whatever is currently under the mouse pointer")
      }

      if let notice = notice {
        Text(notice)
          .font(.system(size: 11))
          .foregroundStyle(.secondary)
      }

      // List
      if ignoredApps.isEmpty {
        HStack {
          Spacer()
          VStack(spacing: 6) {
            Image(systemName: "checkmark.circle")
              .font(.system(size: 20))
              .foregroundStyle(.tertiary)
            Text("No apps ignored")
              .font(.system(size: 12))
              .foregroundStyle(.tertiary)
          }
          Spacer()
        }
        .padding(.vertical, 20)
      } else {
        VStack(spacing: 2) {
          ForEach(ignoredApps, id: \.self) { bundleId in
            HStack {
              Text(appNames[bundleId] ?? bundleId)
                .font(.system(size: 12))
                .lineLimit(1)
              Spacer()
              Button {
                removeApp(bundleId)
              } label: {
                Image(systemName: "minus.circle.fill")
                  .font(.system(size: 13))
                  .foregroundStyle(.red.opacity(0.7))
              }
              .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.3))
            .clipShape(RoundedRectangle(cornerRadius: 6))
          }
        }
      }

      Text("System apps like Notification Center are always ignored. Fullscreen games are never moved.")
        .font(.system(size: 10))
        .foregroundStyle(.quaternary)

      if !ignoredProcesses.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Text("Ignored processes (no bundle, e.g. java)")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
          VStack(spacing: 2) {
            ForEach(ignoredProcesses, id: \.self) { proc in
              HStack {
                Text("process:\(proc)")
                  .font(.system(size: 12))
                  .lineLimit(1)
                Spacer()
                Button {
                  removeProcess(proc)
                } label: {
                  Image(systemName: "minus.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.red.opacity(0.7))
                }
                .buttonStyle(.plain)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .background(.quaternary.opacity(0.3))
              .clipShape(RoundedRectangle(cornerRadius: 6))
            }
          }
        }
      }
    }
    .padding(14)
    .onAppear { loadApps() }
  }

  private func loadApps() {
    ignoredApps = PreferencesManager.getUserIgnoredApps()
    ignoredProcesses = PreferencesManager.getIgnoredProcesses()
    notice = nil
    for bundleId in ignoredApps {
      if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
         let appBundle = Bundle(url: appURL),
         let appName = appBundle.object(forInfoDictionaryKey: "CFBundleName") as? String {
        appNames[bundleId] = appName
      }
    }
  }

  private func addActiveApp() {
    guard let front = NSWorkspace.shared.frontmostApplication else {
      notice = "No active app found."
      return
    }
    if let bid = front.bundleIdentifier {
      PreferencesManager.addIgnoredApp(bid)
      appNames[bid] = front.localizedName ?? bid
      ignoredApps = PreferencesManager.getUserIgnoredApps()
      notice = "Ignored \(front.localizedName ?? bid)."
    } else if let exe = front.executableURL?.deletingPathExtension().lastPathComponent.lowercased() {
      PreferencesManager.addIgnoredProcess(exe)
      ignoredProcesses = PreferencesManager.getIgnoredProcesses()
      notice = "Ignored process \(exe) (app has no bundle)."
    } else {
      notice = "Active app has no bundle or process name."
    }
  }

  private func addWindowUnderCursor() {
    let loc = NSEvent.mouseLocation
    guard let identity = WindowManager.appIdentityAtLocation(loc) else {
      notice = "No window found under cursor."
      return
    }
    if let bid = identity.bundleId {
      PreferencesManager.addIgnoredApp(bid)
      ignoredApps = PreferencesManager.getUserIgnoredApps()
      notice = "Ignored \(bid)."
    } else if let proc = identity.processName {
      PreferencesManager.addIgnoredProcess(proc)
      ignoredProcesses = PreferencesManager.getIgnoredProcesses()
      notice = "Ignored process \(proc) (no bundle)."
    } else {
      notice = "Window has no bundle or process name."
    }
  }

  private func selectApp() {
    let openPanel = NSOpenPanel()
    openPanel.canChooseFiles = true
    openPanel.canChooseDirectories = false
    openPanel.allowsMultipleSelection = false
    openPanel.allowedContentTypes = [UTType.application]
    openPanel.directoryURL = URL(fileURLWithPath: "/Applications")

    NSApp.activate(ignoringOtherApps: true)

    let response = openPanel.runModal()
    if response == .OK, let selectedURL = openPanel.url {
      if let bundle = Bundle(url: selectedURL),
         let bundleIdentifier = bundle.bundleIdentifier {
        let appName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? bundleIdentifier
        PreferencesManager.addIgnoredApp(bundleIdentifier)
        appNames[bundleIdentifier] = appName
        ignoredApps = PreferencesManager.getUserIgnoredApps()
      }
    }
  }

  private func removeApp(_ bundleId: String) {
    PreferencesManager.removeIgnoredApp(bundleId)
    ignoredApps = PreferencesManager.getUserIgnoredApps()
  }

  private func removeProcess(_ name: String) {
    var current = PreferencesManager.getIgnoredProcesses()
    current.removeAll { $0.lowercased() == name.lowercased() }
    PreferencesManager.setIgnoredProcesses(current)
    ignoredProcesses = PreferencesManager.getIgnoredProcesses()
  }
}

#Preview {
  IgnoredAppsTabView().frame(width: MAIN_WINDOW_WIDTH)
}
