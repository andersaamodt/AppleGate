# AppleGate AI Notes

## Upstream Standards
- Read the repository README first.
- Read `/Users/andersaamodt/git/phronesis/standards/` for cross-repo policy.
- Read theurgy docs only where AppleGate depends on that generation layer.

## Local Exception Ledger

### Language Boundaries
- POSIX sh: primary backend and guardian control plane in `scripts/applegate-backend.sh` and `scripts/applegate-guardian.sh`.
- Python: none.
- Rust: none.
- C: none.
- C++: none.
- Native/generated: first-phase theurgy posture with generated macOS-native output.
- Other: none.

### Storage Roots
- Primary durable app data: `~/.applegate`
- Config: `~/.applegate`
- Cache: app-owned home-root state only
- Logs: app-owned home-root state only
- Temp/scratch: `${XDG_STATE_HOME:-$HOME/.local/state}/applegate/build/swiftpm`

### Durable File Formats
- User-facing editable files: plain text where present
- App-facing machine state: plain text
- Append-only logs: plain text where present
- Opaque formats and justification: none for canonical durable state

### Theme System
- Classification: none
- Catalog source: n/a
- Ordering: n/a
- Keyboard contract: n/a
- Persistence: n/a
- Depth contract: n/a

### Runtime And Bridge Ownership
- Backend action surface: `scripts/applegate-backend.sh`
- Backend path resolution owner: generated native host and backend contract
- Shell-fragment policy: explicit backend actions only
- Native/generated boundary: generated macOS-native shell around a shell backend

### Tests
- Test entrypoints under `.tests/`: yes
- Backend contract coverage: yes
- UI/static/native-shell coverage: yes, through native and packaging checks
- Known gaps: keep the gatekeeper-control surface narrow and avoid turning the app into a general macOS utility suite

### Release, Build, Generated Output, And Cruft
- Release artifact root: `${XDG_STATE_HOME:-$HOME/.local/state}/applegate/dist`
- Build output root: `${XDG_STATE_HOME:-$HOME/.local/state}/applegate/build` and generated native output outside the checkout
- Generated source roots: operator-local generated native output only
- Disposable cruft roots: no runtime state belongs in the repo
- Repo-local generated fixtures: none intended beyond tests

### Approved Exceptions
- Theurgy-generated native macOS output is intentional.
- AppleGate is macOS-only by design.

### Pending Decisions
- Add typed Product IR and runtime-manifest contracts only if AppleGate grows beyond the current shell boundary.
