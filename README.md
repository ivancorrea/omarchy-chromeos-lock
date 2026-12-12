# ChromeOS Style Lock Screen for Omarchy

A lock screen for [Omarchy](https://omarchy.org) modeled on ChromeOS.

![Ambient mode: clock, weather and date at the bottom left, shut down and battery at the bottom right](screenshots/ambient-en.jpg)

![Active mode: blurred wallpaper with the avatar and password field](screenshots/active-en.jpg)

It has two modes:

- **Ambient** (when nobody is using the machine): sharp wallpaper, a large clock with the current weather and date at the bottom left, the playing track at the top right, and a shut down button with the battery level at the bottom right.
- **Active** (after you move the mouse or press a key): the wallpaper blurs and dims, and your avatar, name and a pill-shaped password field fade in. After 20 seconds with no activity and an empty field it returns to ambient.

It also:

- Shows `~/.face` as a round avatar, or an initial in the theme's accent color when there is no photo.
- Integrates with any PAM face-unlock module wired ahead of `pam_unix.so` in `/etc/pam.d/omarchy-lock-password` (such as Miru, Glance, Howdy, or custom modules): floats the avatar down with an orbiting white shimmer ring while scanning, snaps solid white with a ripple on match, and falls back to the password field cleanly without counting misses as failed password attempts. When no face module is configured, the lock behaves identically to stock ChromeOS mode.
- Keeps the screen lit while locked on AC power and blanks it only on battery. This can be turned off.
- Types the digit printed on a numpad key even when the lock surface misses the Num Lock state (see [omacom/omarchy#7162](https://github.com/omacom/omarchy/issues/7162)).
- Follows the language picked in Omarchy under Setup > Language, with English as the fallback.

Password and fingerprint authentication are Omarchy's own: the plugin is derived from Omarchy's built-in `omarchy.lock` and keeps its PAM flows unchanged.

## Install

```bash
omarchy plugin add https://github.com/ivancorrea/omarchy-chromeos-lock.git --enable
```

The manifest declares the plugin as a replacement for Omarchy's built-in lock (`"clonedFrom": "omarchy.lock"`), the same way `omarchy plugin clone` marks a clone. Enabling it turns off `omarchy.lock`. The shell then runs it as the lock's authentication service and routes the `lock` commands to it. To go back to the built-in lock screen:

```bash
omarchy plugin disable ivancorrea.chromeos-lock
```

Disabling or removing the plugin turns `omarchy.lock` back on.

Preview it without locking with `omarchy-shell lock preview`. Click to close the preview.

To set your photo, save a square image as `~/.face`.

## Options

Options go on the plugin's entry in the `plugins` list of `~/.config/omarchy/shell.json`. They apply as soon as the file is saved.

```json
{ "id": "ivancorrea.chromeos-lock", "weather": true, "keepScreenOnAC": true }
```

| Option | Default | What it does |
|---|---|---|
| `weather` | `true` | Shows the current temperature and conditions next to the clock. |
| `keepScreenOnAC` | `true` | Keeps the locked screen lit on AC power. Set it to `false` to blank the screen a few seconds after locking, as Omarchy does by default. |
| `faceAutoStart` | `true` | Automatically starts a face scan when leaving the ambient screen (mouse move, click, or non-typing key press) when a face-unlock PAM module is configured in `/etc/pam.d/omarchy-lock-password`, so manual locking stays in ambient mode until you return. Set it to `false` to scan only on Enter or clicking the avatar. |
| `faceAutoStartOnLidOpen` | `true` | Automatically starts a face scan (after a `400ms` lift delay) when opening the laptop lid (`omarchy-shell lock wake`) or resuming from sleep, even when `faceAutoStart` is `false`. |
| `faceDropStyle` | `"subtle"` | Avatar entry motion during face unlock: `"subtle"` (gentle float-down) or `"top"` (drop from below the top bezel). |
| `facePamModule` | `""` | Optional PAM module name (or array of names) to recognize in `/etc/pam.d/omarchy-lock-password` in addition to built-in patterns (`pam_miru.so`, `pam_glance.so`, `pam_howdy.so`, `howdy/pam.py`, `pam_face*.so`, `pam_hello.so`). |
| `faceUnlock` | auto | Optional boolean override to force face-unlock UI handling on (`true`) or off (`false`) regardless of PAM auto-detection. |

### Face unlock

![Face unlock recognized: subtle avatar float-down with orbiting white shimmer ring and solid white unlock ripple](screenshots/face-unlock.gif)

![Face unlock fallback: ring flashes on miss and smoothly reveals the password field underneath](screenshots/face-unlock-failure.gif)

If a face-unlock PAM module is placed ahead of `pam_unix.so` in `/etc/pam.d/omarchy-lock-password`, the lock screen detects it automatically (built-in patterns cover `pam_miru.so`, `pam_glance.so`, `pam_howdy.so`, `howdy/pam.py`, `pam_face*.so`, and `pam_hello.so` / `pam_linux_hello.so`, and any other module can be named via `facePamModule` in `shell.json`):

- **Engine-agnostic PAM signaling:** any non-error PAM info message emitted before the password prompt starts the scanning animation immediately; silent modules that emit no info text enter the scanning state automatically if PAM stays busy for `120ms`.
- **Clean scanning UI:** while evaluating, the wallpaper blurs softly and only the circular avatar floats gently into place with a tapered white light shimmer orbiting its rim (no `"Checking..."` box or password field cluttering the screen). Typing at any time brings up the password field immediately.
- **Validation & fallback:** on recognition, the outline snaps to a full solid white circle with a soft expanding ripple before unlocking. On a miss or timeout, the password field fades in underneath without counting as a failed password attempt.
- **Triggering & preview:** scans auto-start when leaving the ambient screen (`faceAutoStart: true`) and on lid open / resume (`faceAutoStartOnLidOpen: true`), while manual locking stays in ambient mode until you return; pressing Enter on an empty field or clicking the avatar also triggers a fresh scan. Preview the animation without locking via `omarchy-shell lock previewFace scanning` / `success` / `failure` / `hidePreview`.
- **Zero overhead when unused:** without a face module in `/etc/pam.d/omarchy-lock-password` (or with `"faceUnlock": false`), no auto-scan runs and no ring is rendered.

### Weather and network access

With `weather` on, the lock screen fetches the current conditions from [Open-Meteo](https://open-meteo.com) when it locks and every 15 minutes while it is locked. The preview (`omarchy-shell lock preview`) never fetches.

- **Location:** the one set in Omarchy's weather widget. Right before each fetch, the lock reads at most 4 KiB of `~/.local/state/omarchy/settings/weather.json`; a larger file is ignored. Nothing is fetched when no location is configured.
- **Request:** to `https://api.open-meteo.com` over HTTPS with a 5 second timeout and a 64 KB response limit. It sends only the latitude and longitude.
- **Opting out:** set `"weather": false`. The setting is read from `shell.json` before any request, so weather stays off until it has loaded. With weather off, the lock neither reads `weather.json` nor makes requests.

## Translations

Strings live in `i18n/<language>.json`, one file per Omarchy language code (`en.json`, `pt-BR.json`, ...). English, Spanish, Brazilian Portuguese and European Portuguese are included. Pull requests adding languages are welcome: copy `i18n/en.json` and translate the values. `dateFormat` uses Qt date format patterns.

## Keeping up with Omarchy

The authentication code comes from Omarchy's built-in lock screen. When Omarchy fixes something in `shell/plugins/lock/`, this plugin is updated to match. Please open an issue if the lock screen misbehaves after an Omarchy update.

## License

MIT. See [LICENSE](LICENSE). Derived from the lock screen in [Omarchy](https://github.com/omacom/omarchy), copyright David Heinemeier Hansson.
