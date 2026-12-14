let SYSTEM_IGNORED_APP_BUNDLE_ID = [
  "com.apple.notificationcenterui"
]

let DEFAULT_IGNORED_APP_BUNDLE_ID = [
  "pl.maketheweb.cleanshotx",
  "pl.maketheweb.cleanshotx-setapp",
  "com.pointum.hazeover",
  "com.pointum.hazeover-setapp",
  // Games + launchers (issue #201: Minecraft moves while holding left click).
  // Launchers live in /Applications but the real game is often a child
  // process with a different bundle (or no bundle at all, e.g. bare `java`).
  // Ignoring the launcher bundle alone is not enough, see process fallback.
  "com.mojang.minecraftlauncher",
  "com.mojang.minecraft",
  "org.prismlauncher.PrismLauncher",
  "org.multimc.MultiMC5",
  "com.valvesoftware.steam",
  "com.epicgames.EpicGamesLauncher",
  "com.blizzard.battle.net",
  "net.battle.app",
  "com.gog.galaxy",
  "com.riotgames.riotclient",
  "com.riotgames.leagueoflegends",
  "com.ea.EAApp",
  "com.ubisoft.Uplay",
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
