# Threshold

A personal agent whose singular job is to get things done through other people's agents without any of them learning who you are.

Status: milestone 1 is done for Claude; OpenAI waits for a ChatGPT account. Milestone 2 is done (see `PLAN-M2.md`, kept on disk and never committed, like `PLAN.md`).
This document is the source of truth for the shape of the project. When a decision changes, change it here first.
Last revised: 2026-12-04.

---

## 1. What Threshold is

Threshold uses frontier agents from any provider (Claude, GPT, Gemini, and others) to carry out tasks for a person. The person deals with one surface, their iPhone, and none of the outside agents ever learns anything that identifies them, down to their name.

It works by keeping a strict boundary. Threshold hands outside agents the task, never the person. The agents work inside disposable Linux VMs that Threshold owns, under disposable identities. They carry each task up to the point where personal information is needed, and then Threshold takes back control and finishes the last mile itself: locally, mechanically, and only after Face ID on the person's iPhone.

Orchestration in Threshold is first reduction, then integration. Reduction means breaking the task down and minimizing what each party learns. Integration means putting the results back together and completing the act as the person.

Threshold has three parts:

- **The models:** Inkling 2 Mini and Clef, 4-bit, served on the Mac by oMLX. They start stock, and get designed and adapted once the behavior spec exists.
- **Threshold for macOS:** the headless app holding the agent, its clean rooms (the Linux guest image and helper) and its provider adapters.
- **Threshold for iPhone:** the person's surface, with task input, cards, authorization and the vault.

The link, built from Reach, joins the two apps. A mock endpoint exists for the demo only. The frontier agents Threshold operates aren't part of it; they're what it uses.

## 2. The principle

> Intermediaries get the task. Endpoints get only what fulfilment needs. Only the device ever holds the whole person.

- **Intermediaries** are the agents doing the work: Claude, GPT, Gemini, Muse, Dots, OpenClaw and the like. They need the task, not the person.
- **Endpoints** are the parties that fulfil the task: a shop, a shipper, a booking system, the people being coordinated with. Some of them legitimately need some identity (Amazon needs an address to ship), and they receive only that, only at the last mile, directly from the device.
- **The device** is the person's iPhone, which already holds the whole person natively, together with the person's own Mac running Threshold.

A consequence, and part of the point: an intermediary's business is the profile it builds in the middle, and Threshold leaves the middle nothing to build one from.

## 3. How it works

The core loop, as decided:

1. **Scope.** The person gives Threshold a task. Threshold writes a minimized brief carrying only what the task needs.
2. **Dispatch.** A frontier model works the brief inside a fresh Linux VM. Threshold runs the loop: at each step it sends the provider one request carrying the brief, the history so far and the latest screenshot, then runs the one action that comes back.
3. **Judge.** At every step Threshold decides whether the task is done or ready for the person's authorization. If it's neither, Threshold bounces it back to the agent.
4. **Hand off.** When the task reaches the point where personal information is needed, Threshold stops sending the provider anything. From there on, Threshold drives, using local inference or plain code.
5. **Authorize.** Threshold asks the iPhone for exactly what the step needs. Face ID on the phone releases it to the Mac, in memory only, for that one step.
6. **Complete and hand back.** Threshold finishes the last mile with the person's real details, clears them, and hands the result back to the person as a card.

There's no babysitting: the person never watches the agents work. Trust comes from the gate (nothing that commits the person happens without Face ID) and from the footprint (each card shows who learned what).

## 4. Decisions

All settled as of 2026-12-04.

### Product
- The name is **Threshold**.
- It's a personal privacy agent. Its singular utility is conserving and amplifying the person's privacy while letting them use the capabilities of many more powerful agents.
- Outside agents never need to learn anything personally identifying, down to the person's name.
- Threshold plugs into existing frontier agents and operates them on the person's behalf. It doesn't try to out-plan them: frontier models do the planning and the work, and Threshold owns the boundary.
- **No mirror.** The VM's screen is never shown to the person, on the phone or anywhere else. Threshold just handles it. A recording or log of the clean room may exist as a debugging and demo artifact outside the product.

