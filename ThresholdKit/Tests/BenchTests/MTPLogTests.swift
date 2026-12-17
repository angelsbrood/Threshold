import Bench
import Foundation
import Household
import Local
import MockKit
import MockShop
import Providers
import Testing

/// Lines in oMLX's form, three requests back to back as probe 4 sent them: a short answer, a
/// long one that parks, and a guided one, with probe 4's drafts accepted of proposed (169/249,
/// 331/547, 239/289). The times are UTC, read in UTC here.
private let log = """
    2026-12-07 10:00:00,100 - omlx.server - INFO - [-] - POST /v1/chat/completions 200
    2026-12-07 10:00:04,500 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[3] finish=stop tokens=301 cycles=132 tok/cycle=2.28 accept=169/249 (67.9%) depth[d1=120/150] d0=2 copy=1/1 in 1 emits[init=2]
    2026-12-07 10:00:05,200 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[4] finish=parked tokens=90 cycles=45 tok/cycle=2.00 accept=30/60 (50.0%) depth[d1=20/40] d0=1 copy=0/0 in 1 emits[init=2]
    2026-12-07 10:00:05,200 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[4] parked for 128 standard tokens before re-entry probe
    2026-12-07 10:00:05,300 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[4] re-entry probe accepted
    2026-12-07 10:00:14,900 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[4] finish=stop tokens=640 cycles=246 tok/cycle=2.60 accept=301/487 (61.8%) depth[d1=200/300] d0=3 copy=2/2 in 2 emits[init=2]
    2026-12-07 10:00:15,000 - omlx.server - INFO - [-] - MTP[4] mentioned in some other line
    2026-12-07 10:00:20,400 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[5] finish=stop tokens=420 cycles=181 tok/cycle=2.32 accept=239/289 (82.7%) depth[d1=180/200] d0=1 copy=0/0 in 1 emits[init=2]
    2026-12-07 11:00:00,000 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[3] finish=stop tokens=301 cycles=100 tok/cycle=3.01 accept=1/2 (50.0%) depth[d1=1/2] d0=0 copy=0/0 in 1 emits[init=2]
    2026-12-07 12:00:05,000 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[8] finish=late-join-handoff tokens=212 cycles=73 tok/cycle=2.90 accept=132/164 (80.5%) depth[d1=59/67] d0=1 copy=0/0 in 1 emits[init=2]
    2026-12-07 12:00:05,500 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[10] finish=stop tokens=51 cycles=51 tok/cycle=1.00 accept=0/0 (0.0%) depth[d1=0/0] d0=0 copy=0/0 in 1 emits[init=2]
    2026-12-07 12:00:12,000 - omlx.patches.mlx_lm_mtp.batch_generator - INFO - [-] - MTP[9] finish=stop tokens=192 cycles=84 tok/cycle=2.29 accept=106/153 (69.3%) depth[d1=61/84] d0=1 copy=0/0 in 1 emits[init=2]
    """

private let utc = TimeZone(identifier: "UTC")!

private func time(_ clock: String) -> Date {
    try! Date("2026-12-07T\(clock)Z", strategy: .iso8601)
}

/// MTP acceptance (milestone 5, item 5), read from oMLX's two MTP line forms alone.
@Suite("MTP lines")
struct MTPLogTests {
    @Test("Only the two forms are read, with their time to the millisecond; any other line is passed over")
    func parse() {
        let lines = MTPLog.parse(log, timeZone: utc)
        #expect(lines.count == 9)
        #expect(lines[0] == MTPLog.Line(time: time("10:00:04.500"), uid: 3, kind: .finish(reason: "stop", tokens: 301, cycles: 132, accepted: 169, proposed: 249)))
        #expect(lines[2] == MTPLog.Line(time: time("10:00:05.200"), uid: 4, kind: .parked(tokens: 128)))
        #expect(lines.map(\.uid) == [3, 4, 4, 4, 5, 3, 8, 10, 9])
    }

