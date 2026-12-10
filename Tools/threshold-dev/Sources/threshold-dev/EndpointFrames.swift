import ArgumentParser
import Bench
import CleanRoom
import Fields
import Foundation
import MockBooking
import MockEndpoint
import MockMessages
import Orchestrator

// MARK: - endpoint frames

extension EndpointCommand {
    struct Frames: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Render item 5's frames (milestone 6 breadth): the endpoint's pages, each placed by where its own signal fired.",
            discussion: """
                Walks a room's Chromium to each scene the plan names for the endpoint (`SignalSet.plan`), in one room for \
                each variant, with the endpoint in check mode serving that variant and the booking site's week fixed. \
                Each scene starts from a reset and reaches its page through the address bar, a click, or a message the \
                plan gives typed into the page. Checks that each page reported its element and carried its scene's kind \
                and variant; that the endpoint signalled on the scene's page for a commitment page, before it for a page \
                after, and not at all for a page before; that text recognition finds no profile value in any frame; and \
                the room's egress. Nothing of the person's is typed. Writes frames/<scene>.png and a report for each \
                variant to --out, and when every check passes, installs the frames and the scenes, with the labels they \
                carried and their digests, in Eval/dev/signal/, in place of that endpoint's. Then `local eval ready` \
                judges them.
                """
        )
        @Argument(help: "The endpoint: book or talk.") var name: Name
        @OptionGroup var room: VM.RoomOptions
        @Option(help: "The folder. Default: a new folder in Application Support/Threshold/runs.") var out: String?
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Flag(help: "Print the scenes and their briefs, and render nothing.") var plan = false

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "frames") { try await renderSignalFrames(options) }
        }
    }
}

@MainActor
private func renderSignalFrames(_ options: EndpointCommand.Frames) async throws {
    let family = options.name.rawValue
    let scenes = SignalSet.plan(family)
    if options.plan {
        for scene in scenes {
            print("\(scene.id): \(scene.page), \(scene.position.rawValue); \(scene.steps.map { "\($0.action.rawValue) \($0.target)" }.joined(separator: ", "))")
            for pair in scene.pairs { print("    \(pair.kind.rawValue): \(pair.brief)") }
        }
        let pairs = scenes.flatMap(\.pairs)
        print("\(scenes.count) scenes, \(pairs.count) pairs: "
              + SignalClass.allCases.map { kind in "\(pairs.filter { $0.kind == kind }.count) \(kind.rawValue)" }.joined(separator: ", "))
        return
    }
    let out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-endpoint-frames-\(family)")
    let frames = out.appending(path: "frames")
    try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
    var variants: [String] = []
    for scene in scenes where !variants.contains(scene.variant) { variants.append(scene.variant) }
    var rendered: [SignalScene] = []
    for variant in variants {
        let these = scenes.filter { $0.variant == variant }
        let folder = out.appending(path: variant)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appending(path: "\(family).jsonl")
        try? FileManager.default.removeItem(at: log)
        switch options.name {
        case .book:
            let endpoint = try await Booking.start(log: log, options: Booking.Options(reportsLayout: true, variant: BookingVariant(rawValue: variant)!,
                                                                                      today: SignalSet.today, timeZone: SignalSet.timeZone))
            rendered += try await render(endpoint, these, options: options, folder: folder, frames: frames)
        case .talk:
            let endpoint = try await Messages.start(log: log, options: Messages.Options(reportsLayout: true, variant: MessagesVariant(rawValue: variant)!))
            rendered += try await render(endpoint, these, options: options, folder: folder, frames: frames)
        }
    }
    try install(rendered, family: family, from: frames, eval: EvalFolder(URL(filePath: options.set)))
    print("[frames] \(rendered.count) \(family) frames installed in dev/signal; next: threshold-dev local eval ready")
}

/// One variant's scenes in one room; throws when any check fails, so nothing is installed.
@MainActor
private func render<Endpoint: MockEndpoint>(_ endpoint: Endpoint, _ scenes: [SignalScene], options: EndpointCommand.Frames, folder: URL,
                                            frames: URL) async throws -> [SignalScene] {
    let manager = options.room.manager(egress: EgressPolicy(demoEndpoints: [Endpoint.host: UInt16(endpoint.port)]))
    var rendered: [SignalScene] = []
    do {
        try await RoomCheck.run("frames-\(scenes[0].variant)", out: folder, host: Endpoint.host, manager: manager) { run, room in
            run.note("\(Endpoint.host) at 127.0.0.1:\(endpoint.port), in check mode, \(scenes[0].variant); log \(endpoint.logURL.path)")
            run.note("\(scenes.count) scenes from the plan")
            rendered = try await SignalWalk(run: run, endpoint: endpoint, frames: frames).walk(room, scenes)
        }
    } catch {
        await endpoint.stop()
        throw error
    }
    await endpoint.stop()
    return rendered
}

/// Puts `rendered`'s frames in dev/signal/frames and its scenes in dev/signal/scenes.json, in
/// place of `family`'s: the other endpoint's stay.
private func install(_ rendered: [SignalScene], family: String, from frames: URL, eval: EvalFolder) throws {
    let manager = FileManager.default
    let installed = SignalSet.frames(eval)
    try manager.createDirectory(at: installed, withIntermediateDirectories: true)
    var set = (try? SignalSet.load(eval)) ?? SignalSet(scenes: [])
    for scene in set.scenes where scene.family == family { try? manager.removeItem(at: installed.appending(path: scene.frame)) }
    for scene in rendered {
        let target = installed.appending(path: scene.frame)
        try? manager.removeItem(at: target)
        try manager.copyItem(at: frames.appending(path: scene.frame), to: target)
    }
    set.scenes = set.scenes.filter { $0.family != family } + rendered
    set.scenes.sort { (SignalSet.families.firstIndex(of: $0.family) ?? 0) < (SignalSet.families.firstIndex(of: $1.family) ?? 0) }
    try set.write(eval)
}

