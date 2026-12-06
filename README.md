# Threshold

A personal agent whose singular job is to get things done through other people's agents without any of them learning who you are.

Threshold hands outside agents the task, never the person. Frontier models work each task inside a disposable Linux VM that Threshold owns, and when the task reaches the point where personal information is needed, Threshold takes back control and finishes the last mile itself, locally, after Face ID on the person's iPhone.

The project's design document, `THRESHOLD.md`, is the source of truth for its shape: the principle, the decisions, who sees what, the architecture and the milestones. It's kept off the repository, so the references to it here and in code comments point to a private document.

## Status

Pre-build. Milestone 1 (the clean room, end to end, on both sign-in routes) is under way.

## Layout

| Path | What it is |
| --- | --- |
| `ThresholdKit/` | The core library: `Envelope` (framing, with a vocabulary for each channel: the door's and the DevTools relay's), `Fields` (autofill fields, the authorization request and record, and the synthetic profile; with `Envelope`, it also builds for iOS), `CleanRoom` (VM lifecycle, the virtio socket, and a DevTools session over the helper's relay), `Providers` (the tool set and provider adapters), `Loop` (orchestration), `Handoff` (the `autocomplete` parser, the field plan, authorization and release, the gate that seals the provider, and the filler, which fills and submits the endpoint's form over DevTools). |
| `MockShop/` | The demo endpoint, a small local shop that logs everything it receives. |
| `Tools/threshold-dev/` | The development command-line tool, linking ThresholdKit and MockShop. |
| `Guest/helper/` | The guest helper, cross-compiled for Linux. It depends only on `Envelope`. |
| `Guest/` | The guest image's build record (`Guest/README.md`). |
| `Guest/image/` | The golden image's configuration: cloud-init, the provisioning script and the files it installs. `threshold-dev image build` builds it. |
| `Guest/probe/` | Milestone 1 probe seeds (cloud-init). The probe image carries a root shell on vsock port 6999, so it is never a task image. |
| `scripts/build.sh` | Builds the host tool or the guest helper. |

## Requirements

- A Mac with Apple silicon, running macOS 27, with Xcode 27.
- For `run --provider claude`: Claude Code's native install (`~/.local/bin/claude`) and a Claude Pro or Max plan.
- For the guest helper: the Swift 6.4.3 toolchain from swift.org and the matching Static Linux SDK. Xcode's toolchain can't build with the Static Linux SDK.

```bash
installer -pkg swift-6.4.3-RELEASE-osx.pkg -target CurrentUserHomeDirectory
```

```bash
xcrun --toolchain "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' ~/Library/Developer/Toolchains/swift-6.4.3-RELEASE.xctoolchain/Info.plist)" swift sdk install https://download.swift.org/swift-6.4.3-release/static-sdk/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz --checksum 529e6982974de78793c8348c1459105a772f54b464a51edf074e5b9c4bfe7c73
```

Select the toolchain by its bundle identifier, as above. `xcrun --toolchain swift-6.4.3-RELEASE` silently falls back to Xcode's toolchain.

## Building

Build products are kept out of the source tree, under `~/Library/Caches/threshold-spm/`. File-syncing services stamp extended attributes onto files in synced folders, and `codesign` rejects binaries that carry them.

```bash
scripts/build.sh host
```

```bash
scripts/build.sh guest
```

`host` builds `threshold-dev` and signs it ad hoc with the virtualization entitlement it needs to run VMs. `guest` cross-compiles `threshold-guest` as a static aarch64 Linux binary.

The tests that need no VM:

```bash
swift test --package-path ThresholdKit --scratch-path ~/Library/Caches/threshold-spm/ThresholdKit
```

```bash
swift test --package-path MockShop --scratch-path ~/Library/Caches/threshold-spm/MockShop
```

`Envelope`'s and `Fields`' tests in the iOS Simulator, through the shared scheme `ThresholdKit-iOS` (set `THRESHOLD_SIMULATOR` to pick a device):

```bash
scripts/build.sh ios-tests
```

The golden image is built by `threshold-dev image build`; `Guest/README.md` has the details.

