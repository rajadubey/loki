# Loki for macOS

A menu bar app for switching your local ports between remote machines. It doesn't need the CLI: the Swift engine in `LokiCore` reads and writes the same `~/.loki/` files, so the two stay interchangeable.

## Using it

The menu bar shows the connected machine and how many of its services are up: green when all are up, orange when some are slow or down, red when all are down or Setup needs attention. Click it, or press **⌥⌘L** anywhere:

- **Services:** health ring and one row per service with latency and HTTP status, problems first. Click a row to open `http://localhost:<port>`; right-click to copy it. A local port another program listens on (say a dev server you left running) shows *Port taken by node (pid …)*.
- **Map:** this Mac on the left, the machine on the right, a curve per service through its name. Dots travel along the curves that are up, faster when latency is lower; slow curves are thick and orange, down ones red and dashed. Click a service to open it. With Reduce motion on, the dots stay still.
- **Machines:** the connected machine as a card (services up, Reconnect, Disconnect), then the others grouped into Online, Offline and Not checked yet, with address, service count and latency. Hover a machine and click to connect; right-click to copy its IP or edit it in Settings.
- **Log:** the latest lines of `~/.loki/loki.log`.
- **Options:** check now, sync, reload, disconnect, Settings (⌘,), Setup, quit.

Every minute (or every 15 seconds to 10 minutes, as set in Settings → General) it opens a TCP connection to each of the connected machine's services at `ip:remote` (so non-HTTP services work too) and notifies you when one is still down a minute after it first failed (at intervals of a minute or more, that means two failed checks in a row), and again when it's back up. Notifications can be turned off in Settings → General.

The menu bar dot eases to its new colour and pulses while Loki connects, syncs or reloads; a Force Touch trackpad gives a small tap when a connect succeeds. Before connecting, Loki checks with `lsof` that no other program listens on the machine's local ports: nginx would report success but leave that port with the other program, so the connect stops and names it instead. That is all it does in the background. What only the panel shows (the other machines' reachability, each service's HTTP status and whether nginx runs) is checked when you open the panel and at each check while it stays open; the HTTP check stops as soon as the response arrives instead of downloading the page. A closed panel or Settings window keeps no views in memory.

At launch and then once a day (hourly while GitHub can't be reached) it asks GitHub for the latest release. When there's a newer one, the panel shows **Loki X.Y.Z is available** and General shows an **Update** button; both open the release page to download the DMG. Nothing installs by itself.

**Settings** has four tabs:

- **Machines:** add, edit and delete machines and services, with validation (names nginx accepts, ports 1–65535, no duplicate local ports). Import and export `machine.json`. Saving keeps `machine.json.bak` and reloads nginx when the connected machine changed. **Use shared services** makes a machine one of `machine.json`'s containers: it gets the shared services, and editing them on any such machine changes them for all of them. The first machine to turn it on shares its own services; one turning it off keeps a copy of the shared ones to edit.
- **Sync:** where `machine.json` comes from. **From a URL:** an `https://` address, such as a gist's Raw link without the commit id (`…/raw/machine.json`) so you always get the latest; *Test download* fetches and checks it without saving. **Over SSH:** host, user, port and remote path, with *Test connection* and *Import from shell profile* (reads `LOKI_SSH_*` exports from `~/.zshrc` and friends). SSH runs without prompts, so the host needs key login and must be in `~/.ssh/known_hosts`. A download replaces your machines only if it passes the same checks as the Machines tab.
- **Setup:** checks nginx is installed, running as you, has a writable config folder and includes `remote.conf` in a `stream` block, plus machines and sync. Each problem has a fix button; the ones needing root (a stale root-owned pid file, a root nginx, folder ownership) use the standard macOS password prompt. Switching a root nginx to you also deletes its `/Library/LaunchDaemons` job, which would otherwise start it as root again at every boot. Setup opens by itself on first launch when something's missing.
- **General:** open at login, shortcut, health check interval, notifications, uptime trend in the menu bar (a small line of the last 20 checks), data folder, version.

The app never runs `sudo`: nginx has to run as you, which is what `brew services start nginx` does, and local ports above 1024 don't need root.

Shared data stays in `~/.loki/` so the CLI can use it; the app makes that folder owner-only (0700) at launch and writes its files owner-only (0600). The app's own preferences (health check interval, notifications, menu bar trend, recent machines) are in its macOS defaults (`defaults read local.loki.bar`).

## Layout

```
Package.swift
Sources/LokiCore/      engine, no UI: Machines, Store, Nginx, Sync, Health, Engine, Setup, Commands, Update
Sources/LokiApp/       menu bar app: App, AppModel, Components, Panel/, Settings/
Tests/LokiCoreTests/   Swift Testing: unit, security, CLI parity and integration tests
Resources/Info.plist
Resources/AppIcon.icns app icon (see Building)
scripts/build.sh       compiles with swiftc and assembles Loki.app (--install, --dmg)
scripts/test.sh        runs the tests (swift test, or swiftc when SwiftPM isn't usable)
```

## Building

The Xcode Command Line Tools are enough:

```bash
scripts/test.sh                # all tests; scripts/test.sh --filter Sync for some
scripts/build.sh               # .build/app/Loki.app for this Mac
scripts/build.sh --install     # and copy it to /Applications
scripts/build.sh --dmg         # universal build -> .build/app/Loki-<version>.dmg
```

Two toolchain notes:

- `build.sh` uses `swiftc` directly rather than `swift build`, so it also works where SwiftPM is broken, and `test.sh` falls back the same way. `Package.swift` describes the same targets for Xcode and `swift test`.
- On the macOS 27 SDK, SwiftUI's `@State` and `@Bindable` are macros that only Xcode ships. The app keeps view state in `@Observable` classes and builds bindings with `Binding(object, \.keyPath)` (see `Components.swift`), so it builds with or without Xcode.

To change the app icon, start from a 1024×1024 PNG with the rounded tile on a transparent background (Apple's macOS template leaves about 100px around it), then convert it with tools that ship with macOS:

```bash
mkdir AppIcon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out AppIcon.iconset/icon_${s}x${s}.png
  sips -z $((s*2)) $((s*2)) icon.png --out AppIcon.iconset/icon_${s}x${s}@2x.png
done
iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns
```
