# Moss Zero

Moss Zero is a Windows Command Prompt multitool for inspecting local hardware and authorized networks. It includes live Wi-Fi, Bluetooth, LAN, and USB discovery plus Epson projector controls over PJLink.

Keep `MossZero.cmd`, `msz.cmd`, and `modules/` together. Run `MossZero.cmd` or `msz.cmd` from the checkout, or add the checkout directory to your Windows user PATH to launch from any CMD directory. Type `help` to see the available commands.

## Updates

Type `update` to check the repository’s `main` branch. If a newer version is available, Moss Zero shows the current and available versions and installs only if you answer yes. Restart Moss Zero to load an accepted update. Running `update` selects the newest release. Use `update <version>` to request an intermediate release newer than your running version from the last 50 commits on `main`.

If your installed updater checks `stable`, run `update` to install the v0.2.1 channel switch and restart. Then run `update` again to install the latest release from `main`.

Use `version` to see the installed build, `changelog` for release history, and `update` to check manually. Git for Windows is needed for checks. If GitHub requires authentication, run `update signin` to sign in through Git Credential Manager.

## Maintainers

Read [HANDOFF.md](HANDOFF.md) for the architecture, command reference, release procedure, troubleshooting, and verification history.

## Device discovery and control

On an authorized local network, run `discover` and choose the network interface. Enter previews an observation while the scan runs. Esc stops the scan. Use `devices`, `select <number>`, and `inspect` to review the saved results. LAN and PJLink observations of the same IP in that scan share a device entry. Choose a PJLink result and run `connect`, or enter `connect epson <ip>` directly. `remote` shows controls confirmed by the connected projector, and `disconnect` clears the session and its in-memory credentials.

`monitor on` shows Epson command names, response events, and HTTP status codes. The monitor omits addresses, command arguments, greetings, headers, credentials, and response bodies. Use `monitor off` to stop it. Esc cancels PJLink connection and response waits in the interactive console.


### Epson Wi-Fi and diagnostics

For **Quick Connection / Simple AP**, check the projector network screen for its exact SSID and IP. For **Advanced / Infrastructure**, use a network that permits traffic between the PC and the projector. Some guest networks isolate devices.

- `epson wifi` lists the Windows adapter, current profile, IP information and visible networks. Names containing Epson or iProjection are hints.
- `epson wifi join` lets you pick an adapter and a connectable Windows-saved profile. Save the profile in Windows first if the network is new. Windows manages the credentials.
- `epson diagnose <ip>` checks PJLink reachability and reports whether the endpoint requires a password. Add `http` or `https[:port]` only when your model documents the Epson Web API.
- Use `epson connect <ip>` after diagnosis, and `epson wifi restore` before closing Moss Zero to restore the previous connection on that adapter.

If PJLink is disabled and the model documents the Epson Web API, use `epson connect <ip> web http` or `epson connect <ip> web https[:port]`, then `epson remote`. Moss Zero checks for a valid ESC/VP21 power response, prompts for Web Control credentials on a Digest challenge, and lists the controls the endpoint confirms. Web-only mode supports power, AV mute, freeze, and volume where available. Power-off requires confirmation. Input switching uses the PJLink input list.

Both Wi-Fi changes require confirmation. iProjection, Basic Control and ESC/VP.net are model-specific and currently have no separate Moss Zero adapter.

Use `sec hash <file>` to calculate a local file’s SHA-256 digest. Paths with spaces can be quoted.