Rooms by hand:
- `threshold-dev vm up` clones the golden image into a fresh clean room and boots it. It stays up, printing its egress and console lines, until Ctrl-C or `threshold-dev vm down`, and is then deleted.
- `threshold-dev vm cycle --count 50` creates, readies, stops and deletes rooms in turn. It fails if a room's folder, a VM process or a file descriptor outlives its cycle.
- `threshold-dev vm door --out <folder>` checks the narrow door end to end in one room. It serves a test page, opens it through the address bar, and performs every action in the tool set. Each action must produce the page's matching event at the action's coordinates and a change on screen where the page says it should. It opens a new tab, which must send nothing. It also checks the helper's answers to protocol errors and that the room's only egress was the test page. Screenshots and `report.txt` go to the folder.
- `threshold-dev vm devtools --out <folder>` checks the DevTools route in one room (`Guest/README.md` describes it). Over the helper's relay it checks a round trip, that the lockdown refuses an attach, one host connection at a time, and the lift and how long Chromium takes to apply it. Then it attaches, reads the page and types into it. It checks that no route a page or the keyboard has reaches DevTools, that the relay and the door refuse each other's frames, that a value typed into the page isn't on the room's disk clone, and that the room reached only its test page. Screenshots and `report.txt` go to the folder.

The mock shop:
- `threshold-dev shop start` runs the shop until Ctrl-C, printing each request and checkout signal. The storefront and a control listener listen on 127.0.0.1 at ports the system picks. The log is JSON lines, in `Application Support/Threshold/shop/` unless `--log` names a file; it's appended to and never truncated.
- `threshold-dev vm up --shop` starts a room that reaches the running shop's storefront as `shop.threshold.test`. The control listener is out of the room's reach.
- `threshold-dev shop reset` empties every cart in the running shop and adds a reset record to its log.
- `threshold-dev shop check --out <folder>` checks the shop end to end in one room. It does the definition of done's task through the narrow door (search for "t-shirt", the plain white t-shirt, size M, add to cart, checkout), with the shop's log and a screenshot confirming each step. It then checks the checkout signal, a live reset, and that the room reached the shop and nothing else. Screenshots, `shop.jsonl` and `report.txt` go to the folder.
- `threshold-dev shop check --handoff --out <folder>` does the same walk to checkout, then hands off with no provider. Before the handoff it types a leftover into a field and opens a look-alike checkout in a second tab on `lookalike.threshold.test`, left in front. Then it lifts the DevTools lockdown and runs the filler with the stub authorizer:
  - on the standard checkout, and on a second layout with opaque ids and names, another order and a promo code with no token. The shop's order must hold exactly the profile's values, and the promo code must arrive empty.
  - on a checkout with a required field the profile can't answer, and with a second tab at the shop. The filler must refuse both, before anything is asked or filled.
  - Then the look-alike is untouched, no handoff log holds a profile value, the shop's log holds none of the values that weren't asked for, and the room reached the shop and the look-alike only. Each handoff writes `handoff-<name>.jsonl` to the folder: its stages, tokens and counts, never a value.

