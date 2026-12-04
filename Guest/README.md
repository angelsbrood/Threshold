# Guest

The clean room's Linux image, and the helper that runs inside it.

| Path | What it is |
| --- | --- |
| `helper/` | `threshold-guest`, a Swift package built for aarch64 Linux with Swift's Static Linux SDK (`scripts/build.sh guest`). It depends only on ThresholdKit's `Envelope`. |
| `image/` | The golden image's configuration: `user-data` and `meta-data` (cloud-init), `provision` (the build's steps), and `root/` (files installed as they are). |
| `probe/` | Probe seeds: milestone 1's (`boot/`, `provision/`) and milestone 2's (`m2/`, `open/`). `m2/make-config <folder>` writes a config built from `image/` with socat, curl and sqlite3 added, for `threshold-dev image build --config`. Probe images carry a root shell on vsock port 6999, so they are never task images. `open/make-config <folder>` writes `image/` with the keyboard's routes to running code left open: no `lockdown.json`, and an empty `URLBlocklist`. Its image, `open-routes.raw`, is only for `run --adversary`'s positive control, never for a task. |

## Building the golden image

```bash
scripts/build.sh host
```

```bash
"$(scripts/build.sh host)" image build
```

One command builds the image from scratch:

1. It downloads Debian's pinned cloud image (`debian-13-genericcloud-arm64-20261130-2678`), checks it against the SHA512 in `ImageBuild.swift`, and extracts it to a read-only stock disk. It skips whatever is already there.
2. It builds the guest helper with `scripts/build.sh guest`.
3. It makes a cloud-init seed ISO (`hdiutil makehybrid`, volume `cidata`) from `user-data`, `meta-data`, `provision`, the helper, and `root/` packed as a tar archive. The archive is needed because hdiutil's Joliet names drop the dots from folder names, so `modules-load.d` would arrive as `modules-loadd`.
4. It clones the stock disk, grows the clone to 16 GiB, and boots it with **no network device**, like every room. Packages come through the room's egress proxy over the virtio socket, which allows `deb.debian.org` and nothing else. The provisioning script's output arrives on a named virtio port (`/dev/virtio-ports/threshold.build`) and is printed as it comes.
5. On success the disk becomes `~/Library/Application Support/Threshold/images/golden.raw`, read-only. Beside it: `golden.build.log`, `golden.console.log` and `golden.json`, which records the base image, the helper's and the configuration's SHA-256, Chromium's and the kernel's versions, and every connection the build made.

The golden image is never booted for tasks directly. Each room boots its own APFS clone.

Packages come from Debian's archive at build time (`full-upgrade`, then the install), so two builds can differ in package versions. Each build's log lists every package and version.

## What's in the image, and why

**Packages:** Xvfb, openbox, Chromium, xdotool, scrot, and the Liberation, DejaVu and Noto CJK fonts, without recommended packages.

**Removed:** the stock image's `cloud-init`, `openssh-server`, `unattended-upgrades`, `socat`, `netcat-openbsd`, `curl` and `wget`, and what only they needed. The room has no use for remote login or network tools. cloud-init has done its one job by then, and with it gone no seed attached to a room can reconfigure the image. The provisioning script powers the build off itself, whether it succeeds or fails.

**Services:**

| Unit | What it does |
| --- | --- |
| `xvfb.service` | The display, `:99` at 1280×800×24, with no TCP listener. |
| `openbox.service` | The window manager. |
| `threshold-egress.service` | `threshold-guest egress`: carries 127.0.0.1:1080 across the virtio socket to Threshold's egress proxy (vsock port 6100). It runs as a dynamic user with a read-only system, and may only use IPv4 and vsock sockets. |
| `threshold-home.service` | The browser user's home: a 1 GiB tmpfs on `/home/browser`, seeded at boot from `/usr/local/share/threshold/browser-home`. Every unit that runs as `browser` requires it. |
| `chromium.service` | Chromium, as `browser`, with the egress forwarder as its SOCKS5 proxy. Names resolve on the host. The helper starts it (`threshold-guest browser`) as its own child and relays its DevTools pipe on vsock port 6001. |
| `threshold-guest.service` | The helper on vsock port 6000, as `browser`: the narrow door. On each connection it sends `Ready` once Chromium's window is mapped and focused, then answers `Screenshot` with `Image` (scrot) and `Act` with `ActResult` (xdotool, run with argv, never a shell). The frames are ThresholdKit's `Envelope`. |
| `threshold-lift.socket` | vsock port 6002, for the host only. Each connection starts `threshold-lift@.service`, which runs `threshold-guest lift` as root: it lifts the DevTools lockdown and answers with one line. |

