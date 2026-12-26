# Logi Actions Ring for Universal Control

[日本語](README.ja.md)

Use the **MX Master 4 thumb button (Actions Ring) on both Macs** while Universal Control moves one mouse between them.

With Universal Control, the thumb button works on the Mac the mouse is attached to, but does nothing on the other Mac. This tool, **MXCrossMac**, opens Actions Ring on whichever Mac the pointer is on.

> Unofficial project. Not affiliated with or endorsed by Logitech or Apple. "Logi", "MX Master", "Logi Options+" and "Actions Ring" belong to their owners.

## Is this for you?

| Your setup | Works? |
|---|---|
| One MX Master 4 on a Logi Bolt USB receiver, two Macs linked with Universal Control | Yes |
| MX Master 4 connected directly over Bluetooth | No |
| Switching the mouse with Logi Flow or Easy-Switch | Not needed. The mouse really moves to the other Mac |
| Other Logitech mice | Untested |

## How it works

```mermaid
flowchart LR
  M["MX Master 4<br>thumb button"] -->|Logi Bolt| T["Mac with the mouse<br>MXRingTrigger"]
  T -->|"signed message<br>local network only"| R["Other Mac<br>MXRingReceiver"]
  R -->|keyboard shortcut| A["Actions Ring opens"]
```

1. Logi Options+ stops reporting the thumb button once the pointer leaves for the other Mac.
2. **MXRingTrigger** (Mac with the mouse) turns that reporting back on with a temporary HID++ flag and sees the press.
3. It sends a signed message over your local network to **MXRingReceiver** (the other Mac).
4. MXRingReceiver presses the shortcut that opens Actions Ring there.

When the pointer is on the first Mac, Logi Options+ handles the button as usual.

## Requirements

- Two Macs with macOS 13 or later, already using Universal Control on the same local network
- MX Master 4 connected through a **Logi Bolt USB receiver** (direct Bluetooth is not supported)
- Logi Options+ on both Macs, and its Actions Ring feature
- Xcode Command Line Tools (`xcode-select --install`)

Developed and used on macOS 27 with Apple silicon. Other versions are untested.

## Install

Download the source on **both** Macs:

```sh
git clone https://github.com/ryuki-lab/logi-actions-ring-universal-control.git
cd logi-actions-ring-universal-control
```

**1. Mac with the mouse**

```sh
./scripts/install.sh trigger
```

This creates a random key at `~/Library/Application Support/MXCrossMac/secret.key`. Copy it to the other Mac, for example with AirDrop. Treat it like a password.

**2. The other Mac**

```sh
./scripts/install.sh receiver ~/Downloads/secret.key
rm ~/Downloads/secret.key
```

- In **System Settings > Privacy & Security**, allow `MXRingReceiver` under **Accessibility** (recent macOS versions may use a different name for this list). Allow local network access if asked.
- In **Logi Options+ > Actions Ring > Settings**, set the keyboard shortcut to `Control + Option + Shift + R`.
- **Restart Logi Options+.** In our testing the new shortcut did not work until its background agent was restarted. Restarting the Mac also does this.

**3. Check from the first Mac**

```sh
~/Applications/MXRingTrigger.app/Contents/MacOS/MXRingTrigger --status
~/Applications/MXRingTrigger.app/Contents/MacOS/MXRingTrigger --open-ring
```

## Settings

Optional JSON files in `~/Library/Application Support/MXCrossMac/`. Restart the app after changing them.

| File | Key | Default | Meaning |
|---|---|---|---|
| `trigger.json` | `peerHost` | `""` | IPv4 address of the receiver. Empty means automatic discovery |
| `trigger.json` | `peerPort` | `49152` | Used with `peerHost` |
| `trigger.json` | `probeTimeoutMs` | `60` | Raise it on slow Wi-Fi (10-500) |
| `receiver.json` | `listenPort` | `49152` | UDP port |
| `receiver.json` | `bindAddress` | `"0.0.0.0"` | Address to listen on |
| `receiver.json` | `advertise` | `true` | Announce with Bonjour |
| `receiver.json` | `shortcutKeyCode` | `15` (R) | macOS virtual key code |
| `receiver.json` | `shortcutModifiers` | `["control","option","shift"]` | Must match Logi Options+ |
| `receiver.json` | `premiereSideButtons` | `false` | Back/Forward become Undo/Redo in Premiere Pro |

## FAQ

**Do I have to open anything after a restart?** No. Both apps and the Logi Options+ background agent are set to start when you log in. The Logi Options+ window can stay closed.

**Does it send anything to the internet?** No. The two Macs only talk to each other. See [PRIVACY.md](PRIVACY.md).

**Why does the receiver need Accessibility?** macOS requires it for any app that presses keys. MXRingReceiver uses it to press the Actions Ring shortcut, and for the optional Premiere Pro buttons.

**Why is there no download?** Apps that are not notarized by Apple trigger security warnings, so for now you build from source with one command.

## Limitations

- For about a second after the pointer switches Macs, the button may not respond.
- Pointer location is inferred from the cursor being parked at a screen edge and from recent mouse activity. It can occasionally guess wrong.
- Both clocks must be within 60 seconds of each other.
- Apps are signed ad hoc. After rebuilding the receiver, you may need to allow it in System Settings again.
- Logi Options+ updates may change the behavior this relies on.

## Troubleshooting

- **`--open-ring` does nothing on the other Mac:** restart Logi Options+ there and check the shortcut and permission.
- **`--open-ring` works but the button does not:** look for `MX Master 4 found` in `trigger.log` in the settings folder.

## Uninstall

```sh
./scripts/uninstall.sh          # keeps settings and key
./scripts/uninstall.sh --purge  # removes them too
```

## License

[MIT](LICENSE). See also [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