### Shape
- **Threshold for macOS** is a completely headless app (no Dock icon, no windows) that holds the agent and its VMs.
- **Threshold for iPhone** is the person's only surface: task input, cards, authorization, and the vault.
- **Task input** happens in two ways: typed in the iPhone app, and through an App Intent, so Siri and Shortcuts can hand Threshold a task.

### The clean room
- **The VMs are local and run Linux:** one disposable Linux VM per task, hosted inside Threshold for macOS through Apple's Virtualization framework.
- It has to be a local VM, not a provider-hosted cloud machine. The handoff only works on a machine whose screen Threshold owns.
- **No cloud comparison arm.** The demo uses the local VM only.
- The VM holds only disposable identities. No real account ever logs in while a frontier model can see the screen.
- **The narrow door.** The only channel between Threshold and the VM is a virtio socket. The VM has no network device.
- Threshold runs every provider's loop from the host. Sign-ins never enter the VM, the VM never talks to a provider, and every frame passes through Threshold.
- **Network egress goes through the door too (decided 2026-12-02).** Chromium's only way out is a proxy. A forwarder on the guest's loopback carries it over the virtio socket to Threshold, which resolves names and dials out through the Mac's own connection, so a VPN on the Mac applies. Threshold refuses loopback, private, link-local and the Mac's own addresses, except the demo endpoint.
  - Why: in milestone 1's probes, a VM on Virtualization's NAT could reach every Mac service listening on all interfaces (AirPlay, oMLX, a media server), and a VPN on the Mac (Mullvad) blocked the NAT's traffic outright.
  - What sits behind the proxy, a VPN or a relay, is still open. In Apple's own version this would be Private Relay.
- **Hostile models are in scope (decided 2026-12-03).** A model, or a page it visits, may try to leave code behind that sends the person's details somewhere after the handoff.
  - At the checkout signal, the room's egress narrows to the endpoint. The proxy refuses any connection elsewhere and cuts every open tunnel elsewhere, while tunnels to the endpoint stay open. Nothing is released into a room that wasn't narrowed.
  - While a model drives, Chromium's policy closes the keyboard's routes to running code: DevTools (F12, `ctrl+shift+i`, `chrome://inspect`) and typed `javascript:` URLs.
  - **Cutting open tunnels is what holds, not only refusing new ones (found 2026-12-04).** In milestone 2's positive control, code planted before the handoff sent the filled values over a connection it had opened before the seal. No new connection was made, so only the cut stopped it.
  - Both defences are tested by a scripted adversary. On an image with the routes left open, it plants code by the console and by a typed `javascript:` URL, and the narrowing keeps every value in. With the narrowing off, the values get out.

### Providers
- **No API keys.** Every provider is reached through the person's own consumer sign-in, and usage draws on their subscription.
- **Threshold owns the loop, and providers supply only inference.** Each step is one request that Threshold composes from the brief, the history Threshold keeps and the latest screenshot. The provider answers with one action. Nothing runs between steps, so at the threshold there's nothing to stop: Threshold simply sends no further request.
- **One tool set for every provider.** Neither sign-in route offers a provider's native computer-use tool. So Threshold defines its own actions as function tools (screenshot, mouse move, click, drag, scroll, type, key, wait) and returns screenshots as images. Each adapter carries requests to its provider and back. None translates actions, and nothing else in Threshold knows which provider is working.
- **OpenAI comes first,** through the plan usage that Sign in with ChatGPT offers open-source, locally hosted apps.
  - **Stubbed for now (2026-12-02).** Plan usage needs a ChatGPT Plus or Pro account, and there isn't one yet. Until there is, the OpenAI adapter stays a stub and Claude is proven first.
  - Threshold registers as its own OAuth client. The person signs in on OpenAI's own page and grants plan usage.
  - Requests go to the Responses API with `store: false` and `stream: true`, carrying the whole context each time, so OpenAI holds no conversation state.
  - The grant gives Threshold no access to the person's ChatGPT conversations or other account context.
  - The tokens live in the host Keychain and never enter a VM.
  - Hosted tools, native computer use among them, aren't available on this route.
  - OpenAI asks apps to show when the plan is in use. Threshold for iPhone does this at milestone 3.
