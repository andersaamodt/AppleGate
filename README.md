# AppleGate

AppleGate is a macOS-native preferences app for turning off Apple's execution gatekeeping and keeping those choices from silently reverting later.

## What it does

- Lists the main macOS execution gatekeeping controls that Apple exposes or enforces.
- Lets you immediately disable the controls that can be disabled from normal macOS.
- Marks protections that are recommended to leave enabled.
- Explains which protections cannot be disabled from a normal running macOS system.
- Installs a launchd guardian so your chosen settings are re-applied after boot and after macOS changes them.
- Writes the root System Policy preference that backs the System Settings "Allow applications from" control, so it does not have to rely on that GUI step alone.

## Project shape

- `templates/macos/App.swift.template` is the source of truth for the native app.
- `scripts/applegate-backend.sh` reports current state and manages local desired state.
- `scripts/applegate-guardian.sh` installs and runs the privileged launchd guardian.
- `scripts/render-native-desktop.sh` regenerates the Swift package under `generated/macos`.

## Build

```sh
sh scripts/render-native-desktop.sh
sh tools/release/build-macos-app.sh
```

The app is macOS-only by design.