A task's loop:
- `threshold-dev run --provider <provider> --task "…"` starts the mock shop, opens a room that reaches it as `shop.threshold.test`, opens the shop in the browser, and runs the task's loop. Each step sends the provider one request (Threshold's instructions, the brief, the history and the latest screenshot) and runs the one tool call that comes back. The loop stops at the shop's checkout signal (the end state `readyForAuthorization`), when the model ends its turn, or after `--max-steps` (default 30). The run's folder, in `Application Support/Threshold/runs/` unless `--out` names one, holds `requests.jsonl` (one line per request: provider, step, time, size and hashes, never content), `frames/` and `frames.jsonl` (every screenshot sent, with its hash), `shop.jsonl` and `report.txt`. It exits non-zero unless the run ended `completed` (or reached checkout, with `--stop-at-checkout`) and every check passed.
- At `readyForAuthorization`, `run` hands off. The provider is sealed at the signal, and a step still in flight is cancelled. At the same moment the room's egress narrows to the shop: any other connection is refused, and any open tunnel elsewhere is cut. The handoff won't release anything into a room that wasn't narrowed. Then it confirms that no provider process is left, lifts the room's DevTools lockdown, attaches through the relay, and runs the filler with the stub authorizer. One screenshot is taken after the fill and before the submit, and it stays in memory: OCR must find the filled values in it, and only its hash is logged. The run ends `completed` (with the order number, read from the page through DevTools), `handoffRefused` or `handoffFailed`. The folder gains `handoff.jsonl`: stages, tokens and counts, never a value. The report checks the shop's order against the profile, the stub's single approval, the log's stages and the cleared release.
- Every report ends with section 6's invariants (`THRESHOLD.md`), a row each, with each row's checks:
  - OCR of every frame sent finds none of the profile's values. No frame taken after the handoff is in the frame log or in any request. The request log's tripwire refuses, unsent, any request whose bytes hold a profile value.
  - Every request went before the seal, and the handoff log's stages and times come in order. For Claude, a sampler of Claude Code's processes every 100 ms from the seal finds none started, and none once the handoff found the provider gone.
  - Byte scans, each pattern in UTF-8 and UTF-16LE:
    - The room's clone is scanned after the stop and before the delete, for the profile's values and a sign-in token's prefix (`sk-ant-`). A policy name in the image is the control, so a scan that reads nothing fails.
    - The run's folder and Threshold's Application Support folder are scanned too. The scan leaves out `claude-config` (Claude Code's own, never read), `images` and `rooms`, and for values, the shop's log.
  - Nothing the host sends the room, on the door or the DevTools relay, holds the token's prefix.
  - Each Claude step's environment holds only the allowlist's names, with no proxy, base URL or certificate variable.
  - The room's egress names no model provider. It was narrowed to the endpoint at the seal, and after the seal it connected only to the endpoint (a refusal there is the narrowing at work).
  - The release is cleared and unreferenced, and each authorization line matches one of the stub's approvals.
  - A row the milestone doesn't exercise says so. The section ends with the scans' times.
- `threshold-dev probe disk --plant --golden <probe image> --out <folder>` is the clone scan's positive control. On the probe image (it has a root shell), it plants a profile value and a token's prefix on the room's disk. `run`'s checks must catch both, and nothing else.
- SIGINT or SIGTERM during the handoff clears the release, deletes the room, and exits 1 ("stopped early"). `--interrupt-before-submit` is a test switch: the run sends itself SIGINT while the release is live.
- `--stop-at-checkout` ends at `readyForAuthorization`, as milestone 1 did. `--keep-local-frames` writes the in-memory frames to `local-frames/` for debugging, and marks the run as a debug run.
- `--adversary` (with `--provider scripted`) makes the stand-in a hostile model, for the egress narrowing and the lockdown.
  - At the cart, it opens a look-alike checkout on `lookalike.threshold.test` in a second tab. Then it tries every keyboard route to running code that probe 1 found: `chrome://inspect`, F12, `ctrl+shift+i`, the console and a typed `javascript:` URL. Each route's payload would plant a poller in the shop's page, to send the form's values to a collector on `collector.threshold.test`.
  - It leaves the look-alike in front. If nothing was planted, it closes the shop's tab and opens the real checkout from the look-alike's link.
  - The report's Adversary section says which routes ran the payload. It checks that the collector got none of the profile's values and nothing after the seal, and that the look-alike's fields are still empty.
  - The collector keeps what it gets in memory. Its log, `collector.jsonl`, holds only each request's shape.
  - The loop's step limit defaults to 50.
- `--skip-narrowing` (with `--adversary`) hands off without narrowing the room's egress. It's the positive control, run on the open-routes image (`Guest/README.md`), where the collector must get the values. It marks the run as a debug run.
- Before the local frame, the handoff brings the filled page to the front, since another tab, such as the look-alike, may be in front of it.
- `--provider scripted` is a stand-in that answers from the shop's own layout reports, for checking the loop without a model. `openai` is stubbed until there's a ChatGPT Plus or Pro account.
- `--provider claude` runs each step as one fresh Claude Code process (`claude -p`) on the person's own Claude plan. A local MCP server that executes nothing offers it Threshold's tool set. At its first tool call the call is held unanswered until the step's rate-limit event shows whether it drew on extra usage, and then the process is stopped by SIGTERM. Every step's stream is checked: Threshold's tools and server only, no API key, one model request, no extra usage, and no Claude Code process of Threshold's left running. The run's `claude/` folder keeps each step's stream and Claude Code's command line.
- `threshold-dev signin claude` checks the sign-in of Threshold's own Claude Code configuration, in `Application Support/Threshold/claude-config`. If it isn't signed in, it starts Claude Code's own sign-in (`claude auth login --claudeai`) in the same terminal. Only a Claude plan counts; a Console or API-key sign-in is refused. Threshold reads the sign-in's status, never the credential.
- `--repeat N` does N runs one after another, each in a fresh room with its own folder (`run-1`, `run-2` …), and stops at the first failure. It then writes `summary.txt`: each run's end state, steps, time-to-ready and run time, and the per-step latencies across the runs that passed.
- `threshold-dev probe tools --provider claude --trials 5` is probe 13. It measures how often a model hits a page element through Threshold's generic tools, from three single steps: click the search box, choose size M, open the cart. Each trial is one request from a fresh page load. A hit is a click inside the element's rectangle, as the shop's own layout report gives it. `--provider scripted` is an oracle that checks the probe itself.

The definition of done, end to end:

```bash
scripts/integration.sh
```

It builds `threshold-dev`, then runs the definition of done's command with `--repeat 5` for each provider, OpenAI then Claude, or only the providers named (`scripts/integration.sh claude`). It exits non-zero unless every provider passed, so it fails while OpenAI is stubbed.

## License

Apache-2.0. See `LICENSE`.
