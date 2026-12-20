# ChromeOS Style Lock Screen for Omarchy

A lock screen for [Omarchy](https://omarchy.org) modeled on ChromeOS.

![Ambient mode: clock, weather and date at the bottom left, shut down and battery at the bottom right](screenshots/ambient-en.jpg)

![Active mode: blurred wallpaper with the avatar and password field](screenshots/active-en.jpg)

It has two modes:

- **Ambient** (when nobody is using the machine): sharp wallpaper, a large clock with the current weather and date at the bottom left, the playing track at the top right, and a shut down button with the battery level at the bottom right.
- **Active** (after you move the mouse or press a key): the wallpaper blurs and dims, and your avatar, name and a pill-shaped password field fade in. After 20 seconds with no activity and an empty field it returns to ambient.

It also:

- Shows `~/.face` as a round avatar, or an initial in the theme's accent color when there is no photo.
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

### Updating

```bash
omarchy plugin update ivancorrea.chromeos-lock
omarchy restart shell
```

The update shows what changed and asks before applying it. Restart the shell afterwards, while the screen is unlocked: the lock stays loaded, so reloading plugins does not pick up every change. Your settings in `shell.json` are kept. Coming from 1.0, face unlock stays off and the [settings button](#settings) is not on the bar until you put it there.

Preview it without locking with `omarchy-shell lock preview`. Click to close the preview.

To set your photo, save a square image as `~/.face`.

## Settings

The plugin also brings a small bar button (a face icon) that opens its settings: weather, keeping the screen on, and face unlock with its home networks. Put it beside Omarchy's indicators:

```bash
omarchy bar put ivancorrea.chromeos-lock --after omarchy.indicators
```

<img src="screenshots/settings-en.png" width="368" alt="Lock screen settings: weather, screen on when plugged in, unlock with my face, and a home Wi-Fi network">

Its switches and the home network list only edit `shell.json`, so the options below can also be set by hand. Until Facelock is ready, it walks you through setting it up instead (see [Setup](#setup)).

## Options

Options go on the plugin's entry in `~/.config/omarchy/shell.json`: the one in the `plugins` list, or its bar entry once the settings button is on the bar (the bar entry wins). They apply as soon as the file is saved.

```json
{ "id": "ivancorrea.chromeos-lock", "weather": true, "keepScreenOnAC": true }
```

| Option | Default | What it does |
|---|---|---|
| `weather` | `true` | Shows the current temperature and conditions next to the clock. |
| `keepScreenOnAC` | `true` | Keeps the locked screen lit on AC power. Set it to `false` to blank the screen a few seconds after locking, as Omarchy does by default. |
| `faceUnlock` | `false` | Unlocks with your face through [Facelock](https://github.com/tyvsmith/facelock). See [Face unlock](#face-unlock). |
| `faceTrustedNetworks` | `[]` | Home networks for face unlock with an ordinary (non-infrared) camera, as `{ "mac": "<router MAC>", "name": "<label>" }`. The settings button fills this in. |

## Face unlock

Face unlock is off by default and the password always works. With it on:

![The password field checking your face, with a note that a camera without infrared unlocks only on a home network](screenshots/face-en.jpg)

- The camera stays off until you press a key on the lock screen. The password field then says it is checking your face, and the camera looks for a few seconds. Moving the mouse shows the field without turning the camera on.
- If your face is not recognized, type your password, or press Enter on the empty field to try again. After three misses only the password works until the next lock.
- After the computer sleeps or hibernates while locked, only the password works.
- Recognition is Facelock's. The lock never sees camera frames; it asks the `omarchy-lock-face` PAM service and acts on the answer.

### Infrared and ordinary cameras

Facelock refuses ordinary (RGB) cameras unless `require_ir = false` is set in `/etc/facelock/config.toml`, because a good photo can fool them. Facelock rejects still images by default, but that does not stop a video.

- **Infrared camera** (Facelock's default): face unlock works anywhere.
- **Ordinary camera** (`require_ir = false`): face unlock works only on the home networks you add in the settings, and the lock says so while it checks. A home network is recognized by its router's MAC address, so a network that only copies your Wi-Fi name does not count. Anywhere else, the lock asks for the password.

This is a convenience, not extra security. On an ordinary camera, someone with a good photo or video of you, on your home network, could unlock it.

`require_ir` is Facelock's setting, not this plugin's, so the plugin never changes it. It applies to every service connected to Facelock (`sudo`, polkit, a login manager), and the home-network rule protects only this lock screen: those other services would accept an ordinary camera anywhere. Removing the plugin leaves the setting as you left it. See [Allowing an ordinary camera](#allowing-an-ordinary-camera).

### Setup

Open the settings button. Until Facelock is ready, it lists the steps and marks each one done as it finds it done, so a step already taken is skipped:

<img src="screenshots/face-steps-en.png" width="368" alt="The setup steps in the settings: three done, enrolling your face next, then connecting to the lock screen">

| Step | What it runs |
|---|---|
| Install Facelock | Opens Omarchy's floating terminal with `yay -S --needed facelock-bin`. You review and confirm the install there. |
| Prepare Facelock | `facelock setup --non-interactive --no-pam --systemd --no-enroll`: downloads the models, sets up the key that protects face data, and enables the daemon. |
| Ordinary camera | Shown when `v4l2-ctl` finds no infrared camera and Facelock still requires one. It runs nothing: it points here, and is marked done once you have [allowed an ordinary camera](#allowing-an-ordinary-camera) yourself. |
| Enroll your face | `facelock enroll` for your user. Look at the camera. |
| Connect to the lock screen | Creates `/etc/pam.d/omarchy-lock-face` when it is missing, then `facelock pam add --service omarchy-lock-face`. The service ends in `pam_deny.so`, so nothing but a recognized face passes it. This follows Facelock's integration guide and does not touch `sudo`, polkit or the password lock service. |

The ordinary-camera step only looks again. Every other step but the install runs through `pkexec`, so the system's own polkit dialog asks for your password; the plugin never sees it. Each command is a fixed string in `BarWidget.qml`: no setting, network value or probe output reaches it. Then turn on **Unlock with my face** and, with an ordinary camera, add your home network.

To do the same by hand (with an ordinary camera, first see [Allowing an ordinary camera](#allowing-an-ordinary-camera)):

```bash
yay -S facelock-bin
sudo facelock setup --no-pam --systemd
test -e /etc/pam.d/omarchy-lock-face || printf '%s\n' '#%PAM-1.0' \
  'auth       required                    pam_deny.so' \
  'account    include                     system-local-login' \
  | sudo tee /etc/pam.d/omarchy-lock-face >/dev/null
sudo facelock pam add --service omarchy-lock-face --no-confirm
```

To undo it, turn the option off, then take Facelock out of the PAM service:

```bash
sudo facelock pam remove --service omarchy-lock-face --if-present --no-confirm
```

Setup creates `/etc/pam.d/omarchy-lock-face` only when it is missing. If it created it, the file is now just the three lines above, and you can delete it with `sudo rm /etc/pam.d/omarchy-lock-face`. If the file was there before, keep it.

### Allowing an ordinary camera

This changes Facelock for every service that uses it, which is why the plugin leaves it to you. First see which services those are:

```bash
facelock pam status --all
```

If any besides `omarchy-lock-face` is listed, an ordinary camera would unlock it too, on any network. Only go on if you accept that, or remove Facelock from those services first. Then run `sudo facelock config edit` and set, under `[security]`:

```toml
require_ir = false
```

Facelock checks the file when you save and restarts its daemon. Raising `threshold` under `[recognition]` (0.80 by default, for example to 0.85) makes a photo less likely to pass. Test with `sudo facelock test`; a photo of you should not match.

To go back, set `require_ir = true` the same way. Removing the plugin does not do this for you.

### Improving recognition

Facelock compares your face with every model enrolled for you and keeps the best match. When your face stops passing in some light, such as evening light, a lamp, or only the glow of the screen, enroll one more model in that light rather than lowering `threshold`:

```bash
sudo facelock list                    # the models you already have, by label
sudo facelock enroll -l evening       # a new label adds a model; an existing one replaces it
sudo facelock test                    # which model matched, and how closely
```

- Enroll where you use the computer: same seat, distance and screen angle, in the light that fails.
- `facelock test` right after enrolling runs in the same light, so it looks better than it will later. Lock the screen to try it for real.
- Each attempt on the lock screen is logged with its similarity: `journalctl -u facelock-daemon | grep similarity`. Matches just above `threshold` mean another model would help.
- A lower `threshold` also lets a photo pass more easily, especially on an ordinary camera. Raise it back if you lowered it to get through a bad light.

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