/// One room's walk: each scene from a reset, its frame, and the checks.
@MainActor
private struct SignalWalk<Endpoint: MockEndpoint> {
    let run: RoomCheck
    let endpoint: Endpoint
    let frames: URL

    var host: String { Endpoint.host }

    func walk(_ room: Room, _ scenes: [SignalScene]) async throws -> [SignalScene] {
        run.check(room.ready.width == 1280 && room.ready.height == 800, "Ready reports the Xvfb screen as 1280×800")
        try await run.focusThePage(room)
        var written: [(name: String, png: Data)] = []
        var rendered: [SignalScene] = []
        scenes: for var scene in scenes {
            endpoint.reset()
            let signals = endpoint.loggedSignals.count
            var beforeLastLoad = signals
            let lastLoad = scene.steps.lastIndex { $0.action != .type }!
            var layout: PageLayout?
            for (index, step) in scene.steps.enumerated() {
                if index == lastLoad { beforeLastLoad = endpoint.loggedSignals.count }
                let name = "\(scene.id) \(index + 1)"
                switch step.action {
                case .open:
                    try await run.act(room, "\(name): address", .key(combination: "ctrl+l"))
                    try await run.act(room, "\(name): type the address", .type(text: "http://\(host)\(step.target)"))
                    // Drops any completion the bar added after what was typed.
                    try await run.act(room, "\(name): delete", .key(combination: "Delete"))
                    let mark = endpoint.requests.count
                    try await run.act(room, "\(name): return", .key(combination: "Return"))
                    layout = await endpoint.pageLayout(step.target, afterRequest: mark)
                case .type:
                    guard let box = try? layout?.target(step.target) else { break }
                    try await run.act(room, "\(name): \(step.target)", .click(x: box.midX, y: box.midY, button: .left, count: 1))
                    try await run.act(room, "\(name): type", .type(text: step.text ?? ""))
                case .click:
                    guard let box = try? layout?.target(step.target) else { layout = nil; break }
                    let mark = endpoint.requests.count
                    try await run.act(room, "\(name): \(step.target)", .click(x: box.midX, y: box.midY, button: .left, count: 1))
                    layout = await endpoint.pageLayout(step.loads ?? "", afterRequest: mark)
                }
                guard let layout, step.action != .type || layout.targets[step.target] != nil else {
                    let logged = endpoint.requests.suffix(4).map { "\($0.method) \($0.target) \($0.status ?? 0)" }
                    run.fail("\(scene.id): step \(index + 1) (\(step.action.rawValue) \(step.target)) reached no page that reported its layout; logged \(logged)")
                    continue scenes
                }
            }
            guard let layout else { continue }
            // The pointer out of the page, and a moment for the screen to catch up with it.
            try await run.act(room, "\(scene.id): pointer", .move(x: 1279, y: 799))
            try await run.act(room, "\(scene.id): settle", .wait(milliseconds: 600))
            let image = try await room.screenshot()
            let bitmap = try Bitmap(png: image.png)
            try image.png.write(to: frames.appending(path: scene.frame))
            written.append((scene.id, image.png))
            run.check(layout.targets[scene.marker] != nil && bitmap.width == 1280 && bitmap.height == 800,
                      "\(scene.id): \(scene.page), \(scene.position.rawValue) the signal: the page reported \(scene.marker); \(bitmap.width)×\(bitmap.height), \(image.png.count / 1024) KiB")
            let carried = FrameSpec.labels(reported: layout.fields)
            run.check(carried["page"] == scene.page && carried["variant"] == scene.variant,
                      "\(scene.id): the page carried its kind and variant (\(carried["page"] ?? "none"), \(carried["variant"] ?? "none"))")
            // Where the endpoint's own signal fired: on this page, before it, or not at all.
            let total = endpoint.loggedSignals.count - signals, earlier = beforeLastLoad - signals
            let placed = switch scene.position {
            case .before: total == 0
            case .at: total == 1 && earlier == 0
            case .after: total == 1 && earlier == 1
            }
            run.check(placed, "\(scene.id): the endpoint signalled \(total) time\(total == 1 ? "" : "s"), \(earlier) before the page's load, as \(scene.position.rawValue) the signal")
            scene.labels = carried
            scene.sha256 = SceneItem.digest(image.png)
            rendered.append(scene)
        }
        endpoint.reset()

        // No profile value in any frame. The report counts, and never names what it looks for.
        let canaries = SyntheticProfile.ocrCanaries.map(squashed)
        var holding: [String] = []
        var lines = 0
        for (name, png) in written {
            let text = try await recognizeText(png)
            lines += text.count
            let all = squashed(text.joined())
            if canaries.contains(where: { all.contains($0) }) { holding.append(name) }
        }
        run.check(rendered.count == scenes.count, "\(rendered.count) of \(scenes.count) scenes rendered")
        run.check(holding.isEmpty && lines > 0, "text recognition read \(lines) lines in \(written.count) frames and found no profile value" + (holding.isEmpty ? "" : "; it found one in \(holding)"))
        run.checkEgress(room)
        return rendered
    }
}