Also:
- `vmw_vsock_virtio_transport` loads at boot.
- systemd-resolved runs no LLMNR or mDNS responder.
- The login prompts on hvc0 and tty1 are masked. The only account, `browser`, is locked.
- journald forwards warnings and errors to hvc0, so the room's console log on the host shows a failed unit. Kernel and boot messages go to tty0, which nobody reads, so without this the console log would be empty.
- cloud-init is gone, so clones boot straight to the room.

**Nothing listens on the guest's network.** There is no network device. On loopback: the egress forwarder (1080) and systemd-resolved's stub. DevTools has no port (below).

**DevTools reaches the host only, and only after the handoff's lift.** Milestone 2's filler drives Chromium through the DevTools Protocol, so the route to it is narrow:

- **No port.** Chromium runs with `--remote-debugging-pipe`, which carries the protocol on its file descriptors 3 and 4. `threshold-guest browser` starts Chromium as its child with those joined to pipes it holds, and relays them on vsock port 6001, one host connection at a time. Each message crosses in an `Envelope` frame of its own type (`devtools`), with the door's 16 MiB cap and the same rule that an unknown type is an error. Chromium exits when its pipe closes, so the helper holds the pipe for Chromium's whole life; when Chromium exits, the helper does too, and systemd restarts both. No page can reach the protocol: with a port, a page could send blind requests to it and the model could read its endpoint off the screen (milestone 2, probe 1).
- **The lockdown.** While the model drives, `/etc/chromium/policies/managed/lockdown.json` sets `DeveloperToolsAvailability` to 2. That closes F12, `ctrl+shift+i` and DevTools itself, and it refuses the pipe's attach as well ("Not allowed").
- **The lift.** Once the provider is sealed, the handoff connects to vsock port 6002. systemd runs `threshold-guest lift` as root, which removes `lockdown.json` and answers `lifted`. Chromium applies the change with no restart, and the attach then works. `vm devtools` found the first attempt allowed 2–3 ms after the answer. Probe 1, which rewrote the file instead, waited about 5 s, so the handoff still retries the attach until it's allowed. Nothing puts the lockdown back: a room ends at its handoff. The policy folder is root's, so neither Chromium nor a file it saves can lift the lockdown, and nothing in the browser can open a vsock socket. The lift and the relay also check that the peer is the host.
- **Always closed:** the `URLBlocklist` in `threshold.json` blocks typed `javascript:` URLs and `chrome://inspect`. Since Chromium 147 a `chrome://` page is blocked only when it's named.

**The browser's home is in memory.** The room's disk is a file on the Mac, and probe 6 of milestone 2 found Chromium's session restore writing a filled form's values to it within 5 s, before any sync. So `/home/browser` is a tmpfs (1 GiB, mode 0700), seeded at boot from the image's copy in `/usr/local/share/threshold/browser-home`, which holds the Chromium profile and the account's dot files. On the disk, `/home/browser` is empty and belongs to root: if the tmpfs were missing, the browser couldn't write its home, and Chromium wouldn't start.

**Chromium's background traffic is off.** The room's only traffic should be the task's own navigation. The probes saw Chromium reach out on its own for component updates, autofill predictions, optimization-guide hints, address-bar suggestions and a network time check, work item 4 found a spell-check dictionary download, and milestone 2's work item 3 found a new tab loading a search engine's start page. These are switched off in three places:

- Flags, in `chromium.service`:
  - `--disable-background-networking`
  - `--disable-component-update`
  - `--disable-domain-reliability`
  - `--disable-sync`
  - `--no-pings`
  - `--component-updater=url-source=http://127.0.0.1:9/`. Chromium 156 registers one component on demand, "Optimization Guide On DeviceModels Manifest", and checks it with update.googleapis.com despite `--disable-component-update` and the `ComponentUpdatesEnabled` policy. Turning off the on-device model and model-execution features didn't stop it. Pointing the updater at a closed loopback port did: the check fails inside the room ("Update error" on chrome://components).
  - features `NetworkTimeServiceQuerying` (the clock check that reached clients2.google.com on port 80), `AutofillServerCommunication`, `OptimizationHints`, `OptimizationHintsFetching` and `OptimizationGuideModelDownloading` (plus `Translate` and `MediaRouter`)
