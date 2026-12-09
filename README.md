# Moss Zero

Moss Zero is a Windows Command Prompt multitool for inspecting local hardware and authorized networks. It includes live Wi-Fi, Bluetooth, LAN, and USB discovery plus Epson projector controls over PJLink.

Keep `MossZero.cmd`, `msz.cmd`, and `modules/` together. Run `MossZero.cmd` or `msz.cmd` from the checkout, or add the checkout directory to your Windows user PATH to launch from any CMD directory. Type `help` to see the available commands.

## Updates

Interactive launches check the repository’s `main` branch. If a newer version is available, Moss Zero shows the changelog and asks before installing. Restart Moss Zero to load an accepted update.

If you use v0.2.0 or earlier, replace your installation once with a fresh copy from `main`. Keep the files together and point your Windows user PATH at the new launcher directory if you install it in a different location.

Use `version` to see the installed build, `changelog` for release history, and `update` to check manually. Git for Windows is needed for checks. If GitHub requires authentication, run `update signin` to sign in through Git Credential Manager.

## Maintainers

Read [HANDOFF.md](HANDOFF.md) for the architecture, command reference, release procedure, troubleshooting, and verification history.

## Device discovery and control

On an authorized local network, run `discover` and choose the network interface. Enter previews an observation while the scan runs. Esc stops the scan. Use `devices`, `select <number>`, and `inspect` to review the saved results. LAN and PJLink observations of the same IP in that scan share a device entry. Choose a PJLink result and run `connect`, or enter `connect epson <ip>` directly. `remote` shows controls confirmed by the connected projector, and `disconnect` clears the session and its in-memory credentials.

`monitor on` shows Epson command names, response events, and HTTP status codes. The monitor omits addresses, command arguments, greetings, headers, credentials, and response bodies. Use `monitor off` to stop it. Esc cancels PJLink connection and response waits in the interactive console.

Use `sec hash <file>` to calculate a local file’s SHA-256 digest. Paths with spaces can be quoted.
