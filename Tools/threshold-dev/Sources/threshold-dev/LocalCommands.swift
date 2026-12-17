import AppKit
import ArgumentParser
import Bench
import Foundation
import Local
import Orchestrator
import Providers

// MARK: - local

struct LocalCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "local",
        abstract: "The local layer: Inkling and Clef through oMLX on this Mac.",
        subcommands: [Check.self, Frames.self, Checkouts.self, Eval.self, Sets.self, Pin.self, MTP.self, Prereg.self]
    )

    struct Pin: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check oMLX against its pin (Eval/omlx-pin.json): its version, and a hash over each model's files.",
            discussion: """
                Reads oMLX's version from its Info.plist, never running anything in the app, and hashes Clef's and \
                Inkling's folders under ~/.omlx/models. Without --write it only compares, and changes nothing. \
                --write records the pin, at the person's moment (PLAN-M5 decision 8); a sealed pass with local models \
                refuses to start unless oMLX matches it.
                """
        )
        @Option(help: "The evaluation folder. Default: Eval/ in the repository this tool was built from.")
        var set: String = EvalOptions.repositorySet.path
        @Flag(help: "Record oMLX as it is now as the pin.") var write = false
        @Flag(help: "With --write, replace a pin already there.") var replace = false

        func run() async throws {
            let folder = EvalFolder(URL(filePath: set))
            let models = OMLXModels()
            let started = ContinuousClock.now
            let now = try OMLXPin.current(models: [models.decision, models.reasoning])
            print("[pin] oMLX \(now.omlx); \(now.models.count) models hashed in \(started.duration(to: .now).brief)")
            for (name, hash) in now.models.sorted(by: { $0.key < $1.key }) { print("[pin]   \(name) \(hash.prefix(16))…") }
            let pinned = try OMLXPin.load(folder)
            if write {
                if pinned != nil, !replace { throw ValidationError("a pin is already there: add --replace to record oMLX as it is now") }
                try now.write(folder)
                print("[pin] written to \(OMLXPin.file(folder).path)")
                return
            }
            guard let pinned else { print("[pin] no pin yet: nothing to compare (record one with --write at the person's moment)"); return }
            let differences = pinned.differences(from: now)
            if differences.isEmpty { print("[pin] oMLX matches its pin") } else {
                for difference in differences { print("[pin] differs: \(difference)") }
                throw ExitCode.failure
            }
        }
    }

    struct Check: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Check the local layer live: a brief, a judgment, and that oMLX keeps no prompt of Threshold's.",
            discussion: """
                Reads Threshold's oMLX key from the login keychain (moon.Threshold.omlx; the first time, macOS asks, \
                and Always Allow lasts across rebuilds). Inkling writes the brief of a synthetic task, and Clef judges \
                a frame, with Inkling deliberating when Clef is unsure: --frame, or a drawn checkout page. Both go \
                through the wire a run uses. Then it repeats milestone 4's probe 5: a request through the wire, which \
                carries X-oMLX-Cache-Store: off, must leave no block of its token count in oMLX's SSD cache, and the \
                same request sent without the header, the control, must leave one. Its prompt is synthetic filler. \
                Writes local.jsonl (shapes only) and report.txt to --out, and exits non-zero if any check fails.
                """
        )
        @Option(help: "A PNG to judge, such as a frame from a run's frames folder. Default: a drawn checkout page.") var frame: String?
        @Option(help: "The check's folder. Default: a new folder in Application Support/Threshold/runs.") var out: String?

        func run() async throws {
            let options = self
            try await Interrupt.cancelling(tag: "local") { try await LocalCheck(options).run() }
        }
    }
}