- **Claude comes second, and is proven in milestone 1** alongside OpenAI, because it's the less certain route. It uses the unmodified Claude Code binary as a request-scoped inference client, following the pattern of Nous Research's Claude Subscription plugin for Hermes Agent.
  - Each step starts a fresh `claude -p` on the Mac. It runs with built-in tools off, an empty configuration, Threshold's own system prompt, no session saved, and only Threshold's MCP server, which advertises the tool set and executes nothing.
  - When the model calls a tool, the call arrives at Threshold's server, and Threshold ends the process. Claude Code documents that on SIGTERM it sends no new model request, so one step is one request.
  - Before it does, Threshold holds the call unanswered until the step's rate-limit event arrives, for a second at most. That event is the only place Claude Code says whether the step drew on extra usage, and it can come just after the call. While the call is held, Claude Code is waiting on it and sends nothing. A step that draws on extra usage stops the task.
  - The person signs in to Claude Code through Anthropic's own flow. Threshold never collects, stores or relays the token, and nothing sits in the request path. Hermes's loopback relay doesn't come over.
  - Anthropic tolerates this route rather than designing for it. It cut third-party use of subscriptions in April 2026 and restored it in May. Build it expecting change.
  - **The request (settled 2026-12-02 by the milestone 1 probes).** Each step's input is one documented stream-json user message: the brief and the history as text, then the latest screenshot as a PNG image. Threshold's instructions go as the system prompt. Beyond those, Claude Code 2.1.334 adds five built-in plugins even with an empty configuration, a per-process messaging socket removed on exit, an auto-memory path, and a list of built-in subagents it can't use without the Agent tool. With nonessential traffic off, its analytics and telemetry don't load. Every step's init event is checked before its reply is used: Threshold's eight tools and server only, and no API key.
  - **It runs as the person's own macOS user (decided 2026-12-02), to be revisited at milestone 3.** A dedicated unprivileged user would take an administrator to create, and would need its own Claude Code sign-in held in a login Keychain that stays locked without a session. Meanwhile the step already runs with built-in tools off, an allowlisted environment, an empty working directory, and a tool server that executes nothing.