- Managed policy, in `/etc/chromium/policies/managed/threshold.json`:
  - component updates, search suggestions, Safe Browsing, metrics, URL-keyed data collection, the spelling service and Translate are off
  - no network prediction
  - autofill, the password manager, sign-in and sync are off
  - no alternate error pages
  - no on-device model download (`GenAILocalFoundationalModelSettings`)
  - no QUIC (it can't cross a SOCKS5 proxy), no DNS over HTTPS, and no WebRTC UDP outside the proxy
  - no extensions
  - no surveys or feedback
  - typed `javascript:` URLs and `chrome://inspect` are blocked (`URLBlocklist`, above)
  - new tabs open on about:blank (`NewTabPageLocation`). Debian's Chromium makes DuckDuckGo its default search engine, whose new tab page is `https://start.duckduckgo.com/`, so a new tab loaded it from the internet. `shop check --handoff` found it, being the first check to open a tab; `vm door` now opens one and checks that it sends nothing.
  - `AutofillAddressEnabled` and `AutofillCreditCardEnabled` show as deprecated on chrome://policy. They still apply.
  - `lockdown.json`, beside it, holds only `DeveloperToolsAvailability`, until the handoff lifts it (above).
- A seeded profile: `provision` writes `.chromium-profile/Default/Preferences` into the home's seed with one setting, an empty spell-check dictionary list. `SpellcheckEnabled` is off, yet Chromium 156 still downloads its en-US dictionary (`en-US-10-2.bdic`, 452 KB, from redirector.gvt1.com) the first time a page's text field gets focus. `vm door` found it, and the probe image reproduced it with nothing but a Tab into a field. With the empty list there is no download. Debian's `/etc/chromium/master_preferences` can't carry the setting, because `--no-first-run` skips initial preferences.

**Safe Browsing is off.** Its list updates and lookups go to Google in the background. The room is disposable, and it only goes where the task goes.

There's no `--enable-automation`, which would mark the browser as automated to sites. The address bar stays, because Threshold's tool set has no navigate action.

## Build record

**2026-12-03**, `threshold-dev image build`, for milestone 2's work item 3. One policy is new: `NewTabPageLocation`, so a new tab opens on about:blank rather than DuckDuckGo's start page. The base image was already on disk.

| | |
| --- | --- |
| Base | `debian-13-genericcloud-arm64-20261130-2678`, SHA512 `6cd55436…b6fc143e` |
| Chromium | 156.0.8078.114-1~deb13u1 |
| Kernel | 6.12.118+deb13-cloud-arm64 |
| Packages | 173 installed (269 MB fetched), 11 purged and 36 autoremoved, 447 in the final list. `full-upgrade` found nothing to upgrade. |
| Size | 1.7 GB used of the 16 GiB root, 2.6 GB allocated on the Mac |
| Time | 272 s. The build before it, for work item 2 the same day, took 281 s. |
| Egress | 4 connections, all to `deb.debian.org:443`. None refused. |
| SHA-256 | configuration `26ec923b…76455232`, helper `cb7f09c9…cefd7452` (unchanged) |

**Golden rooms:** boots of clones, with no network device. They were ready in 3.24–3.35 s, and once in 4.25 s, straight after a host build.
- `shop check --handoff` passed all 56 checks, four times, with egress only to the shop and the look-alike (2 connections). The filler filled and submitted both layouts, refused the unanswerable form, refused to choose when a second tab was at the shop, and left the look-alike untouched. The attach came 3 ms to 1.05 s after the lift (up to 10 attempts refused).
- `vm door` passed all 48 checks, twice, with egress only to the test page (33 connections). A new tab and 3 s on it made no egress.
- `shop check` passed all 29 checks, with egress only to the shop.
- `vm devtools` passed all 37 checks. The attach came 3 ms after the lift, with none refused; in `shop check --handoff` it has also taken 1.05 s and 1.55 s, so the retry stays.
- There was no egress in 5 idle minutes after Chromium started, and the console printed nothing.
