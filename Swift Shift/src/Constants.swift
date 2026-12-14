let SYSTEM_IGNORED_APP_BUNDLE_ID = [
  "com.apple.notificationcenterui"
]

let DEFAULT_IGNORED_APP_BUNDLE_ID = [
  "pl.maketheweb.cleanshotx",
  "pl.maketheweb.cleanshotx-setapp",
  "com.pointum.hazeover",
  "com.pointum.hazeover-setapp",
  // Real games only (issue #201). Launchers/stores stay out by default:
  // they are normal windows, and users can add them via Add active app /
  // window under cursor.
  "com.mojang.minecraft",
  "com.riotgames.leagueoflegends",
]

/// Lowercased executable names matched when an app has no bundleIdentifier
/// (e.g. Minecraft Java Edition runs as bare `java` spawned by a launcher).
/// Compared case-insensitively against the executable name, see LockIME's
/// `process:<executable>` synthetic identity approach.
let DEFAULT_IGNORED_PROCESS_NAMES = [
  "java",
  "javaw",
]

let IGNORE_APP_BUNDLE_ID = SYSTEM_IGNORED_APP_BUNDLE_ID + DEFAULT_IGNORED_APP_BUNDLE_ID
let MAIN_WINDOW_WIDTH = 340.0
