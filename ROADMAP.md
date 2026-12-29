# Warmth Roadmap

Last updated: 2026-12-29 (v1.1.0)

## Current Assessment

- **Footprint:** ~21,000 LOC across four components:
  - Swift 6 menu bar app (`swift/`)
  - ObjC/C hardware + CLI core (`Warmth.m`, `main.m`, `WarmthLogic.m`)
  - Node/Stripe license server (`server/app.js`)
  - Static Next.js site (`web/`)
- **Strengths:** Near-zero dependencies (no SwiftPM packages; only `stripe` on the server), macOS + Ubuntu CI (`.github/workflows/ci.yml`), and automated contract checks for live-drag (`scripts/check-live-drag.py`), URL allowlisting, secrets, and end-to-end checkout (`server/prove.js`).
- **Launch gaps:** Apple Developer ID signing/notarization (v1.0 ships ad-hoc signed), switching the Railway license server from Stripe Test to Live keys (daily encrypted backups are built and enabled by setting `WARMTH_BACKUP_KEY`), and a Homebrew cask.
- **Maintainability hotspots:** Four files hold ~38% of the codebase — `server/app.js` (2,247 LOC), `Warmth.m` (2,047 LOC), `swift/Settings.swift` (1,955 LOC), and `swift/MenuPanel.swift` (1,588 LOC).
- **Product constraints:** Evening Ramp supports both Custom and Sunset-to-Sunrise schedules, and builds target `arm64` + macOS 14.0+ (`Makefile`). Intel `x86_64` is intentionally deferred because CoreBrightness private ObjC encodings differ on `x86_64` (`BOOL` is `c` vs `B`) and require Intel hardware verification (`Warmth.m`).

---

## Phase 1: Ship v1.0 (1–2 days)

Assuming a `Developer ID Application` certificate and server hosting are ready.

- [x] **Add notarization & release packaging.** `make package` in `Makefile` now builds and verifies `dist/Warmth.dmg` (with `Applications` symlink), `dist/Warmth.zip`, and `dist/SHA256SUMS.txt`, with `SIGN_IDENTITY` + `NOTARY_PROFILE` ready for `notarytool`/`stapler` once a Developer ID cert is enrolled.
- [ ] **Deploy and verify the license server.** Host `server/Dockerfile` with persistent `/data`, configure live Stripe webhook + `WARMTH_TRUST_PROXY` + `WARMTH_BACKUP_KEY`, and run `scripts/prove-test-purchase.sh` against staging. *(Daily AES-256-GCM encrypted backups implemented in `server/lib/backup.js`, scheduled automatically in `server/index.js`, and manageable via `node server/admin.js backup-keygen | backup | backup-verify | restore`.)*
- [x] **Wire production site & links.** Deployed `web/` to `https://warmth.jrmolina.workers.dev` with `NEXT_PUBLIC_PRO_PRICE="$20"` (swap in a custom domain later if desired).
- [x] **Cut `1.0.0` release.** Bumped `swift/Info.plist` to `1.0.0` (build `2`); pushing tag `v1.0.0` runs `.github/workflows/release.yml` to package, verify, and publish `Warmth.dmg`, `Warmth.zip`, and `SHA256SUMS.txt`.
- [ ] **Publish Homebrew cask/formula.** Add a `brew install --cask warmth` tap pointing to the notarized GitHub Release archive and SHA-256.

---

## Phase 2: Post-Launch Stability & UX Polish — v1.1 (3–5 days)

- [x] **First-launch & CLI onboarding.** Guide new users past ad-hoc Gatekeeper approval before launch and onboard them onto both the menu bar app and the `warmth` CLI:
  - **Pre-launch Gatekeeper guide (done):** Added `FirstLaunchGuide` (`web/` `#install` section + `/activated` drawer) with a direct `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension` button and copyable `xattr` fallback, and updated `.github/workflows/release.yml` and `README.md` to lead with **System Settings → Privacy & Security → Open Anyway**.
  - **Bundle `warmth` CLI inside `Warmth.app` (done):** `Makefile` and `scripts/dev-sign.sh` embed and sign `warmth` inside `Warmth.app/Contents/Helpers/warmth` for local builds and release packages (`make package`).
  - **In-app first-run & CLI onboarding (done):** Added `CLIInstaller` (`swift/CLIInstaller.swift`), a dismissible first-run welcome window (`swift/WelcomeSheet.swift`, re-openable from **Settings → Startup → Welcome guide**), and a **Command Line** section in Settings (`swift/SettingsCLI.swift`) with one-click **Install `warmth` CLI**, automatic `PATH` hint when needed, and copyable starter commands.
