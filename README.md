# Option-tab

A small macOS-only window switcher for `Option + Tab`.

It shows only applications that currently have more than one usable window. Each `Tab` press advances the selected window while `Option` is held. Releasing `Option` focuses and raises the selected window.

## Build

```bash
scripts/build_app.sh
```

The app is created at:

```text
dist/Option-tab.app
```

The build script signs the app bundle with a local ad-hoc signature. Grant macOS permissions after building the final app you plan to run.

For a stable local install path:

```bash
scripts/install_app.sh
```

This installs:

```text
~/Applications/Option-tab.app
```

Grant macOS permissions to this installed app.

## Permissions

macOS requires privacy permissions for this app:

- Accessibility (required)
- Input Monitoring (required)
- Screen Recording (optional, enables cross-Space window discovery)

Open `dist/Option-tab.app` once, then grant the permissions in System Settings > Privacy & Security. Relaunch the app after granting permissions.

The menu bar item `⌥⇥` also includes shortcuts to open the Accessibility, Input Monitoring, and Screen Recording settings panes.

## Cross-Space window discovery

By default the app only sees windows on the current Space. To discover windows on other Spaces it uses Screen Recording permission to enumerate windows via Core Graphics, then tries to resolve an Accessibility element for each missing window.

To keep hotkey latency low, the cross-Space scan is limited to a whitelist of commonly multi-window applications (browsers, Finder, terminals). You can view and edit this list from the `Cross-Space Targets` submenu in the status-bar menu.

If Screen Recording is denied, the app falls back to showing windows on the current Space only.

## Diagnostics

After granting Accessibility permission:

```bash
~/Applications/Option-tab.app/Contents/MacOS/Option-tab --diagnose-windows
```

This prints the applications and windows that will appear in the switcher.

To verify the overlay UI without macOS permissions:

```bash
dist/Option-tab.app/Contents/MacOS/Option-tab --demo-overlay
```
