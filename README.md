# Nudge

<p align="center">
  <img width="200" height="200" alt="Nudge icon" src="assets/icon.png" />
  <br/>
  <i>Move and resize windows on macOS with a modifier and a mouse drag</i>
</p>

## Features

* Move and resize the window under the pointer with a modifier + mouse button
* Native cursor feedback: open hand while ⌃⌘ is held over a window, closed hand while dragging, resize cursor while resizing
* Smart resizing with quadrants
* Focus on window
* Ignore custom apps
* Launch at login
* Hide menu bar icon

## Build and run

```bash
make run    # build the Debug app and open it
make test   # run the unit tests
```

Local Debug builds use a separate app identity (`Nudge Dev` / `app.nudge.Nudge.dev`), so they can coexist with a Release build without sharing the same Accessibility permission entry.

Builds are not signed (`CODE_SIGNING_ALLOWED=NO`), so macOS asks for Accessibility again after each rebuild. Reset the stale entry with:

```bash
tccutil reset Accessibility app.nudge.Nudge.dev
```

Nudge has no auto-updater.

## Icons

* App icon: `assets/AppIcon.icon` (Icon Composer). Its layers are generated from `assets/Nudge-Black-Sapphire.svg`:

  ```bash
  swift scripts/generate-app-icon.swift
  ```

* Menu bar icons: vector template PDFs generated from `assets/menubar/*.svg`:

  ```bash
  swift scripts/generate-menubar-icons.swift
  ```

## Credits

Nudge is based on an MIT-licensed window manager by Pablo Varela. See `LICENSE`.

## License

MIT License
