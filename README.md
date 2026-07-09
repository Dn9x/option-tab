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

- Accessibility
- Input Monitoring

Open `dist/Option-tab.app` once, then grant the permissions in System Settings > Privacy & Security. Relaunch the app after granting permissions.

The menu bar item `⌥⇥` also includes shortcuts to open the Accessibility and Input Monitoring settings panes.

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