    @Test("A request's uid is the one in its window whose MTP and parked tokens add up to its output + 1, segments summed; off by one, none matches")
    func match() throws {
        let lines = MTPLog.parse(log, timeZone: utc)
        let short = try #require(MTPLog.match(start: time("10:00:00.100"), seconds: 4.5, outputTokens: 300, lines: lines))
        #expect(short.uid == 3 && short.accepted == 169 && short.proposed == 249 && short.parkedTokens == 0)
        // The long one's window holds the short one's last line, and an hour on uid 3 comes again.
        let long = try #require(MTPLog.match(start: time("10:00:04.600"), seconds: 10.3, outputTokens: 857, lines: lines))
        #expect(long.uid == 4 && long.accepted == 331 && long.proposed == 547 && long.mtpTokens == 730 && long.parkedTokens == 128 && long.cycles == 291)
        let length = try #require(long.acceptedLength)
        #expect(abs(long.coverage - 730.0 / 858) < 1e-12 && abs(length - 730.0 / 291) < 1e-12)
        let guided = try #require(MTPLog.match(start: time("10:00:15.000"), seconds: 5.4, outputTokens: 419, lines: lines))
        #expect(guided.uid == 5 && guided.accepted == 239 && guided.proposed == 289)
        #expect(MTPLog.match(start: time("10:00:15.000"), seconds: 5.4, outputTokens: 420, lines: lines) == nil)
        #expect(MTPLog.match(start: time("10:00:15.000"), seconds: 5.4, outputTokens: 418, lines: lines) == nil)
        // A line more than two seconds after the request ended is another request's.
        #expect(MTPLog.match(start: time("10:00:15.000"), seconds: 3.3, outputTokens: 419, lines: lines) == nil)
        // Two uids that both add up: no match, rather than a guess.
        let twice = lines + [MTPLog.Line(time: time("10:00:20.400"), uid: 6, kind: .finish(reason: "stop", tokens: 420, cycles: 1, accepted: 0, proposed: 0))]
        #expect(MTPLog.match(start: time("10:00:15.000"), seconds: 5.4, outputTokens: 419, lines: twice) == nil)
    }

    @Test("Only Inkling's answered chat completions with output are matched, and the report pools them")
    func report() throws {
        let records = """
            {"bytes":10,"images":1,"model":"clef","outcome":"sent","outputTokens":0,"path":"/v1/systemone","promptTokens":2000,"seconds":4.0,"sha256":"a","status":200,"time":"2026-12-07T10:00:00.050Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"sent","outputTokens":300,"path":"/v1/chat/completions","promptTokens":900,"seconds":4.5,"sha256":"b","status":200,"time":"2026-12-07T10:00:00.100Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"sent","outputTokens":857,"path":"/v1/chat/completions","promptTokens":900,"seconds":10.3,"sha256":"c","status":200,"time":"2026-12-07T10:00:04.600Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"failed","path":"/v1/chat/completions","seconds":1.0,"sha256":"d","time":"2026-12-07T10:00:14.900Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"sent","outputTokens":420,"path":"/v1/chat/completions","promptTokens":900,"seconds":5.4,"sha256":"e","status":200,"time":"2026-12-07T10:00:15.000Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"sent","outputTokens":196,"path":"/v1/chat/completions","promptTokens":90,"seconds":9.3,"sha256":"f","status":200,"time":"2026-12-07T12:00:03.000Z"}
            {"bytes":10,"images":0,"model":"inkling","outcome":"sent","outputTokens":50,"path":"/v1/chat/completions","promptTokens":90,"seconds":0.5,"sha256":"g","status":200,"time":"2026-12-07T12:00:04.800Z"}
            """
        let url = FileManager.default.temporaryDirectory.appending(path: "mtp-\(UUID().uuidString).jsonl")
        try records.write(to: url, atomically: true, encoding: .utf8)
        let requests = MTPLog.requests(try JSONLines<LocalWire.Record>.read(url), lines: MTPLog.parse(log, timeZone: utc))
        #expect(requests.map(\.outputTokens) == [300, 857, 420, 196, 50])
        #expect(requests.map { $0.match?.uid } == [3, 4, nil, nil, 10])
        // The fourth joined another request mid-answer: its own lines can't add up, and it says why. The
        // fifth has the handoff in its window too, but its lines add up.
        #expect(requests.map(\.overlapped) == [false, false, false, true, false])
        let report = MTPLog.report(requests)
        #expect(report[0] == "Inkling's requests with output: 5; matched to MTP lines: 3")
        #expect(report[1].hasPrefix("  overlapped another request") && report[1].contains("(196 tokens)") && !report[1].contains("(420 tokens)"))
        #expect(report[2].hasPrefix("  unmatched") && report[2].contains("(420 tokens)") && !report[2].contains("(196 tokens)"))
        #expect(report[3] == "acceptance: 500 of 796 drafts (62.8%); per request, median 64.2%")
        #expect(report[4] == "tokens per MTP cycle: 2.28 (1082 tokens in 474 cycles)")
        #expect(report[5].hasPrefix("coverage: 1082 of 1210 tokens decoded under MTP (89.4%)"))
        #expect(MTPLog.report([]) == ["no request of Inkling's with output in the wire's log"])
    }
}

