# AppleGate AI Notes

- AppleGate is in a first-phase Theurgy posture.
- `theurgy.project.toml` is the explicit runtime contract boundary for the app.
- The current implementation remains shell-first with a native generated desktop surface.
- Keep the app focused: this is a narrow macOS gatekeeper-control tool, not a general utility suite.

## Current Boundaries

- Canonical UI contract: `app-blueprint/app.ir.yaml`
- Shell control plane: `scripts/applegate-backend.sh`
- Guardian/watch behavior: `scripts/applegate-guardian.sh`
- Native generation flow: `scripts/render-native-desktop.sh`

## Next Theurgy Step

- Add typed Product IR and runtime-manifest contracts only when AppleGate needs richer native runtime coordination than the current shell boundary can provide.
