# Warmth

Set your screen warmth from the menu bar or CLI instead of digging through System Settings. Choose a maximum warmth and let your display ramp up gradually to peak intensity right on time. The evening ramp and intensity maximums are available in **Warmth Pro**.

Website: [warmth.jrmolina.workers.dev](https://warmth.jrmolina.workers.dev/) · Downloads: [GitHub Releases](https://github.com/freechie/warmth/releases/latest)

## Install

1. Download `Warmth.dmg` from [GitHub Releases](https://github.com/freechie/warmth/releases/latest) (macOS 15.0+, Apple Silicon) and drag **Warmth.app** into `/Applications`.
2. Warmth is currently ad-hoc signed. Open **Warmth.app** once and dismiss the macOS unverified-app prompt, then open **System Settings → Privacy & Security → Security** and click **Open Anyway** next to `"Warmth.app" was blocked` (confirm with your password or Touch ID). You can also open that pane directly from the [install guide](https://warmth.jrmolina.workers.dev/#install).
3. Terminal alternative:
   ```sh
   xattr -dr com.apple.quarantine /Applications/Warmth.app
   ```

## Menu bar

- **Color temperature** updates display warmth live as you drag.
- **Max** sets the peak warmth for Evening Ramp when you release the slider.
- **Full at** sets the time warmth reaches your max (12-hour or 24-hour clock in Settings).
- Customize accent color tinting and global keyboard shortcuts in **Warmth Settings**.

## Evening Ramp

Warmth reads your schedule and current warmth intensity from System Settings.

When enabled on a Custom schedule, Evening Ramp glides from your starting warmth to your **Max** and reaches it at your **Full at** time. With no time set, it targets 8 hours from now (or the end of your schedule, whichever comes first). Sunset to Sunrise schedules are left alone.

## CLI

```sh
warmth              # show current warmth intensity and status
warmth 40           # set warmth to 40 and turn Night Shift on
warmth 0            # turn Night Shift off
warmth max 60       # set the ramp's max
warmth ramp 8:30pm  # reach the max at 8:30 PM
warmth -h           # show all commands
```

Warmth values are whole numbers from `0` to `100`. Max values are from `1` to `100`.

## Warmth Pro

Manual Night Shift control from the menu bar and CLI is free forever.

Evening Ramp includes a 14-day free trial and is unlocked with a one-time **Warmth Pro** purchase covering up to **3 Macs** with no account required:

- `warmth buy` — open checkout
- `warmth license` — show license status
- `warmth license <code>` — link a second or third Mac using a one-time join code

## Build & Test

```sh
make all      # build warmth CLI and Warmth.app
make install  # install to /usr/local
make test     # run all checks and test suites
open Warmth.app
```

To build release archives (`dist/Warmth.dmg`, `dist/Warmth.zip`, and `dist/SHA256SUMS.txt`):

```sh
make package LICENSE_SERVER=https://license.example.com
```

Add `SIGN_IDENTITY="Developer ID Application: ..."` and `NOTARY_PROFILE=<profile>` when signing and notarizing with a Developer ID certificate. For ad-hoc signed GitHub Release downloads, see [Install](#install) above.

## Support

For license support, include your receipt and the output of `warmth license id`. For bugs or feedback, open an issue on [GitHub](https://github.com/freechie/warmth/issues).

## License

Licensed under the [Apache License 2.0](LICENSE).