- **Other providers** (Gemini and the rest) follow at milestone 5. Each one's sign-in route is checked before its adapter is built.
- **Personal use only.** Threshold runs on the person's own Mac with their own accounts. Neither route allows a hosted or multi-user Threshold: OpenAI sends paid and remotely hosted apps through a separate interest form, and Anthropic doesn't let developers offer Claude login in their own products.
- **The provider knows the account.** A signed-in request is tied to the person's account, so this is the one place the principle can't hold in the demo, and the demo names it as a known limit. In Apple's product the fix is a provider relationship Apple brokers. Siri's ChatGPT extension already works without an account, and OpenAI receives no information tied to the person's Apple Account.
- References: [Sign in with ChatGPT, plan usage for open-source apps](https://developers.openai.com/siwc/token-sharing-open-source) and its [preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations); Anthropic's [legal and compliance terms for Claude Code](https://code.claude.com/docs/en/legal-and-compliance) and [Agent SDK use with a Claude plan](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan); Claude Code's [non-interactive mode](https://code.claude.com/docs/en/headless); Hermes's [Claude Subscription plugin](https://hermes-agent.nousresearch.com/marketplace/claude-subscription-directsdk).

### The handoff and the last mile
- Frontier models may see screenshots of everything the contracted work requires, as long as no personal information has been entered yet.
- At the threshold, Threshold takes control and does the privacy-sensitive part with local inference or mechanically, for example by filling form fields through Chromium's DevTools Protocol using the page's standard autocomplete tokens. Frames from that point on never leave the Mac.
- The handoff is one-way. Once personal information is on the screen, the frontier model doesn't see that screen again unless the state has been cleared first.
- Authorization is Face ID on the iPhone, where both the data and the person are.
- Released details go from the iPhone to the Mac for one step, in memory only, and are never stored.
- **The vault's data source is stubbed for now.** Whether demo data is a synthetic identity or real phone data (the Contacts "Me" card, an Apple Pay token) will be decided at the iPhone milestone.
- **How the handoff works (milestone 2, decided 2026-12-03):**
  - **The threshold is the endpoint's own checkout signal**, never the model's report. The provider is sealed in the signal's own handler, and a step still in flight is cancelled. Threshold confirms the provider's processes are gone before anything is released.
  - **The filler is plain code.** It fills only the top-level page whose origin is the endpoint that signalled, by the form's autocomplete tokens and never by layout.
    - It refuses before it asks. A form it can't submit, or a required field the profile can't answer, never reaches authorization.
    - A value that reads back differently stops the submit. Nothing is corrected and retried.
    - It never falls back to the model.
  - **DevTools reaches Chromium only through the narrow door.** Chromium runs with `--remote-debugging-pipe`, and the guest helper joins the pipe to the virtio socket, so no port exists. While a model drives, a policy locks DevTools. A root helper lifts the lock at the seal.
  - **Chromium's own autofill stays off,** and the browser's home is a tmpfs. Session restore would otherwise write filled values to the VM's disk within seconds.
  - **One frame is taken after the fill, in memory only.** It's the positive control for the frame checks: text recognition must find the filled values in it. Post-handoff frames are never written, unless a debug switch says so, and then only with the synthetic profile.
  - **Until milestone 3,** a stub stands in for Face ID, behind the same seam the phone will use, and the values come from a synthetic profile.

### The local layer
- Inkling 2 Mini writes the briefs and Clef makes the judgments. Both run as 4-bit quants through oMLX, in parallel, using about half of a 64 GB Mac's memory.
- **The local layer is built on DecisionFoundationModels**, using its cascade of a reasoning model and a decision model running in parallel.
- The models are called through the Foundation Models framework API via OMLXFoundationModels.
- Threshold calls its models on the same Mac. oMLX serves them on loopback only, and no model traffic crosses the link.
- The models get adapted (LoRA in MLX) once the behavior spec exists. Whether Inkling 2 Mini trains under MLX's LoRA tooling is still an open question.

### The link (from Reach)
- Reach's functionality is built directly into Threshold, rather than carried as a vendored dependency: the wire, the transport, the identity and the device ceremony.
- The link's job is the connection between the iPhone and the Mac: pairing, identity, an encrypted channel and reachability away from home. It carries tasks, cards, authorization requests and released details. It carries no inference.
- There's no Keeper and no separate daemon. Keeper's ceremony client and packet-tunnel extension fold into Threshold for iPhone, and reachd's identity and mesh roles fold into Threshold for macOS.
- Away-from-home reachability stays: the WireGuard mesh, with roaming re-attachment.
- A paid Apple Developer Program team exists, so the WireGuard tunnel is embedded in Threshold for iPhone through the Network Extensions capability. Reach couldn't do this on a personal team.

### Language
- Everything Threshold builds is Swift: both apps, the guest helper (cross-compiled for Linux with Swift's static Linux SDK), the mock endpoint and the dev tools. There's no Python.
- System tools in the guest (Xvfb, a window manager, Chromium, xdotool) are called, not rewritten.

### Repository
- `angelsbrood/Threshold`, public, Apache-2.0.
- `THRESHOLD.md` (this file) lives in the repo. `PLAN.md` and any `TASK` documents stay on disk and are never committed.

## 5. The remit (proposed, not yet confirmed)

These came out of the design conversation but haven't been confirmed. Treat them as working assumptions, and don't build anything that depends on them without confirming first.

1. **Hold the whole person locally.** Identity, contacts, addresses, payment and history stay on the iPhone. Threshold requests each item just in time. The Mac keeps it in memory only and clears it when the task ends.
2. **Reduce every brief.** Facts the task needs that don't identify the person go out. Identifying facts that fulfilment needs wait for the last mile. Everything else never leaves. Each relationship gets a disposable identity.
3. **Outside agents draft; the device signs.** Paying, signing, shipping and sending as the person all happen on the device after Face ID. Agents hand back something ready to complete (a filled cart, a draft, a held slot), never the completed act.
4. **Clean what comes back.** Results lose their tracking links, affiliate tags and call-home identifiers before integration.
5. **Watch what parties could combine.** A disclosure ledger records what each party has learned, so that no two parties can piece the person together. Disposable identities rotate on that basis.
6. **Declare the agent, withhold the person.** Threshold protects the person from intermediaries without deceiving endpoints. It never disguises itself as a person or as an ordinary browser.
7. **Show the person the footprint.** Each card shows a task and who learned what, rather than its steps.

The four states Threshold judges every result as (proposed; the first three restate the core loop in section 3):

1. **Done:** integrate the result and hand it back.
2. **Ready for authorization:** bring it to the person.
3. **Not yet:** bounce it back with a sharper brief.
4. **Asking for more than the brief allows:** grant it within policy, reroute it, or bring it to the person. A request that comes from page content rather than from the task is suspect by default.

## 6. Who sees what

This is the boundary in one table. Every row is a design target, and the milestones turn it into tests.

| Item | iPhone | Threshold for macOS | Linux VM | Model provider | Endpoint |
| --- | --- | --- | --- | --- | --- |
| Person's identity (name, contacts, addresses) | Holds it | Memory only, for one step, then cleared | Only after the handoff | Never | Only what fulfilment needs |
| Payment details | Holds them | Memory only, for one step, then cleared | Only after the handoff | Never | Only what fulfilment needs |
| The full task, as the person stated it | Yes | Yes | No | No | No |
| Minimized brief | — | Writes it | — | Yes | No |
| Screenshots before the handoff | — | Relays them | Produces them | Yes | — |
| Screenshots after the handoff | — | Local only | Produces them | Never | — |
| Provider sign-ins | No | Host Keychain (OpenAI); Claude Code's own store (Claude) | Never | Issues them, and so knows the account | — |
| Disposable identities | — | Issues them | Uses them | As the task needs | As the task needs |

### Invariants

Since milestone 2, every run's report checks each of these, and each check has a positive control that shows it can fail (decided 2026-12-03). Two can't be exercised yet. Face ID is checked through the stub's authorization record until milestone 3, and milestone 2 has no real accounts.

- No frame containing a released personal value is ever sent to a provider.
- After the handoff, Threshold sends the provider no further request for that VM unless the state has been cleared first.
- Providers receive only requests Threshold composed, one per step. No Claude Code process outlives its step.
- Provider sign-ins never enter a VM.
- Threshold never collects, stores or relays a Claude sign-in token, and nothing sits between Claude Code and Anthropic.
- The VM never contacts a model provider. All provider traffic originates from Threshold for macOS.
- Released personal values never touch disk on the Mac and are cleared when the step ends.
- Every release of personal information is preceded by Face ID on the iPhone.
- No real account logs in inside the VM while a frontier model can see the screen.
- Each task's VM is destroyed when the task ends, along with its disk clone.
- The VM has no network device. Its only way out is Threshold's egress proxy, which refuses loopback, private, link-local and the Mac's own addresses except the demo endpoint. oMLX binds to loopback only, and the link listener requires mutual TLS.
- From the handoff on, the VM reaches only the endpoint.

## 7. Architecture

```
 iPhone: Threshold               Mac: Threshold (headless)                 Linux VM (one per task)
 ┌──────────────────────┐        ┌──────────────────────────────────┐      ┌─────────────────────────┐
 │ task input           │        │ orchestrator (lifecycle, loop)   │      │ guest helper            │
 │  · typed             │  link  │ local layer                      │      │  · actions, screenshots │
 │  · App Intent        │◄──────►│  · DecisionFoundationModels      │      │  · CDP relay            │
 │ cards · footprint    │ QUIC + │  · Inkling 2 Mini, Clef (oMLX)   │ vsock│ Xvfb · window manager   │
 │ Face ID · vault      │ mTLS,  │ clean-room manager               │◄────►│ Chromium · xdotool      │
 │ ceremony client      │ LAN or │ provider adapters (sign-in)      │      │ disposable identity     │
 │ WireGuard tunnel     │ mesh   │  · OpenAI, then Claude           │      └──────┬──────────────────┘
 └──────────────────────┘        │ threshold filler · ledger        │            │ egress proxy (vsock, out via the Mac)
                                 │ vault client (memory only)       │            ▼
                                 │ identity · CA · mesh (Reach)     │      mock shop on the host
                                 └──────────────────────────────────┘      (logs all it receives)
```

### Components

**Threshold for macOS (headless)**
- **Orchestrator.** Owns each task's lifecycle (scope, dispatch, judge, hand off, authorize, complete, hand back) and its loop. It keeps the history and composes every provider request.
- **Local layer.** DecisionFoundationModels' cascade, with Inkling 2 Mini writing briefs and Clef making the state judgments. Served by oMLX on loopback on the same Mac, and called through the Foundation Models API via OMLXFoundationModels.
- **Provider adapters.** Each carries one composed request to its provider, on the person's own sign-in, and returns one action.
  - OpenAI first: the Responses API under the person's Sign in with ChatGPT grant.
  - Then Claude: a request-scoped `claude -p`, offered the tool set over MCP by a server that executes nothing, and ended as soon as the model calls a tool.
- **The tool set.** Threshold's own actions, defined once as function tools and offered to every provider: screenshot, mouse move, click, drag, scroll, type, key and wait. Screenshots go back as images.
- **Clean-room manager.** Clones a golden Linux image per task (an APFS clone), boots it through Virtualization with no display device, attaches the virtio socket, and destroys the VM and its clone afterwards.
- **Threshold filler.** Takes over at the handoff and fills fields through the DevTools Protocol by autocomplete token, withholding or redacting frames from then on.
- **Disclosure ledger.** Records what each party has learned (part of the proposed remit).
- **Vault client.** Requests details from the iPhone, holds them in memory for one step, then clears them.
- **Identity and mesh (from Reach).** Cluster CA, device certificates, the device ceremony, the WireGuard mesh host, and declared candidate addresses.

**Threshold for iPhone**
- Task input, typed or through an App Intent.
- Cards showing state and footprint.
- Face ID authorization.
- The vault (data source stubbed).
- The ceremony client and the embedded WireGuard tunnel (from Keeper).

**Guest (Linux, ARM64)**
- Xvfb virtual display, a lightweight window manager, Chromium and xdotool.
- A guest helper, in Swift (built with the static Linux SDK), that executes actions, takes screenshots, and proxies the DevTools Protocol over the virtio socket. The guest has no network device: a forwarder on its loopback carries Chromium's proxy traffic over the virtio socket.

**Endpoint (demo)**
- A mock shop, in Swift, that Threshold's demo controls, which logs exactly what it received. Built in milestone 1. Milestone 2 adds a second checkout layout for its checks, and a collector that stands in for an attacker's sink in the hostile-model check.

## 8. Bringing Reach in

Reach is at `angelsbrood/Reach` (Apache-2.0). Read it at the revision being ported (Reach's own rule R2).

**What comes in**
- `ReachWire`: the envelope (`[u32 length][u8 frameType][JSON]`, 16 MiB cap, unknown frame types are errors) and frame reassembly.
- `ReachTransport`: QUIC with mutual TLS; verification pins the chain, not the name; and the rulings recorded in `docs/spikes.md`, such as accepting QUIC through `newConnectionGroupHandler` and role-correct SSL policies.
- `ReachIdentity`: the cluster CA, the Secure Enclave device key, the X25519 mesh key kept in the Keychain, and identity materialization.
- **The device ceremony (version 2).** A QR with a one-time token, then `EnrollBegin` → `EnrollChallenge` → `EnrollCertRequest` (one proof-of-possession signature binding the device key and the mesh key) → `EnrollGrant` → `EnrollComplete` → `EnrollConfirmed`.
- **The mesh.** The WireGuard host, `HelloAck` declaring every address the Mac answers on, and the client racing those candidates on path change, so an on-mesh session survives roaming.
- **Session residency and re-attach**, where tasks need a stream to outlive a path change.

**What's dropped**
- The MLX filling and slot host. Models come from oMLX on the same Mac, reached through OMLXFoundationModels, so nothing about inference crosses the link.
- The Foundation Models provider role (`ReachLanguageModel`), since the iPhone is a surface, not a model client.
- The app ceremony and grant sheet (`GrantSubscribe` / `GrantEvent` / `GrantRule`, `AppEnroll*`). With one app on each side, a single device pairing is enough.
- Keeper as a separate app, and reachd as a separate daemon.

**What changes**
- The frame vocabulary. Threshold needs its own band for tasks, card updates, authorization requests and releases. It's to be designed at milestone 3, using the envelope's band convention.
- The iPhone tunnel becomes embedded (Network Extensions, paid team) rather than handled by the official WireGuard app.
- WireGuardKit stays a third-party dependency under MIT, with its SPDX headers kept, as in Reach.

## 9. Demo and evaluation

**Scenarios**
- Watching for the right price.
- Sourcing a specific piece of clothing in a specific size.
- Coordinating several parties.

**Baselines**
- The stock local models.
- A large model prompted with the same behavior spec.

**Measures (proposed)**

| Measure | How it's read |
| --- | --- |
| Task success | Minimized brief against full brief, per scenario |
| Disclosure | Personal information that left the device, from the endpoint's log |
| Model provider's view | Every frame sent, checked for personal information |
| Network origin | Where the agent's traffic appeared to come from |
| Judgment latency | Time for each brief and each state call by the local models |

**Later (proposed):** a local computer-use model, so no frame leaves the house at all.

## 10. Milestones

1. **The clean room, end to end, on both sign-in routes.** A cloned Linux VM boots headless. The guest helper returns screenshots over the virtio socket. The OpenAI adapter, on the person's own ChatGPT plan through Sign in with ChatGPT, drives Chromium through Threshold's tool set to put an item in the mock shop's cart, and stops at checkout. Then the Claude adapter, on the person's own Claude plan through request-scoped Claude Code, does the same task with the same tool set. No personal information is involved, and no API key exists anywhere. While the OpenAI adapter is stubbed (section 4), Claude goes first.
2. **The handoff.** At checkout Threshold takes control, fills the form through the DevTools Protocol by autocomplete token using test details, and withholds those frames. The invariants in section 6 become tests.
   - **Status (2026-12-04): done.** The definition of done's command completes five runs in a row with the stand-in, and five in a row with Claude, through the handoff, with every invariant's check passing.
   - A scripted hostile model gets nothing out. That holds with the keyboard's routes closed, and with them open and the narrowing on; with both defences off, the values get out (section 4).
3. **The link and the iPhone app.** Reach's wire, identity, ceremony and mesh come into Threshold. The iPhone app gets typed input, the App Intent, cards, Face ID and the vault (data source decided here). The frame vocabulary is designed here.
4. **The local layer.** The DecisionFoundationModels cascade with Inkling 2 Mini and Clef through oMLX. Then the behavior spec, the data and LoRA adaptation, measured against the baselines.
5. **More providers and the evaluations.** Gemini and others, once each one's sign-in route is checked. Then the measures table across the scenarios.

## 11. Open questions

- Do minimized briefs keep tasks succeeding about as often as full ones?
- Can a task identify the person by itself, through a specific item, size and delivery city?
- For tasks that need identity throughout, what is the minimum each party needs, and when?
- Does Inkling 2 Mini train and fuse under MLX's LoRA tooling? A ten-step run settles it.
- **The vault's data source:** a synthetic identity, or real phone data (the Contacts "Me" card, an Apple Pay sandbox token)? To be decided at milestone 3.
- **The Mac's end of the mesh:** carry over Reach's `wg-quick` host, with its one visible `sudo`, or move to an embedded tunnel now that a paid team exists? To be decided at milestone 3.
- **Where the pairing QR appears on a headless Mac:** a command (as with `reachd pair`) or a transient window? To be decided at milestone 3.
- **The frame vocabulary** for tasks, cards, authorization and release. To be designed at milestone 3.
- **What sits behind the egress proxy:** the Mac's own connection for now; a VPN or a relay, and when.
- **Generic tools:** do frontier models drive the clean room as well through Threshold's tool set as through their native computer-use tools? Neither sign-in route offers the native ones. Milestone 1 measures it for both OpenAI and Claude.
- **If a sign-in route closes or changes:** OpenAI's plan usage is a preview, and Anthropic's stance has moved during 2026. What Threshold does then.
- **Whether the remit in section 5** stands as written.

## 12. Prior art

Every piece has precedent. Threshold's contribution is the composition, and that's the design.

| Work | What it does | What Threshold takes |
| --- | --- | --- |
| [AirGapAgent](https://arxiv.org/abs/2405.05175) (CCS 2024) | Restricts an agent to the data a task needs, through a trusted local minimizer | The reduction step, and escalation when a party legitimately needs more |
| [1Password for Claude](https://support.1password.com/1password-claude-security/) | Fills logins without the model seeing them; approval per request; memory only, cleared after the task | The one-way handoff and memory-only release, extended from logins to all identity |
| [CAPED](https://arxiv.org/html/2606.12666) | Local, task-driven masking of screenshots for mobile GUI agents, with typed placeholders | Redacting frames before they leave; the WebPII benchmark for evaluation |
| [Visa Intelligent Commerce](https://developer.visa.com/use-cases/visa-intelligent-commerce-for-agents) | Tokenized credentials bound to an agent | The contrast: in Threshold, payment authority stays on the device |
| [Small Language Models are the Future of Agentic AI](https://arxiv.org/html/2506.02153v1) (NVIDIA Research) | Argues that narrow, repeated agent calls suit small models | Why the local models handle briefs and judgments, not planning |
| Hide My Email, Apple Pay, Private Relay, Private Access Tokens | Disposable addresses, tokens in place of card numbers, split knowledge, anonymous attestation | The lineage Threshold extends to agents |
| [Sign in with ChatGPT, plan usage](https://developers.openai.com/siwc/token-sharing-open-source) | Lets open-source, locally hosted apps spend the person's ChatGPT plan on Responses API requests, without account context | The OpenAI adapter's sign-in, and the shape of a provider relationship Apple could broker |
| [Hermes Agent's Claude Subscription plugin](https://hermes-agent.nousresearch.com/marketplace/claude-subscription-directsdk) | Uses the unmodified Claude Code binary as a request-scoped model client, while Hermes keeps the loop and the tools | The Claude adapter's pattern, without its relay |

None of them is the person's own broker operating several providers' agents in VMs the person owns, under disposable identities, finishing every identity step on the device, with the phone as the single surface.

## 13. Lineage

- **Field (2024):** a human director steering an agentic ensemble.
- **Threshold, first concept:** an exploration of Field's stack interface, focused on gathering media. Local models would infer meaning from personal media and pass context to a cloud model that never sees the source material. The name now returns to that idea.
- **Threshold, platform design (2026):** card-stack composition, an escalation protocol, and a direction harness with a warrant mechanism.
- **Circuit / Cascade SDK:** an orchestrator that spins up agents and sub-agents in dialogue with a director.
- **Reach:** the link, now built into Threshold.
- **DecisionFoundationModels:** the parallel reasoning-and-decision cascade the local layer is built on.
- **OMLXFoundationModels:** the Foundation Models framework over oMLX-served models.
- **mlx-swift-lm contributions:** MTP speculative decoding and cache-safety work in Apple's repo.

## 14. Where it would live in Apple's product

Threshold is a working demonstration of a seat only Apple can fill. On iOS there's no API for a third-party app to invoke another app's intents, so cross-app action routes through Siri and Shortcuts, by design. Siri's reported Extensions system, which internal fine print reportedly describes as allowing "agents from installed apps to work with Siri", is where a boundary like Threshold's would sit in the product. That is between the person and every agent, using Apple's existing privacy primitives and the fact that the iPhone already holds the whole person.

## 15. Glossary

- **Brief:** the minimized task description an outside agent receives.
- **Clean room:** the disposable Linux VM an outside agent works in.
- **Narrow door:** the virtio socket, the only channel between Threshold and a clean room.
- **Threshold (the moment):** the point in a task where personal information is needed. The handoff happens here.
- **Handoff:** control passing, one way, from the frontier model to Threshold.
- **Last mile:** everything after the handoff that commits the person, such as paying, signing, shipping or sending.
- **Intermediary:** an agent doing the work. It gets the task, never the person.
- **Endpoint:** a party that fulfils the task. It gets only what fulfilment needs.
- **Disposable identity:** a per-relationship identity, such as a relay address or a throwaway account, used inside the clean room.
- **Footprint:** what each party learned in a task, as shown on its card.
- **Disclosure ledger:** the running record behind the footprint (proposed).
- **Tool set:** Threshold's own actions, offered to every provider as function tools.
- **Plan usage:** Sign in with ChatGPT's permission for an app to spend the person's ChatGPT plan on API requests.
- **Request-scoped client:** a provider's own binary started for one request and ended when it answers. This is how the Claude adapter works.
