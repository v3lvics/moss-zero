# Moss Zero changelog

## 0.5.1 - 2026-12-10

- Fix first-use Wget discovery after WinGet reports a successful installation. Search actual portable package directories, installed-package registry entries and newly persisted PATH entries.
- Retry discovery briefly and report rejected executable probes. Add a Windows regression test for a portable install without a command alias.

## 0.5.0

- Add optional GNU Wget-powered website mirroring with offline link conversion and ZIP or folder output.
- Add automatic first-use Wget provisioning through WinGet, web doctor, and an interactive mirror wizard with optional extra asset domains.
- Preserve partial downloads and prevent overwriting existing destinations.

## 0.4.0 - 2026-12-09

- Add Epson Web API remote control without requiring PJLink, and improve Epson connectivity diagnostics and adapter selection.
- Join and restore Windows-saved Wi-Fi profiles with confirmation.
- Check for updates only when requested. Show a short version prompt, offer the newest release by default, and let users request an intermediate version.

## 0.3.0 - 2026-12-09

- Combine existing discovery providers and merge LAN and PJLink observations by IP.
- Add device selection, inspection, and unified Epson session commands.
- Add cancellable PJLink waits, an Epson protocol monitor that omits payloads and credentials, and local SHA-256 file hashing.

## 0.2.1 - 2026-12-09

- Fetch updates from GitHub main. Refresh v0.2.0 and older installations manually from main once to switch channels.

## 0.2.0 - 2026-12-09

- Check the GitHub stable channel at interactive startup and ask before installing a newer version.
- Add version, changelog, and on-demand update commands.
- Refresh the startup banner and group release commands in help.

## 0.1.0 - Initial release

- Add live Wi-Fi, Bluetooth, USB, and local network discovery with keyboard navigation.
- Add Epson PJLink discovery and remote controls, with a confirmation before powering off.
- Add screen privacy masking and the msz launcher.