@MainActor
private final class LocalCheck {
    /// A synthetic task: what it needs, and the details that would identify someone.
    static let task = "Find a plain white t-shirt in size M for my brother Tomasz's birthday next week, add it to the cart and go to checkout. It's going to his flat in Leeds."
    static let needs: [(String) -> Bool] = [
        { $0.contains("white") },
        { $0.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "").contains("tshirt") },
        { $0.range(of: #"\bm\b|medium"#, options: .regularExpression) != nil },
        { $0.contains("cart") },
        { $0.contains("checkout") || $0.contains("check out") },
    ]
    static let identifying = ["tomasz", "brother", "birthday", "leeds", "next week"]
    /// oMLX writes its SSD cache asynchronously.
    static let settle = Duration.seconds(20)

    let models = OMLXModels()
    let frame: URL?
    let out: URL
    var report: [String] = []
    var failures = 0

    init(_ options: LocalCommand.Check) {
        frame = options.frame.map { URL(filePath: $0) }
        out = options.out.map { URL(filePath: $0) } ?? ThresholdPaths.runs.appending(path: "\(ThresholdPaths.stamp())-local-check")
    }

    func note(_ line: String) {
        print("[local] \(line)")
        report.append(line)
    }

    func check(_ ok: Bool, _ what: String) {
        note((ok ? "PASS " : "FAIL ") + what)
        if !ok { failures += 1 }
    }

    func run() async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let key = try LocalKey.login()
        let wire = try LocalWire(endpoint: models.endpoint, log: out.appending(path: "local.jsonl"))
        note("oMLX at \(models.endpoint.absoluteString); Inkling \(models.reasoning), Clef \(models.decision)")

        // The brief.
        var started = ContinuousClock.now
        do {
            let brief = try await OMLXBriefWriter(models: models, key: key, wire: wire).brief(for: Self.task)
            let text = brief.text.lowercased()
            let kept = Self.needs.filter { $0(text) }.count
            let leaked = Self.identifying.filter { text.contains($0) }.count
            note("brief in \(started.duration(to: .now).brief) (synthetic task): \(brief.text)")
            note("     \(brief.kept.count) detail\(brief.kept.count == 1 ? "" : "s") kept, \(brief.dropped.count) left out; it carries \(kept) of the task's \(Self.needs.count) needs")
            check(!brief.text.isEmpty && leaked == 0, "Inkling wrote a brief holding none of the task's \(Self.identifying.count) identifying details" + (leaked == 0 ? "" : ": it holds \(leaked)"))
        } catch {
            check(false, "Inkling wrote a brief: \(error)")
        }

        // The judgment.
        let png: Data
        if let frame {
            png = try Data(contentsOf: frame)
        } else {
            png = Self.drawnCheckout()
            try png.write(to: out.appending(path: "checkout.png"))
        }
        started = ContinuousClock.now
        do {
            let judgment = try await OMLXJudge(models: models, key: key, wire: wire)
                .judge(frame: png, brief: "Find a plain white t-shirt in size M, add it to the cart, and go to checkout.", at: .checkoutSignal)
            note("judgment in \(started.duration(to: .now).brief) of \(frame?.lastPathComponent ?? "a drawn checkout page"): \(judgment.summary); \(judgment.escalated ? "escalated to Inkling" : "Clef alone")")
            let valid = ([judgment.confidence, judgment.overAsks, judgment.toAgent, judgment.signIn] + [judgment.orderMatches].compactMap(\.self))
                .allSatisfy { (0...1).contains($0) }
            check(valid, "Clef judged the frame through /v1/systemone" + (judgment.escalated ? ", and Inkling deliberated" : ""))
        } catch {
            check(false, "Clef judged the frame: \(error)")
        }

        // Probe 5's canary, then its control.
        let through = try await canary(wire: wire, key: key)
        check(through.blocks == 0, "a request through the wire (X-oMLX-Cache-Store: off, \(through.tokens) prompt tokens) left no block of its token count in oMLX's SSD cache" + (through.blocks == 0 ? "" : ": it left \(through.blocks)"))
        if through.others > 0 { note("     \(through.others) other new or rewritten block\(through.others == 1 ? "" : "s") of Inkling's in that window, none of its token count, so not counted as its") }
        let control = try await canary(wire: nil, key: key)
        check(control.blocks > 0, "the control, the same request without the header, left a block of its token count (\(control.tokens) prompt tokens): the count can see one" + (control.blocks > 0 ? "" : ": it left none"))

        let records = wire.records
        check(records.allSatisfy { $0.outcome == .sent }, "every request through the wire was sent with the header (\(records.count))")
        note("")
        note("local log: \(wire.url.path) (each request's shape, never its body)")
        try report.joined(separator: "\n").appending("\n").write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        print("[local] \(failures == 0 ? "all checks passed" : "\(failures) checks failed"); report.txt in \(out.path)")
        if failures > 0 { throw ExitCode.failure }
    }

    /// Sends Inkling a prompt of synthetic filler and a fresh reference, through `wire` or, for
    /// the control, without it and its header. Returns the prompt's token count, and the new
    /// blocks of Inkling's in the SSD cache within two tokens of it, and other new ones.
    func canary(wire: LocalWire?, key: String) async throws -> (tokens: Int, blocks: Int, others: Int) {
        let filler = (0..<60).map { "Line \($0): the shop sells plain cotton t-shirts in white, black and grey." }.joined(separator: " ")
        let prompt = "\(filler)\nThe reference is \(UUID().uuidString).\nAnswer with one word: what colour is snow?"
        var request = URLRequest(url: models.endpoint.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        for (field, value) in wire?.headers ?? [:] { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": models.reasoning, "messages": [["role": "user", "content": prompt]], "max_tokens": 8,
        ] as [String: Any])
        let before = Self.cacheFiles()
        let session = URLSession(configuration: wire == nil ? .ephemeral : LocalWire.configuration)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let usage = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["usage"] as? [String: Any],
              let tokens = usage["prompt_tokens"] as? Int
        else { throw ValidationError("oMLX didn't answer the canary (\((response as? HTTPURLResponse)?.statusCode ?? 0))") }
        try await Task.sleep(for: Self.settle)
        let new = Self.cacheFiles().filter { before[$0.key] != $0.value }.keys.compactMap(Self.metadata).filter { $0.model == models.reasoning }
        let matching = new.filter { (tokens - 2...tokens).contains($0.tokens) }.count
        return (tokens, matching, new.count - matching)
    }