- [x] **Automated release CI.** Added tag-triggered `.github/workflows/release.yml` (`v*` + manual dry-run) that runs `make test`, packages and verifies `dist/Warmth.dmg` + `Warmth.zip` + `SHA256SUMS.txt` (with optional Developer ID signing/notarization secrets), and publishes the GitHub Release.
- [x] **In-app diagnostics.** Added a "Copy Diagnostics" button in `swift/SettingsAbout.swift` (mirroring `warmth doctor` read-only) and removed the disabled auto-install checkbox from `swift/SettingsUpdates.swift`.
- [x] **In-app updates.** Added a zero-dependency verified self-updater (`swift/Updater.swift`, wired into `swift/SettingsUpdates.swift`) that fetches GitHub Release assets (`Warmth.zip` + `SHA256SUMS.txt`) from allowlisted HTTPS GitHub hosts, verifies the `CryptoKit` SHA-256 digest, bundle ID, version, and `codesign --verify --strict --deep`, then atomically swaps `Warmth.app` and relaunches (falling back to browser `Download…` when the app bundle isn't writable).
- [x] **Split the 4 monoliths.** Split `server/app.js`, `swift/Settings.swift`, `swift/MenuPanel.swift`, and `Warmth.m` into focused modules.
- [x] **Clean legacy artifacts.** Renamed `CNightshift` → `CWarmth`, `NightShiftClient.swift` → `WarmthClient.swift`, and `scripts/verify-nightshift*` → `scripts/verify-warmth*`, and removed unused `docs/` and stale `Warmth.xcodeproj`.

---

## Phase 3: Product Expansion — v1.2+ (1–2 weeks)

Driven by user feedback after v1.0.

- [x] **Sunset-to-Sunrise ramp support.** Added CoreBrightness `SunriseSunsetProvider` bridge (`swift/menu_bridge.m`) with offline NOAA solar fallback (`swift/SunSchedule.swift`), enabled Evening Ramp & `Full at` on Sunset-to-Sunrise schedules (`swift/Ramp.swift`, `swift/WarmthClient.swift`), and added optional "+1h/+2h/+3h/+4h after sunset" targets in **Settings → Evening Ramp**.
- [x] **Schedule presets & profiles.** Added optional Saturday/Sunday **Weekend Full at** override in **Settings → Evening Ramp** (`weekend-full` file) and quick menu bar ramp pause (**1 hr** / **Tomorrow** / **Resume**) in `swift/MenuPanel.swift` and `swift/Ramp.swift`.
- [x] **Universal binary / macOS 14 decision.** Lowered minimum deployment target to **macOS 14.0 Sonoma** (`Makefile`, `swift/Info.plist`, `.github/workflows/release.yml`) after verifying zero Swift 6 warnings on `arm64-apple-macos14.0`. Kept **Apple Silicon (`arm64`) only** because `Warmth.m` enforces `arm64` CoreBrightness private ObjC type encodings (`BOOL` is `B` on `arm64` vs `c` on `x86_64`) that cannot be safely shipped without Intel hardware verification.
- [x] **Server storage upgrade.** Upgraded `server/lib/store.js` and `server/Dockerfile` to Node 22's built-in SQLite (`node:sqlite`, WAL mode, `BEGIN IMMEDIATE` ACID transactions, default `/data/licenses.sqlite`) with automatic one-time migration from sibling `licenses.json` and full `.json` backward compatibility.
- [x] **Opt-in anonymous product analytics.** Added zero-ID daily counters on the license server (`POST /telemetry`, `server/lib/telemetry.js`, `node server/admin.js telemetry [days]`), an off-by-default **Settings → Privacy** toggle with a live JSON payload preview (`swift/Telemetry.swift`, `swift/SettingsTelemetry.swift`), and updated the Privacy Policy (`web/app/privacy/page.tsx`).
