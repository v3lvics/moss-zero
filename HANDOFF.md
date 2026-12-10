# Moss Zero engineering handoff

This document is the entry point for a maintainer or an AI agent starting without chat history. Check the current branches and source before applying anything here. The current update channel is `main` as of v0.2.1. The verification record below includes historical checks from v0.2.0.

## 1. Start here

1. Open [v3lvics/moss-zero](https://github.com/v3lvics/moss-zero) and inspect `main` for source and updates.
2. Read [README.md](README.md), [VERSION](VERSION), [CHANGELOG.md](CHANGELOG.md), [MossZero.cmd](MossZero.cmd), and the module affected by the new request.
3. Check what the user actually asked for in the new chat. The items under **Open work** are context for future requests.
4. Work in the GitHub repository. The owner explicitly moved future work to GitHub. Existing v0.2.0 users can install the v0.2.1 bridge from `stable` and restart to switch channels, then update again from `main`.
5. Use feature branches for work in progress. A version bump published to `main` makes the update available to installations using that channel.

### Project intent and owner preferences

- A small Windows CMD multitool with a green terminal style and ordinary hardware and network utilities.
- It runs inside a normal Command Prompt. No web frontend, installer service, administrator requirement for normal use, or additional runtime dependency unless a feature genuinely needs one.
- Both `mosszero` and the short alias `msz` matter. Existing installations have the launcher directory on the Windows user PATH.
- Use the actual adapters, the actual operating system, and the actual protocol replies. A fixture is useful for tests. Production output must come from real providers.
- The owner wants discovery to stay live while a result is highlighted or inspected. Enter opens a preview without stopping the scan. Esc stops it.
- Screen privacy should default to on. Visible identifying fields are masked where handled by the display layer. Local scan traffic uses the PC's normal network stack.
- The `update` command starts update checks. Users can decline an available update, and accepted updates activate on restart.
- Prefer short commands, clear status, and straightforward errors. Preserve the existing dark green and bright green theme. Cyan indicates focus, details headings, or an available update.
- Network discovery and projector control are for networks and devices the operator is authorized to use. Discovery still has to work with unavailable services, access restrictions, unsupported devices, and empty results.

## 2. Checkout and run

The Windows target uses built-in Windows PowerShell, not a separately installed PowerShell 7 shell. The launcher starts `powershell.exe` with `-NoLogo -NoProfile -Mta`. Git for Windows is needed for update checks. Bluetooth's watcher compiles a small C# source file at runtime against the Windows and .NET Framework metadata already on the machine.

From a Windows checkout:

```bat
MossZero.cmd
msz.cmd
```

Keep the launcher, alias, `modules/`, `VERSION`, and `CHANGELOG.md` together. To run it from any directory, the user PATH must include the directory holding the launcher and alias. Running from a checkout does not set PATH automatically.

A portable noninteractive smoke check from Windows PowerShell is:

```powershell
@('help', 'version', 'changelog', 'privacy', 'echo smoke', 'exit') |
    cmd.exe /d /c 'call MossZero.cmd && echo RETURNED-TO-CMD'
```

This tests the redirected CMD path. Installing an update and using the arrow-key UI require an interactive console. A test that pipes commands cannot establish that the keyboard or live screen works.

## 3. Command inventory

| Area | Commands | Behavior to preserve |
| --- | --- | --- |
| Console | `help`, `status`, `time`, `echo <text>`, `clear`, `exit` | Case-insensitive command names. `exit` returns to the caller. `echo` prints the text entered. |
| Screen privacy | `privacy`, `privacy on`, `privacy off` | On by default each launch. `privacy` reports the current state. |
| Releases | `version`, `changelog`, `update [version]`, `update signin` | Manual check with `update`. Sign-in requires an interactive console and uses Git Credential Manager. |
| Wi-Fi | `wifi help`, `wifi scan`, `wifi info`, `wifi adapters` | Show Windows wireless observations, current association, and driver capabilities. |
| Bluetooth | `bt help`, `bt scan`, `bt list`, `bt info`, `bt inspect [number]` | Live Classic/BLE where supported, paired list, adapter capabilities, and inspection using the last list. |
| Network | `net help`, `net info`, `net scan`, `net ping <address>` | OS network configuration, authorized IPv4 subnet selection, neighbor discovery, and explicit ICMP connectivity test. |
| Hardware | `hardware`, `usb list`, `sys info`, `scan all` | Combined inventory and discovery. `usb help`, `sys help`, and `scan help` also work. |
| Epson discovery | `epson help`, `epson scan`, `epson connect [ip] [http\|https[:port]]` | Pick the authorized network, inspect responders, then use an IP or the saved scan results to connect. |
| Epson information | `epson info`, `epson status`, `epson remote`, `epson disconnect` | Show detected capabilities and live status, open a numbered or arrow-key remote menu, and clear the session. |
| Epson control | `epson on`, `epson off`, `epson mute`, `epson unmute`, `epson input`, `epson freeze`, `epson unfreeze`, `epson volume [up\|down]` | Commands depend on capabilities detected on connection. Power-off always needs affirmative confirmation. |

Leaving a module verb blank normally shows module help. Interactive menus support arrows, Enter, and Esc. Numbered or one-shot alternatives exist for redirected input. Live previews show a compact subset of fields. Use module information commands when more detail is needed.

## 4. Source map and entry points

| File | Ownership and important code |
| --- | --- |
| [MossZero.cmd](MossZero.cmd) | Stable CMD entry point, PowerShell payload loader, top-level command registry, banner, console loop, privacy mask, shared menu and formatting helpers. |
| [msz.cmd](msz.cmd) | Alias that delegates to the adjacent launcher. |
| [modules/Network.ps1](modules/Network.ps1) | `Invoke-MossNative`, Wi-Fi commands, adapter and IPv4 arithmetic, subnet enumeration, redirected network scan, ping. |
| [modules/Bluetooth.ps1](modules/Bluetooth.ps1) | Adapter and radio inspection, WinRT task bridge, watcher compilation, bounded paired enumeration, cached result inspection. |
| [modules/BluetoothWatch.cs](modules/BluetoothWatch.cs) | WinRT `DeviceWatcher` event bridge for Classic and BLE, synchronized result table, copied snapshots, watcher disposal. |
| [modules/Live.ps1](modules/Live.ps1) | Select the subnet, start workers, paint the live terminal list, handle input, retain scan snapshots for other commands, stop workers. |
| [modules/LiveWorker.ps1](modules/LiveWorker.ps1) | Continuous providers for Wi-Fi, Bluetooth, USB, IPv4 LAN, and Epson. Publishes snapshots and status to shared state. |
| [modules/Hardware.ps1](modules/Hardware.ps1) | USB device list, CIM system specs and fallback, hardware overview and combined discovery. |
| [modules/Epson.ps1](modules/Epson.ps1) | PJLink framing and authentication, Epson Web API, session setup, capability-gated remote control, redirected discovery. |
| [modules/Update.ps1](modules/Update.ps1) | Release channel, Git subprocess, version validation, preview and consent, staging, atomic activation. Registers `version`, `changelog`, and `update`. |
| [VERSION](VERSION) and [CHANGELOG.md](CHANGELOG.md) | Runtime version source and release notes. Use `changelog` to read the release notes. |
| [.gitignore](.gitignore) | Excludes the application's generated `.moss-updates/` directory from Git. |

### Bootstrap and command dispatch

The batch header sets `MOSS_BOOTSTRAP` to the launcher path. It reads a validated active commit pointer if present and sets `MOSS_PROGRAM` to either the installed payload or the adjacent checkout payload. The PowerShell source begins at the `# MOSS POWERSHELL SOURCE` marker. The loader extracts the payload using the last occurrence of that marker. Be careful when adding an identical marker string below the boundary.

The payload dot-sources the modules from the active program's directory. It creates the command registry, initializes privacy, and prints the banner. It then reads complete lines from `[Console]::ReadLine()`. The first token identifies a command, and the remainder is passed as one string. `Invoke-Module` independently parses the module verb and its remaining argument.

Add root commands to the registry and the appropriate `help` category. Module actions follow the existing `Usage`, `Description`, and `Run` registration pattern. The process stays in the user’s CMD session. Application command errors are caught and displayed, and exiting attempts to clear any active projector credentials. Keep Windows PowerShell 5.1 compatibility when adding syntax or APIs.

### Console rendering and privacy

`Write-Result` and live menu rendering use `Get-MossDisplayText` to remove unsafe control characters from displayed data and to replace recognized local identifiers with `[private]`. `Initialize-MossPrivacy` derives patterns from the Windows computer name, username, visible local adapter IP addresses, and common MAC formats. The mask is built at startup and when privacy is explicitly re-enabled.

This is a convenience for screen sharing. It acts on the strings that pass through the display helpers and matches values the runtime knows about. User-entered text, other devices’ reported names, and output outside those helpers can contain identifying details. The mask does not change traffic, the account, DNS, interface addresses, or packet metadata. Keep application errors sanitized and pass new device-supplied text through the display layer. Avoid putting scan dumps and real equipment identifiers in the repository.

## 5. Live discovery behavior

1. An interactive scan calls `Show-LiveDiscovery`. LAN and Epson discovery first use `Select-LiveSubnet`. Interfaces with a gateway sort before those without one. The user can choose the right link when Wi-Fi, Ethernet, and virtual adapters coexist.
2. The screen creates one PowerShell instance per source and launches `LiveWorker.ps1` asynchronously.
3. Workers share a synchronized hashtable. Each writes `status-<source>` and `items-<source>`, using new snapshots rather than asking the renderer to enumerate a collection being changed on another thread.
4. Entries have a stable `Key` plus a display `Label` and preview `Detail`. Bluetooth and Epson carry a `Device` object for later inspection or connection. The UI preserves first-seen order among current items and tries to retain selection by key across snapshots.
5. The foreground loop owns all console input and rendering. Up and Down move, Page Up and Page Down step through the list, and Enter updates the preview. Rendering can continue while new devices arrive.
6. Esc sets the shared stop flag, saves supported result lists, and stops and disposes workers. New providers must leave sockets, processes, and watchers cleanly on stop.

### Provider behavior

- **Wi-Fi:** Uses `netsh wlan show networks mode=bssid` and refreshes the Windows result list periodically. Live display extracts SSID/BSSID blocks from Windows text. The one-shot listing prints the original report with BSSID, signal, channel, and authentication fields. Receive times depend on the adapter, driver, location permissions, and Windows refresh behavior. The live preview is capped and uses the textual output shape.
- **Bluetooth:** Uses Windows WinRT association endpoints. The compiled watcher listens on Classic and BLE transports according to the adapter's reported support. It tracks add/update/remove events and reports connected, present, or sufficiently evidenced endpoints. The bounded paired-list flow is separate. Device names and signal can be missing. Concurrent event callbacks synchronize through a C# lock, and the UI receives copies.
- **USB:** The live provider uses `Get-PnpDevice -PresentOnly` and selects USB instance IDs. The one-shot path can fall back to `pnputil /enum-devices /connected /bus USB`. Device inventory availability depends on the Windows services and environment available to the process.
- **LAN:** Uses the selected active IPv4 subnet, the Windows ARP cache, and bounded concurrent ICMP batches on subnets of up to 1,022 usable hosts. Larger subnets use cached IPv4 neighbors. A host that ignores ICMP or has not been observed in the ARP cache can be absent.
- **Epson:** Interactive discovery combines PJLink Class 2 UDP broadcast and a direct TCP 4352 PJLink-greeting check on the selected subnet when it fits the sweep limit. Larger subnets use broadcast. Redirected discovery uses the bounded Class 2 broadcast path. Read the next section for how results are classified.
- **Combined:** `scan all` runs Wi-Fi, Bluetooth, USB, and optionally LAN providers. Press Esc at the network selection step to run the hardware providers without the LAN worker. Epson has its own discovery command.

## 6. Epson operation and troubleshooting

The owner previously reported that an active, physically nearby Epson did not show up. That remains an open real-device verification item. A nearby projector may be on another VLAN, in a direct wireless mode, connected to a separate network, isolated by the access point, or configured with PJLink disabled. The original implementation depended on Class 2 broadcast. The interactive direct PJLink check was added to catch reachable services that do not reply to that broadcast.

### First real-device check

1. Identify the projector model and its LAN IP address from its network screen. Keep the actual address in the troubleshooting session.
2. Confirm Windows and the projector have a route between them. Choose the relevant Wi-Fi or Ethernet interface in `epson scan`. Virtual adapters can be valid test networks but are normally the wrong choice for a physical projector.
3. Check the projector's network settings for PJLink and the configured PJLink password. The menu names and behavior differ by model. [Epson PJLink settings](https://files.support.epson.com/docid/cpd6/cpd61020/source/network/tasks/selecting_other_network_settings_iml.html)
4. Use `epson connect <ip>`. This bypasses discovery only. It still uses the normal protocol negotiation and password prompt where required.
5. If connection works, use `epson info` and `epson status`. Check the available controls before trying changes. Test power-off on an authorized projector when it is safe to interrupt its use.
6. To test freeze or volume, use the model's supported Epson Web API scheme and port. For example, `epson connect <ip> https` or `epson connect <ip> https:8443` where documented for the device. Leave TLS certificate validation enabled. [Epson Web API specification](https://files.support.epson.com/pdf/specs/webapi_specifications_en_rev08.pdf)

### What the implementation actually does

- Discovery recognizes the PJLink Class 2 response and/or the TCP greeting. It attempts to confirm manufacturer and model where information is available. If a password is required or only broadcast evidence is available, the result must remain **unverified**. Do not equate any responding PJLink device with an Epson.
- `Connect-Epson` checks the manufacturer reported by the authenticated PJLink session. Following a successful connection, it queries model and capabilities and retains the selected session in memory.
- PJLink control uses CR-terminated frames over TCP 4352. Current code handles the no-password greeting and the documented MD5 and SHA-256 challenge forms. It surfaces password failure and command failure, applies bounded connection/read timeouts, and queries read-only capabilities before offering mutation controls. [PJLink protocol specifications](https://pjlink.jbmia.or.jp/english/data_cl2/PJLink_5-1.pdf)
- Control maps power, AV mute, status, and input to PJLink. Input selection comes from the device's reported input list. The input class is taken from the device's supported responses.
- Epson Web API support can supplement a PJLink session or be selected explicitly with `epson connect <ip> web http|https[:port]`. In Web-only mode a valid ESC/VP21 power response is required before a session opens. It uses ESC/VP21 over HTTP(S) with Digest credentials as applicable. It probes `FREEZE?` and `VOL?` before exposing these controls. Redirects and use of a proxy are disabled for the projector endpoint. Epson Web Control credentials and PJLink credentials are handled separately.
- `epson off` and the equivalent menu action go through the same affirmative confirmation path. `epson disconnect` and normal exit clear the in-memory session secrets. Keep passwords out of command arguments, debug logs, fixtures used on real networks, and release artifacts.
- There is no generic discovery guarantee for devices that expose only Epson's proprietary discovery interfaces, cannot be routed to, or have PJLink turned off. Keep the manual IP path working and establish actual model support before adding an Epson-specific protocol.

## 7. GitHub updates and local activation

### How the update check works

1. `Update.ps1` targets `https://github.com/v3lvics/moss-zero.git` and `refs/heads/main`.
2. On request, it creates a uniquely named bare Git directory under `.moss-updates/` and fetches the main ref with one commit of history. A normal check suppresses credential prompts and caps the fetch wait. `update` checks the newest version. `update <version>` searches for a specific newer release in the last 50 commits of main’s first-parent history. `update signin` explicitly permits Git Credential Manager to open sign-in.
3. The updater verifies that `FETCH_HEAD` resolves to a commit and validates its three-part `VERSION`. Equal or lower versions are skipped. A newer version displays `UPDATE AVAILABLE` and the version change. Installation requires an explicit yes in an interactive console.
4. After consent, Git archives the fetched commit. The installer extracts allowed application files only, checks that required files and the expected version are present, and parses the PowerShell scripts. The staging and active version directories are on the same local installation path.
5. The installer holds a local lock, stages under `.moss-updates/versions/<commit-sha>/`, then atomically writes or replaces `.moss-updates/active`. It rechecks the active version under the lock to avoid letting an older concurrent update overwrite a newer active one. It cleans its transient check directory.
6. Restart loads the staged payload from the active commit path. The original CMD entry point stays in place. The normal PATH commands and their invoking directory do not change when a release activates.

The update trust model is Git over HTTPS to the configured repository and a fetch pinned to the returned commit. Consent is required before activation. A signed-release requirement is not currently implemented. Control who can publish to `main`. Preserve the bootstrap's loader contract across releases since an installed launcher stays in place while it loads the new version's payload.

If the repository becomes public, fetching the published branch should generally work without credentials. If it is private or access is restricted, a user needs authorized Git access. Git Credential Manager owns any stored credentials. Moss Zero does not need a token file. [GitHub credential caching on Windows](https://docs.github.com/en/get-started/git-basics/caching-your-github-credentials-in-git?platform=windows)

### Publishing a runtime release

1. Make source changes on `main` or a feature branch intended for `main`. Run the relevant tests.
2. Increase `VERSION` for a runtime release. Add its `## <version> - <date>` section above previous entries in `CHANGELOG.md`. Describe user-visible behavior and any setup changes.
3. Confirm the whole release is present. If adding a dependency that is required for launch, check `Install-MossUpdate`'s archive allowlist and required-files list against both the previous installer and the new runtime. Check that the bootstrap can load the new payload.
4. Publish the tested release commit to `main` and verify the resulting GitHub ref.
5. Read `VERSION` and `CHANGELOG.md` from `main` again and confirm that the commit is retrievable. Where Windows testing is available, check from an older isolated install that already uses `main`. Test **N** or Enter first, then **Y**, then restart and run `version`.
6. Keep unrelated docs-only edits on `main` without a runtime version bump. That avoids offering installations an update for a handoff or README edit.

If a newly activated version fails to start, diagnose that version before changing the release branch. The base checkout remains on disk alongside staged releases. There is no rollback command in v0.2.0. In an isolated test installation, moving the local `.moss-updates/active` pointer file aside with Moss Zero closed lets the original launcher use the adjacent payload again. Preserve the pointer and staged directories until diagnosis is complete. A user who already installed a faulty version will not downgrade automatically if the update branch points to an older version.

## 8. Verification record and next-test checklist

This record distinguishes tests performed during development from coverage a future maintainer still needs. Test fixtures and transient logs were kept outside the repository. No automated test suite is checked in at this snapshot.

| Area | Evidence from development | Important remaining coverage |
| --- | --- | --- |
| Launchers | `mosszero` and `msz` resolved from an unrelated CMD directory. `exit` returned to CMD. | Repeat after loader, alias, or release changes. |
| CLI and privacy | Help, version, changelog, echo, and privacy toggles exercised. A known local identity value was masked when on and visible when off. | Test unusual usernames and additional display paths when changing redaction. Avoid claiming all identifying text is covered. |
| Console menus | A Windows interactive session confirmed arrow navigation, Enter preview, Esc, and continued Bluetooth results with the preview open. | Check resize, narrow windows, and visually wide device labels if rendering changes. |
| Wi-Fi | Windows returned observed wireless data. A live provider test returned real wireless results with the Wi-Fi service available. | Verify different Windows locales, disconnected radios, restricted location permissions, and adapters with multiple BSSIDs. |
| Bluetooth | Real adapter capabilities, paired list, Bluetooth Classic and BLE discovery, device inspection, and cancel were verified. | Test disabled and missing radios, return from sleep, and varied adapter drivers. |
| Hardware and USB | Real USB and PC inventory was exercised. Combined discovery displayed actual provider output. | Test hot-plug and unavailable inventory services in the combined screen. |
| Network | Loopback ping and scan flow on an isolated host-only Windows subnet were verified. | Test a populated authorized test LAN, IPv4 mask boundaries, and missing ICMP responses. |
| Epson | PJLink digest calculation checked. A loopback responder exercised status, AV mute, input, and power confirmation. The direct discovery fallback identified an authentication-required greeting on loopback. | A physical Epson was not verified. Validate discovery, real password negotiation, standby behavior, operational status, and the optional Web API on the owner's model. |
| Update | The actual GitHub stable check returned up to date at v0.2.0. An isolated Git fixture tested skipping, installing, activation after restart, and updating an already staged version. The GitHub `main` and `stable` version files matched after publication. | Repeat the check after changes to release structure or auth. Add coverage for bad archives, failed activation, concurrent launches, and a previous installer reading a new release. |

### Practical test sequence for a new PR or commit

- Inspect the diff against the target branch. Ensure no user paths, test scan output, tokens, credentials, or staged install directories appear.
- Parse the embedded PowerShell payload and modified `.ps1` modules using Windows PowerShell. A Linux shell or PowerShell 7 parser does not cover the Windows APIs used during execution.
- Run the redirected smoke check and confirm the CMD return marker. For changes to menus, also run with a real interactive Windows console or Windows PTY.
- For changes to discovery, test both a positive result and clean cancellation. Use loopback or an isolated authorized network as appropriate. Record the Windows APIs and hardware actually available.
- For changes to Epson, a CR-framing loopback fixture can isolate the protocol logic. Write or read frames by byte or with an explicit bounded CR reader. A reader that waits for an optional LF after CR can deadlock against a correct peer.
- For changes to the updater, test against a separate local Git fixture or isolated install directory before testing the actual update branch. Keep any fixture version bumps out of the application repository.
- Report unsupported hardware, sandbox-restricted system services, and fixture-only validation precisely. A successful loopback exchange does not establish that the physical Epson works.

## 9. Open work and maintenance notes

These are useful starting points when a future request touches the corresponding area.

| Area | Current limitation or decision |
| --- | --- |
| Physical Epson | Highest-value investigation if the owner asks. Gather model, network path, and PJLink setting in-session. Determine whether broadcast, direct PJLink, or the model’s own Epson tool can see it. |
| Live Wi-Fi | Uses periodically refreshed Windows output. A provider with structured native data could improve localization and per-BSSID detail. Confirm actual adapter behavior before changing the source. |
| Live providers | Some logic overlaps between the one-shot modules and `LiveWorker.ps1`. When refactoring, preserve scoped network selection, incremental results, bounded work, and redirected command behavior. |
| Console layout | Screen height is sized when the live view initializes. Long UTF-16 strings and unusually narrow or resized windows can need extra testing. |
| Network coverage | IPv4 only for active device discovery. ARP and ICMP leave blind spots. Keep discovery limited to an authorized selected subnet and avoid equating an empty list with absence of devices. |
| Privacy | Screen masking is deliberately narrower than network anonymity or complete redaction. Document newly exposed data honestly and keep real identifiers out of support artifacts. |
| Release integrity | HTTPS and pinned fetched commits are implemented. Signed artifacts, a first-class rollback command, and checked-in tests are future options. They are outside the current v0.2.0 feature set. |
| Repository visibility | The owner said they intend to make it public. Read the actual GitHub visibility when it matters. Public source and access to a person's network or hardware are separate concerns. |

## 10. Checklist for handing off another change

Update the relevant section of this file if you change behavior that a later maintainer might otherwise miss. State the actual branch and version, what the change affects, how it was verified, and which hardware or environments remain untested. Keep the README as a short launch guide. Use the changelog for releases and this file for engineering context.

A useful prompt for a fresh chat is:

> Continue Moss Zero in the v3lvics/moss-zero GitHub repository. Read HANDOFF.md, then check the current main ref. Work in GitHub and preserve the Windows CMD launch commands, live scans, consent-based updates, and projector power-off confirmation. For the new task, inspect the relevant code and report any hardware behavior you could not verify.

## Incremental device platform

The combined `discover` command reuses the live Windows workers. The saved registry merges PJLink and LAN observations by IPv4 address within one scan and tracks the selected result separately from the active Epson session. An unauthenticated discovery hint does not grant controls. Manual or selected-device connection still runs Epson identification and capability checks. A connected session represents a verified device and retained in-memory credentials. PJLink uses a fresh TCP exchange for each operation. No passwords are saved to disk.

`modules/Transport.ps1` owns the bounded TCP connect and CR-frame read used by PJLink. Authentication, status parsing, and control semantics stay in the Epson adapter. The opt-in monitor receives command names and outcomes, so it never needs access to a raw exchange to redact it. Epson Web API calls retain their existing HTTP timeouts.

Keep Windows PowerShell 5.1 as the bootstrap while narrowing integration boundaries. A future C#/.NET 10 component can start with one native Windows provider behind the discovery interface. Validate Windows deployment, architecture support, cancellation, and updater packaging before introducing a required runtime or moving command dispatch. The existing Bluetooth watcher already provides a small C# boundary. DNS-SD, mDNS, SSDP, additional adapters, native WLAN and IP Helper integration, and packet capture remain future increments.

Run the PJLink loopback tests with `python tests/test_pjlink.py powershell.exe` on Windows or `python3 tests/test_pjlink.py pwsh` on Linux. They bind TCP 4352 on loopback. Windows CMD, live scan input, projector hardware, and the Epson Web API have separate verification requirements.

## Website mirroring (v0.5.0)

`modules/Web.ps1` registers `web mirror [url] [destination]` and `web doctor`. It validates HTTP(S) URLs and destination paths, invokes an optional GNU Wget 1.x executable from PATH, and uses the existing display and confirmation helpers. The launcher loads the module and the updater validates it. Wget performs recursive static retrieval and link conversion; it is not a browser or server backup. The first confirmed mirror can automatically provision GNU Wget via the exact WinGet package in user scope; `web doctor` remains read-only. Check portable WinGet link paths, actual package directories, package registry records and persisted PATH directly after setup; do not assume the inherited CMD environment has refreshed. Never disable robots/TLS checks. A same-parent unique staging folder protects existing output; the ZIP is produced with .NET ZipFile and moved to the final name only after the crawl and archive creation succeed. Preserve partial working files and report incomplete results. The optional domain list expands crawl scope; redirects can still leave it. See README for the limits.