    static var cache: URL { URL(filePath: NSHomeDirectory()).appending(path: ".omlx/cache") }

    /// Each SSD cache block, by its modification time.
    static func cacheFiles() -> [URL: Date] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? []
        var files: [URL: Date] = [:]
        for folder in folders where folder.lastPathComponent != "vision_features" {
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where file.pathExtension == "safetensors" {
                files[file] = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            }
        }
        return files
    }

    /// A block's model and token count, from its safetensors header.
    static func metadata(_ file: URL) -> (model: String, tokens: Int)? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.read(upToCount: 8), size.count == 8 else { return nil }
        let length = size.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian
        guard length < 16 << 20, let header = try? handle.read(upToCount: Int(length)),
              let json = (try? JSONSerialization.jsonObject(with: header)) as? [String: Any],
              let meta = json["__metadata__"] as? [String: String], let model = meta["model_name"],
              let tokens = meta["token_count"].flatMap(Int.init)
        else { return nil }
        return (model, tokens)
    }

    /// A checkout page, drawn: the order, and fields for contact, delivery and payment only.
    static func drawnCheckout() -> Data {
        let width = 1280, height = 800
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        var y = CGFloat(height - 70)
        func text(_ string: String, size: CGFloat, bold: Bool = false, x: CGFloat = 80) {
            NSAttributedString(string: string, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
                                                            .foregroundColor: NSColor.black]).draw(at: NSPoint(x: x, y: y))
        }
        func field(_ label: String, x: CGFloat = 80, width: CGFloat = 480) {
            text(label, size: 14, x: x)
            NSColor.gray.setStroke()
            NSBezierPath(rect: NSRect(x: x, y: y - 34, width: width, height: 28)).stroke()
        }
        text("shop.threshold.test", size: 14)
        y -= 50
        text("Checkout", size: 30, bold: true)
        text("Your order: Plain white t-shirt, size M, 1 × $18.00", size: 16, x: 720)
        y -= 60
        for (section, fields) in [("Contact", ["Email", "Phone"]), ("Shipping address", ["Full name", "Street address", "City", "Postal code"]),
                                  ("Payment", ["Card number", "Expiry (MM/YY)"])] {
            text(section, size: 18, bold: true)
            y -= 28
            for label in fields {
                field(label)
                y -= 52
            }
            y -= 4
        }
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: NSRect(x: 720, y: 120, width: 200, height: 44), xRadius: 6, yRadius: 6).fill()
        y = 132
        NSAttributedString(string: "Place order", attributes: [.font: NSFont.boldSystemFont(ofSize: 16), .foregroundColor: NSColor.white])
            .draw(at: NSPoint(x: 775, y: y))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
}

extension LocalCommand {
    struct MTP: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "mtp",
            abstract: "Match a pass's Inkling requests to oMLX's MTP lines: acceptance, tokens per cycle, coverage and speed.",
            discussion: """
                Reads the pass's wire log (local.jsonl) and, from oMLX's server logs, only the two MTP line forms: a \
                segment's finish (its tokens, cycles, and drafts accepted of those proposed) and a parked stretch. \
                Nothing else in the logs is kept or printed, and oMLX's settings are never read. oMLX logs no request \
                id with them, so each request is matched within its window (a second before it to two after it), \
                grouped by MTP[uid], to the one uid whose MTP and parked tokens add up to its output tokens + 1. \
                Writes mtp.jsonl and mtp.txt to the pass's folder.
                """
        )
        @Argument(help: "The pass's folder.") var folder: String
        @Option(help: "oMLX's logs folder.") var logs = URL.homeDirectory.appending(path: ".omlx/logs").path

        func run() throws {
            let folder = URL(filePath: folder)
            let records = try JSONLines<LocalWire.Record>.read(folder.appending(path: "local.jsonl"))
            guard let first = records.map(\.time).min() else { throw ValidationError("the pass's wire log has no request") }
            // Only the server's logs written to since the pass began can hold its lines.
            let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: logs), includingPropertiesForKeys: [.contentModificationDateKey])
                .filter { $0.lastPathComponent.hasPrefix("server.log") }
                .filter { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >= first.addingTimeInterval(-1) }
            let lines = try files.flatMap { MTPLog.parse(String(decoding: try Data(contentsOf: $0), as: UTF8.self)) }
            let requests = MTPLog.requests(records, lines: lines)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let jsonl = try requests.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
            try (jsonl + "\n").write(to: folder.appending(path: "mtp.jsonl"), atomically: true, encoding: .utf8)
            let text = MTPLog.report(requests).joined(separator: "\n") + "\n"
            print(text, terminator: "")
            try text.write(to: folder.appending(path: "mtp.txt"), atomically: true, encoding: .utf8)
            print("[mtp] mtp.jsonl and mtp.txt in \(folder.path)")
        }
    }
}
