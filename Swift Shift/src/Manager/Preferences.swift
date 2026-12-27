import Foundation

enum PreferenceKey: String {
    case focusOnApp = "focusOnApp"
    case showMenuBarIcon = "showMenuBarIcon"
    case useQuadrants = "useQuadrants"
    case snapToWindows = "snapToWindows"
    case requireMouseClick = "requireMouseClick"
    case moveWithBothMouseButtons = "moveWithBothMouseButtons"
    case fnShortcutWarningDismissed = "fnShortcutWarningDismissed"
    case ignoredApps = "ignoredApps"
    case ignoredProcesses = "ignoredProcesses"
    case didMigrateDefaultIgnoredApps = "didMigrateDefaultIgnoredApps"
    case didMigrateDefaultIgnoredProcesses = "didMigrateDefaultIgnoredProcesses"
    case swiftShiftEnabled = "swiftShiftEnabled"
    case outlinedMenuBarIcon = "outlinedMenuBarIcon"
}

class PreferencesManager {
    private static var cachedIgnoredApps: Set<String>?

    static var isSwiftShiftEnabled: Bool {
        loadBool(for: .swiftShiftEnabled, defaultValue: true)
    }

    static func loadBool(for key: PreferenceKey, defaultValue: Bool = false) -> Bool {
        return UserDefaults.standard.object(forKey: key.rawValue) as? Bool ?? defaultValue
    }
    
    static func invalidateIgnoredAppsCache() {
        cachedIgnoredApps = nil
    }
    
    static func getIgnoredApps() -> [String] {
        if let cached = cachedIgnoredApps {
            return Array(cached)
        }
        var apps = Set(SYSTEM_IGNORED_APP_BUNDLE_ID)
        apps.formUnion(getUserIgnoredApps())
        cachedIgnoredApps = apps
        return Array(apps)
    }
    
    static func getUserIgnoredApps() -> [String] {
        migrateDefaultIgnoredAppsIfNeeded()
        if let savedApps = UserDefaults.standard.array(forKey: PreferenceKey.ignoredApps.rawValue) as? [String] {
            return savedApps
        }
        return DEFAULT_IGNORED_APP_BUNDLE_ID
    }

    // MARK: - Ignored processes (bundle-less games, e.g. bare `java`)

    static func getIgnoredProcesses() -> [String] {
        migrateDefaultIgnoredProcessesIfNeeded()
        if let saved = UserDefaults.standard.array(forKey: PreferenceKey.ignoredProcesses.rawValue) as? [String] {
            return saved
        }
        return DEFAULT_IGNORED_PROCESS_NAMES
    }

    private static func migrateDefaultIgnoredProcessesIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: PreferenceKey.didMigrateDefaultIgnoredProcesses.rawValue) else { return }

        var saved = UserDefaults.standard.array(forKey: PreferenceKey.ignoredProcesses.rawValue) as? [String] ?? []
        var merged = Set(saved.map { $0.lowercased() })
        let originalCount = merged.count
        merged.formUnion(DEFAULT_IGNORED_PROCESS_NAMES.map { $0.lowercased() })

        if merged.count > originalCount {
            UserDefaults.standard.set(Array(merged), forKey: PreferenceKey.ignoredProcesses.rawValue)
        }

        UserDefaults.standard.set(true, forKey: PreferenceKey.didMigrateDefaultIgnoredProcesses.rawValue)
    }

    static func setIgnoredProcesses(_ names: [String]) {
        UserDefaults.standard.set(names.map { $0.lowercased() }, forKey: PreferenceKey.ignoredProcesses.rawValue)
        invalidateIgnoredAppsCache()
    }

    static func addIgnoredProcess(_ name: String) {
        let lowered = name.lowercased()
        guard !lowered.isEmpty else { return }
        var current = getIgnoredProcesses()
        if !current.map({ $0.lowercased() }).contains(lowered) {
            current.append(lowered)
            setIgnoredProcesses(current)
        }
    }

    static func isProcessIgnored(_ name: String?) -> Bool {
        guard let name = name?.lowercased(), !name.isEmpty else { return false }
        return getIgnoredProcesses().map { $0.lowercased() }.contains(name)
    }

    /// Unified check used for windows whose app may have no bundleIdentifier.
    /// Matches LockIME's `process:<executable>` idea: bundle first, then process name.
    static func isAppOrProcessIgnored(bundleId: String?, processName: String?) -> Bool {
        if let bundleId = bundleId, !bundleId.isEmpty, isAppIgnored(bundleId) {
            return true
        }
        return isProcessIgnored(processName)
    }
    
    private static func migrateDefaultIgnoredAppsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: PreferenceKey.didMigrateDefaultIgnoredApps.rawValue) else { return }
        
        var savedApps = UserDefaults.standard.array(forKey: PreferenceKey.ignoredApps.rawValue) as? [String] ?? []
        var merged = Set(savedApps)
        let originalCount = merged.count
        merged.formUnion(DEFAULT_IGNORED_APP_BUNDLE_ID)
        
        // Only save if we actually added new defaults
        if merged.count > originalCount {
            UserDefaults.standard.set(Array(merged), forKey: PreferenceKey.ignoredApps.rawValue)
        }
        
        UserDefaults.standard.set(true, forKey: PreferenceKey.didMigrateDefaultIgnoredApps.rawValue)
    }
    
    static func setUserIgnoredApps(_ apps: [String]) {
        UserDefaults.standard.set(apps, forKey: PreferenceKey.ignoredApps.rawValue)
        invalidateIgnoredAppsCache()
    }
    
    static func addIgnoredApp(_ bundleId: String) {
        guard !SYSTEM_IGNORED_APP_BUNDLE_ID.contains(bundleId) else { return }
        var currentList = getUserIgnoredApps()
        
        if !currentList.contains(bundleId) {
            currentList.append(bundleId)
            setUserIgnoredApps(currentList)
        }
    }
    
    static func removeIgnoredApp(_ bundleId: String) {
        guard !SYSTEM_IGNORED_APP_BUNDLE_ID.contains(bundleId) else { return }
        var currentList = getUserIgnoredApps()
        currentList.removeAll { $0 == bundleId }
        setUserIgnoredApps(currentList)
    }
    
    static func isAppIgnored(_ bundleId: String) -> Bool {
        return getIgnoredApps().contains(bundleId)
    }
}
