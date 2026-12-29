# Warmth Roadmap

Last updated: 2026-12-28 (v1.0.0)

## Current Assessment

- **Footprint:** ~21,000 LOC across four components:
  - Swift 6 menu bar app (`swift/`)
  - ObjC/C hardware + CLI core (`Warmth.m`, `main.m`, `WarmthLogic.m`)
  - Node/Stripe license server (`server/app.js`)
  - Static Next.js site (`web/`)
- **Strengths:** Near-zero dependencies (no SwiftPM packages; only `stripe` on the server), macOS + Ubuntu CI (`.github/workflows/ci.yml`), and automated contract checks for live-drag (`scripts/check-live-drag.py`), URL allowlisting, secrets, and end-to-end checkout (`server/prove.js`).
- **Launch gaps:** Apple Developer ID signing/notarization (v1.0 ships ad-hoc signed), switching the Railway license server from Stripe Test to Live keys plus automated `/data/licenses.json` backups, and a Homebrew cask.
- **Maintainability hotspots:** Four files hold ~38% of the codebase — `server/app.js` (2,247 LOC), `Warmth.m` (2,047 LOC), `swift/Settings.swift` (1,955 LOC), and `swift/MenuPanel.swift` (1,588 LOC).
- **Product constraints:** Evening Ramp activates only on macOS Custom schedules (Sunset to Sunrise is untouched), and builds target `arm64` + macOS 15.0+ only (`Makefile`).

---

## Phase 1: Ship v1.0 (1–2 days)

Assuming a `Developer ID Application` certificate and server hosting are ready.

- [x] **Add notarization & release packaging.** `make package` in `Makefile` now builds and verifies `dist/Warmth.dmg` (with `Applications` symlink), `dist/Warmth.zip`, and `dist/SHA256SUMS.txt`, with `SIGN_IDENTITY` + `NOTARY_PROFILE` ready for `notarytool`/`stapler` once a Developer ID cert is enrolled.
- [ ] **Deploy and verify the license server.** Host `server/Dockerfile` with persistent `/data`, configure live Stripe webhook + `WARMTH_TRUST_PROXY`, add daily encrypted backup of `/data/licenses.json`, and run `scripts/prove-test-purchase.sh` against staging.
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

- [ ] **Sunset-to-Sunrise ramp support.** Allow Evening Ramp to read macOS sunset times and ramp to `Full at` (or an offset like "+2h after sunset") without forcing users onto a Custom schedule.
- [ ] **Schedule presets & profiles.** Add weekday/weekend `Full at` times and quick manual pause ("Pause ramp for 1 hour" / "Until tomorrow") from the menu bar.
- [ ] **Universal binary / macOS 14 decision.** Evaluate requests for Intel Macs (`x86_64` + `arm64` via `lipo`) or macOS 14 Sonoma before widening `SWIFT_TARGET` in `Makefile`.
- [ ] **Server storage upgrade (when volume warrants).** Migrate `licenses.json` to SQLite (`node:sqlite` or `better-sqlite3`) if concurrent load or admin reporting outgrows the flat file.
- [x] **Opt-in anonymous product analytics.** Added zero-ID daily counters on the license server (`POST /telemetry`, `server/lib/telemetry.js`, `node server/admin.js telemetry [days]`), an off-by-default **Settings → Privacy** toggle with a live JSON payload preview (`swift/Telemetry.swift`, `swift/SettingsTelemetry.swift`), and updated the Privacy Policy (`web/app/privacy/page.tsx`).
