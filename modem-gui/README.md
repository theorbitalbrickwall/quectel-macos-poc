# Quectel apps: menu bar and debug window

Two separate apps that talk to the modem with AT commands only. They do not
touch the data connection, so they work next to ECM (or the QMI tool).

- `QuectelMenu`: a menu bar item with the modem's state and a few controls.
- `QuectelDebug`: a window for debugging, in the spirit of Quectel's QNavigator
  for Windows. See [Debug window](#debug-window).

Both work on a real modem, through the serial driver and over direct USB; see
[Status in the top-level README](../README.md#status).

## Install

Needs the Xcode command line tools. Build both apps and copy them into
`/Applications`:

```bash
scripts/install.sh
```

Remove them:

```bash
scripts/install.sh --uninstall
```

Build `build/QuectelApps.dmg`, a disk image with the apps and a link to
Applications to drag them onto:

```bash
scripts/bundle.sh --dmg
```

- The apps are signed ad hoc and built for the processor type of this Mac.
  `ARCHS="arm64 x86_64"` builds universal apps; that needs Xcode.
- Set `DEVELOPMENT_TEAM` to an Apple developer team ID to sign with that
  team's certificate, and `NOTARY_PROFILE` to a `notarytool` profile to
  notarise the apps and the disk image. Other Macs warn about apps without
  both.
- **Open at login** in the menu bar app's menu starts it when you log in.
- GitHub Actions builds the disk image on every push (artifact
  `quectel-apps`, ad hoc, universal).

## Releases

Pushing a version tag makes GitHub Actions (`release.yml`) build universal
apps, sign them with a Developer ID certificate, have Apple notarise them and
publish `QuectelApps-<version>.dmg` as a GitHub release:

```bash
git tag v1.2.3
```

```bash
git push origin v1.2.3
```

A tag like `v1.2.3-rc1` makes a pre-release. The serial driver is not part of
a release: its USB entitlement has to come from Apple first.

The workflow needs these repository secrets (Settings, Secrets and variables,
Actions):

| Secret | Content |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | The Developer ID Application certificate with its private key, exported from Keychain Access as a `.p12` file and encoded with `base64` |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen for that export |
| `NOTARY_KEY_P8` | The text of an App Store Connect API key file (`AuthKey_<key ID>.p8`); a team key with the Developer role is enough |
| `NOTARY_KEY_ID` | The key ID of that key |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the key list in App Store Connect |

Encode the exported certificate for the first secret:

```bash
base64 -i DeveloperID.p12 | pbcopy
```

This workflow has not made a release yet.

## Menu bar app

Shows: technology and signal bars in the menu bar; operator, band, RSRP / RSRQ
/ SINR / RSSI, registration, SIM state, APN, IP address and USB network mode in
the menu.

Controls: set the APN, switch the USB network mode (with a reboot), switch the
eSIM profile, send a raw AT command, read, delete and send SMS.

A new APN applies to the first PDP context. The data connection keeps the old
one until the modem attaches again, so the app offers to reboot the modem,
which takes about 25 seconds. While the modem reboots, also after a USB mode
switch, the menu says so.

### SMS

**Messages…** opens a window with the messages stored on the modem, with
**New Message…**, **Reply…** and **Delete…**. When a message arrives, the app
beeps and the menu bar shows an envelope with the number of new messages
until the window is opened.

- Any character can be sent and received, including Turkish letters and
  emoji. Long messages are split when sent and joined when received.
- The app uses the storage the modem is set to (`AT+CPMS`) and switches the
  port to PDU mode (`AT+CMGF=0`, the modem's default).
- Messages come from the network and are not trusted: control characters
  and characters that change the text direction are shown as "�", and a
  sender that is a name instead of a number cannot be replied to.
- Parts of a long message are joined only when they arrived within an hour
  of each other.
- Sent messages are not kept.
- Reading the list marks the messages as read on the modem, so after a
  restart of the app they no longer count as new.

### eSIM

Needs an eUICC as the modem's SIM: a removable eSIM card in the SIM slot, or
one soldered next to the modem. A normal SIM has no profiles to switch
between.

With an eUICC, the **eSIM** submenu shows its EID (click to copy
it) and the installed profiles with their ICCID. The profile in use has a
check mark. Choosing another one switches to it, after a confirmation; the
data connection drops until the modem has registered with the new profile.

- Switching sends one command, to enable the chosen profile. The eUICC
  disables the profile in use itself, and keeps it when the switch fails.
  When the eUICC answers "busy", the switch is tried again for about ten
  seconds.
- This uses the modem's own `AT+QESIM` commands. Without an eUICC, or with a
  firmware that lacks the command, the submenu is not shown.
- Profile names come from the operator and are not trusted: they are cleaned
  like SMS text and cut to 64 characters.
- The eSIM is read when the app finds the modem, when the SIM state changes
  and on **Refresh now**, not at every poll.
- Profiles cannot be downloaded, renamed or deleted here.

After a switch the modem reads the new profile by itself within a few
seconds, without a restart. Until then the menu shows "SIM: switching
profile…".

#### Notifications

An eUICC stores a notification for the profile's operator at each switch,
and the modem does not send them. The app does, after a switch and when it
starts:

- Each notification goes over HTTPS from the Mac to the server named in the
  profile (SM-DP+), and is removed from the eUICC once the server confirms.
- It contains the EID and the ICCID of the profile.
- The server's certificate must be one macOS trusts or one under a GSMA eSIM
  root.
- What could not be sent, for example while the Mac is offline, stays on the
  eUICC, is shown at the bottom of the submenu, and is tried again: after a
  minute at first, then every ten minutes.

### Run

Without installing:

```bash
swift run -c release QuectelMenu
```

One status poll in the terminal, without the menu bar (good first test):

```bash
swift run -c release QuectelMenu --status
```

The stored SMS in the terminal:

```bash
swift run -c release QuectelMenu --messages
```

Send one SMS from the terminal:

```bash
swift run -c release QuectelMenu --send-sms +491701234567 "Merhaba dünya"
```

The eSIM's EID and profiles in the terminal:

```bash
swift run -c release QuectelMenu --esim
```

Switch to the profile with this ICCID, without a confirmation:

```bash
swift run -c release QuectelMenu --esim-enable 8932042000000199885F
```

The notifications waiting on the eSIM:

```bash
swift run -c release QuectelMenu --esim-notifications
```

Send them to their servers and remove the confirmed ones:

```bash
swift run -c release QuectelMenu --esim-notifications-send
```

Remove them without sending:

```bash
swift run -c release QuectelMenu --esim-notifications-remove
```

## Debug window

```bash
swift run -c release QuectelDebug
```

- Left: a list of ready-made AT commands, in groups (module, SIM, eSIM, network,
  data, USB, GNSS, SMS, power). Double-click one to send it. Commands with an
  orange warning triangle change the modem's state and ask first. Commands
  with a blue pencil have values to fill in, so they are put in the input
  field instead of being sent. The same legend is shown under the list.
- Right: a log with a timestamp on every line. `>` is what was sent, `<` is
  what the modem sent, including messages it sends on its own (URCs).
- Bottom: type any AT command and press Return. Up and Down recall earlier
  commands. **Save Log…** writes the log to a text file.

Pick the port at the top and press **Connect**. The modem port
(`/dev/cu.quectel3`) is the default, so the debug window and the menu bar app
(which uses `/dev/cu.quectel2`) can run at the same time. By default the modem
sends URCs to the AT port only; to see them, quit the menu bar app and connect
to `/dev/cu.quectel2`.

A port can be open in one program at a time. A second program gets "Resource
busy". This is on purpose: two programs on one port would take each other's
replies. It also applies to `quectel_at.py` while one of the apps has the port.

One command without the window, for scripts and quick tests:

```bash
swift run -c release QuectelDebug --run ATI
```

```bash
swift run -c release QuectelDebug --port /dev/cu.quectel2 --run ATI
```

Not included (QNavigator has them): SMS and call screens, TCP/IP tests,
firmware download.

## How the apps reach the modem

1. If the serial driver from `../serial-driver` is installed, they use its
   ports (`/dev/cu.quectel2` for the menu bar app).
2. Otherwise they open the modem's USB interface directly through Apple's
   IOUSBHost framework (interface 2 for the menu bar app).

On macOS 27 this works without `sudo`. If `--status` fails with "Cannot open
the modem's USB interface", try it once with `sudo`.

## Notes

- SINR comes from `AT+QCSQ`, which reports 0 to 250, and is converted to dB
  as value / 5 - 20. The manual does not state this formula; on the EC25-EUX
  the result agrees with `AT+QENG="servingcell"` to within about 2 dB.

## Tests

```bash
swift test
```

## Files

- `Sources/ModemKit`: AT parsing, AT channel, status model, SMS (`SMS.swift`),
  eSIM profiles (`ESIM.swift`) and notifications
  (`ESIMNotifications.swift`, `ESIMRoots.swift`), serial and USB transports, the port monitor
  and the command list of the debug window.
- `Sources/QuectelMenu`: the menu bar app; `Messages.swift` is the SMS window.
- `Sources/QuectelDebug/main.swift`: the debug window.
- `Tests/ModemKitTests`: tests with a fake modem.
- `scripts`: `bundle.sh` builds the app bundles and the disk image (and
  signs and notarises them when asked),
  `make-icon.swift` draws their icon, `install.sh` copies them into the
  Applications folder.
