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

The build script signs the app bundle. If you have an Apple Developer / Mac Developer / Developer ID certificate, the script will use it automatically; otherwise it falls back to a local self-signed certificate stored in `.build/option-tab-codesign.keychain`.

> **Important:** On macOS 14.6+ (especially Sequoia), Screen Recording permissions are tied to the app's code identity. A self-signed certificate has no Apple Team ID, so macOS falls back to binding the grant to the binary's CDHash. Every rebuild changes the CDHash, which means you may have to re-grant Screen Recording after each build. An Apple Developer / Developer ID certificate provides a stable Team ID and avoids this.

For a stable local install path:

```bash
scripts/install_app.sh
```

This installs:

```text
~/Applications/Option-tab.app
```

Grant macOS permissions to this installed app.

> **Distributing the app:** A local self-signed certificate is fine for personal development, but recipients will see Gatekeeper warnings and will have to re-grant Screen Recording (and possibly Accessibility). To distribute without these issues, sign with a real Apple Developer / Developer ID certificate.

## Permissions

macOS requires privacy permissions for this app:

- Accessibility (required)
- Screen Recording (optional, enables cross-Space window discovery)

Open `dist/Option-tab.app` once, then grant the permissions in System Settings > Privacy & Security. Relaunch the app after granting permissions.

Permissions are tied to the app's code identity. If you rebuild with ad-hoc signing (`codesign --sign -`) or a self-signed certificate with no Apple Team ID, macOS may treat each build as a different program and you will have to re-grant Screen Recording. Use an Apple Developer / Developer ID certificate, or be prepared to re-grant Screen Recording after each build.

The menu bar item `⌥⇥` also includes shortcuts to open the Accessibility and Screen Recording settings panes.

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