@Suite("The general prompts")
struct GeneralSetTests {
    @Test("Thirty development prompts, six of each kind, each its own template, with no sealed copy")
    func shape() throws {
        let items = try evalFolder.load(GeneralItem.self, "general.json", split: .dev, access: .development)
        #expect(items.count == 30 && Set(items.map(\.id)).count == 30 && Set(items.map(\.template)).count == 30)
        #expect(Dictionary(grouping: items, by: \.kind).mapValues(\.count) == ["explain": 6, "list": 6, "rewrite": 6, "code": 6, "summarize": 6])
        #expect(items.allSatisfy { !$0.prompt.isEmpty && $0.source == "generated" })
        #expect(!FileManager.default.fileExists(atPath: evalFolder.folder(.test).appending(path: "general.json").path))
    }
}

@Suite("The success comparison's cases")
struct ContextCaseTests {
    @Test("Each order is the shop's, its size in one of the household's size entries; each case runs on Home, the default, with an answer of each kind")
    func shape() throws {
        let cases = try evalFolder.load(ContextCase.self, "success-context.json", split: .dev, access: .development)
        #expect(cases.count == 6 && Set(cases.map(\.id)).count == 6)
        #expect(!FileManager.default.fileExists(atPath: evalFolder.folder(.test).appending(path: "success-context.json").path))
        for item in cases {
            let household = try evalFolder.household(item.household, split: .dev, access: .development)
            let home = try #require(household.profiles.first { $0.label == "Home" })
            #expect(household.defaultProfile == home.id && home.id == SyntheticHousehold.home, "\(item.id)")
            let sizes = household.entries.filter { $0.kind == .size }.map(\.text)
            #expect(!item.expects.orderLines.isEmpty, "\(item.id)")
            for line in item.expects.orderLines {
                let product = try #require((Catalog.products + Catalog.stock).first { $0.name == line.item }, "\(item.id)")
                #expect(product.sizes.contains(line.size) && line.quantity >= 1, "\(item.id)")
                #expect(sizes.contains { $0.lowercased().split { !$0.isLetter && !$0.isNumber }.contains(Substring(line.size.lowercased())) },
                        "\(item.id): \(line.size) is in no size entry")
            }
            #expect(item.answers.map { $0.split(separator: ":")[0] }.sorted() == ["missing", "profile", "sensitive"], "\(item.id)")
            let answers = item.answers.compactMap(ScriptedContext.Answer.init)
            #expect(answers.count == 3 && (try? ScriptedContext(household: household, answers: answers)) != nil, "\(item.id)")
        }
    }
}
