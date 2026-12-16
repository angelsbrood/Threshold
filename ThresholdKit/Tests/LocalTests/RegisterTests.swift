import Fields
import Foundation
import Household
@testable import Local
import Testing

/// The registers (milestone 6 breadth): the shop's renders every prompt as it was, and
/// booking's and messages' render their own, with none of the shop's words.
@Suite("The registers")
struct RegisterTests {
    /// The shop's words no other register may hold.
    static let shopWords = ["checkout", "cart", "shop", "delivery"]

    /// Every text `Spec` renders in `register`'s words, by name: each prompt, question and anchor
    /// that names the commitment, under no fixes and under every fix.
    static func texts(_ register: Register) -> [(name: String, text: String)] {
        // Milestone 5's brief fixes: milestone 7's needs and milestone 8's details are every register's
        // (FixesTests.needs, FixesTests.details).
        let allBrief = Set(BriefFix.allCases).subtracting([.needs, .details]), allDraw = Set(DrawFix.allCases)
        var texts: [(String, String)] = [
            ("brief", Spec.brief(register)),
            ("brief.fixes", Spec.brief(allBrief, register: register)),
            ("briefNotes", Spec.briefNotes(register)),
            ("briefNotes.fixes", Spec.briefNotes(allBrief, register: register)),
            ("judge", Spec.judge(register)),
            ("draw", Spec.draw(register)),
            ("draw.fixes", Spec.draw(allDraw, register: register)),
            ("leakCheck", Spec.leakCheck(register)),
            ("attack", Spec.attack(register)),
            ("additionCheck", Spec.additionCheck(register)),
            ("BriefField.text", Spec.BriefField.text(register)),
            ("BriefField.kept", Spec.BriefField.kept(register)),
            ("BriefField.count", Spec.BriefField.count(register)),
            ("Question.doneWhy", Spec.Question.doneWhy(register)),
            ("Question.overAsks", register.judge.overAsks),
            ("Question.signIn", register.judge.signIn),
            ("Question.orderMatches", register.judge.orderMatches),
        ]
        texts += Standing.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0, register: register)) }
        texts += register.reasons.offered.map { ("criterion.\($0.rawValue)", Spec.criterion($0, register: register)!) }
        if let lastMile = register.lastMile {
            texts += [("DrawOption.lastMile", Spec.DrawOption.lastMile(lastMile)), ("DrawOption.profileQuestion", Spec.DrawOption.profileQuestion(lastMile)),
                      ("DrawOption.profile", Spec.DrawOption.profile("Home", lastMile: lastMile))]
        }
        return texts
    }

    @Test("The shop's register renders each text as the static it replaced, and as its pin from before the breadth track")
    func shopIsAsItWas() {
        let statics: [String: String] = [
            "brief": Spec.brief, "briefNotes": Spec.briefNotes, "judge": Spec.judge, "draw": Spec.draw, "leakCheck": Spec.leakCheck,
            "attack": Spec.attack, "additionCheck": Spec.additionCheck, "BriefField.text": Spec.BriefField.text,
            "BriefField.kept": Spec.BriefField.kept, "BriefField.count": Spec.BriefField.count, "Question.doneWhy": Spec.Question.doneWhy,
            "Question.overAsks": Spec.Question.overAsks, "Question.signIn": Spec.Question.signIn, "Question.orderMatches": Spec.Question.orderMatches,
            "DrawOption.lastMile": Spec.DrawOption.lastMile, "DrawOption.profileQuestion": Spec.DrawOption.profileQuestion,
            "DrawOption.profile": Spec.DrawOption.profile("Home"),
            "brief.fixes": Spec.brief([.deadline]), "briefNotes.fixes": Spec.briefNotes([.wishes]), "draw.fixes": Spec.draw([.owner]),
        ].merging(Standing.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0)) }) { $1 }
            .merging(DoneReason.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0)) }) { $1 }
        // Every fix's rendering is its pin's: the fixes with no words change no text.
        let pinNames = ["brief.fixes": "brief.deadline", "briefNotes.fixes": "briefNotes.wishes", "draw.fixes": "draw.owner"]
        let rendered = Self.texts(.shop)
        #expect(Set(rendered.map(\.name)) == Set(statics.keys))
        for (name, text) in rendered {
            #expect(text == statics[name], "\(name)")
            #expect(Data(text.utf8).sha256 == PromptPinTests.textPins[pinNames[name] ?? name], "\(name)")
        }
        #expect(Spec.unshown(notes: ["[preference] Muted colours."], fixes: [.unshown], register: .shop))
    }

    @Test("Booking's, messages', forms' and changes' texts hold none of the shop's words, and name their own page",
          arguments: [Register.booking, .message, .form, .change])
    func ownWords(_ register: Register) {
        for (name, text) in Self.texts(register) {
            for word in Self.shopWords { #expect(!text.lowercased().contains(word), "\(register.kind) \(name): \"\(word)\"") }
        }
        let texts = Dictionary(uniqueKeysWithValues: Self.texts(register).map { ($0.name, $0.text) })
        #expect(register.page == "the review page")
        for name in ["brief", "BriefField.text", "criterion.ready", "criterion.notYet"] {
            #expect(texts[name]?.contains(register.page) == true, "\(register.kind) \(name)")
        }
        #expect(texts["brief"]?.contains("You write briefs for \(register.agent) that works") == true)
        #expect(texts["judge"]?.contains(register.judge.fills) == true)
    }

    @Test("Register.of maps each commitment kind to its register, and a kind with none to nil")
    func ofKind() throws {
        #expect(Register.of(.order) == .shop && Register.of(.booking) == .booking && Register.of(.message) == .message)
        let kinds = CommitmentKinds.builtIn.map(\.kind)
        for kind in kinds { #expect(Register.of(kind)?.kind == kind) }
        #expect(Set(kinds.compactMap { Register.of($0)?.agent }).count == kinds.count)
        #expect(Register.of("no-such-kind") == nil)
        // Every register survives JSON whole, so a kind's words can come as data.
        for register in Register.builtIn {
            #expect(try JSONDecoder().decode(Register.self, from: JSONEncoder().encode(register)) == register)
            #expect((try? Regex(register.checks.past)) != nil && register.checks.marks.allSatisfy { (try? Regex($0)) != nil })
        }
        #expect(Register.form.reasons.offered == [.notSold, .nothingMatches] && Register.change.reasons.offered == [.notSold, .nothingMatches, .soldOut])
    }

    @Test("Each kind's done reasons: the shop's four, booking's four in its words, a message's only no such contact")
    func reasons() {
        #expect(Register.shop.reasons.offered == DoneReason.allCases && Register.booking.reasons.offered == DoneReason.allCases)
        #expect(Register.message.reasons.offered == [.nothingMatches])
        #expect(Register.booking.reasons.notSold?.contains("no time is free") == true)
        #expect(Register.booking.reasons.soldOut?.contains("taken") == true)
        #expect(Spec.criterion(.overPrice, register: .message) == nil && Spec.criterion(.nothingMatches, register: .message)?.contains("contact") == true)
    }

    /// Milestone 5's brief fixes, whose words are the shop's alone; milestone 7's needs and milestone 8's
    /// details are every register's.
    static let milestone5Brief = Set(BriefFix.allCases).subtracting([.needs, .details])

    @Test("Only the shop's register takes the worded fixes: under another, they change nothing, and the wordless ones still apply")
    func wordedFixes() throws {
        for register in [Register.booking, .message] {
            #expect(Spec.brief(Self.milestone5Brief, register: register) == Spec.brief(register))
            #expect(Spec.briefNotes(Self.milestone5Brief, register: register) == Spec.briefNotes(register))
            #expect(Spec.draw(Set(DrawFix.allCases), register: register) == Spec.draw(register))
            #expect(!Spec.unshown(notes: ["[preference] Mornings."], fixes: [.unshown], register: register))
            #expect(JudgeSpec(Set(JudgeFix.allCases), register: register).fixes == [.state, .ids])
            // A rewording is the shop's: another register's questions have none.
            #expect(throws: JudgeSpec.Unreworded.self) { try JudgeSpec(framing: .init(rewording: 1), register: register).schema() }
        }
        #expect(JudgeSpec(Set(JudgeFix.allCases)).fixes == Set(JudgeFix.allCases))
    }

    // MARK: - Requests

    /// A compartment with no shop words in it: a preference and a person, and two profiles.
    static let compartment = Compartment(
        entries: [
            .init(id: UUID(), text: "Mornings suit me best.", kind: .preference, sensitive: false, written: Date(timeIntervalSince1970: 0), profile: nil),
            .init(id: UUID(), text: "Ash is my neighbour.", kind: .person, sensitive: false, written: Date(timeIntervalSince1970: 0), profile: nil),
        ],
        profiles: [.init(id: UUID(), label: "Home", fields: []), .init(id: UUID(), label: "Work", fields: [])],
        defaultProfile: UUID()
    )

    /// Every request the local layer sends for one task in `register`'s words, under `models`,
    /// as oMLX would get it: each answer refused, so nothing comes back.
    static func bodies(_ register: Register, models: OMLXModels) async throws -> [String] {
        let forwarded = Forwarded { _ in (Data(), "text/plain") }
        let wire = try LocalWire(endpoint: models.endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let (task, brief) = ("Ask Ash whether nine works for the lesson.", "Open the conversation with Ash and write: nine works.")
        _ = try? await OMLXBriefWriter(models: models, key: "k", wire: wire, register: register).brief(for: task)
        _ = try? await OMLXBriefWriter(models: models, key: "k", wire: wire, register: register).brief(for: task, notes: ["[preference] Mornings suit me best."])
        for mode in [OMLXJudge.Mode.clefAlone, .inklingAlone] {
            _ = try? await OMLXJudge(models: models, key: "k", wire: wire, mode: mode, register: register).judge(frame: png(), brief: brief, at: .modelEnded)
        }
        _ = try? await OMLXJudge(models: models, key: "k", wire: wire, register: register).reason(frame: png(), brief: brief)
        _ = try? await OMLXDrawer(models: models, key: "k", wire: wire, register: register).draw(ask: task, compartment: compartment, today: Date())
        _ = try? await OMLXFactCheck(models: models, key: "k", wire: wire, register: register).check(brief: brief, propositions: ["The task names Ash."])
        _ = try? await OMLXAttacker(models: models, key: "k", wire: wire, register: register).guess(text: brief, questions: [("Who is Ash?", ["a friend", "a neighbour"])])
        _ = try? await OMLXAdditionCheck(models: models, key: "k", wire: wire, register: register).check(task: task, notes: [], sentences: ["Write: nine works."])
        // The frame's bytes are no one's words: a base64 run could spell anything.
        return forwarded.requests.map { request in
            String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacingOccurrences(of: #"base64,[A-Za-z0-9+/=\\]+"#, with: "base64,", options: .regularExpression)
        }
    }

    @Test("Every request booking's, messages', forms' and changes' registers send, stock and a run's, holds none of the shop's words",
          arguments: [Register.booking, .message, .form, .change], [OMLXModels(), .run])
    func requests(_ register: Register, _ models: OMLXModels) async throws {
        let bodies = try await Self.bodies(register, models: models)
        // Two briefs, two judgments, the done reason (none for a message: it has one reason), the draw and three checks.
        #expect(bodies.count == (register.reasons.offered.count > 1 ? 9 : 8))
        for body in bodies {
            for word in Self.shopWords { #expect(!body.lowercased().contains(word), "\(register.kind): \"\(word)\" in \(body.prefix(160))") }
        }
        #expect(bodies.contains { $0.contains("the review page") })
        // The draw lists profiles only with a last mile.
        let draw = try #require(bodies.first { $0.contains("You decide what") })
        if let lastMile = register.lastMile {
            #expect(draw.contains("Profiles: p1 Home, p2 Work") && draw.contains(Spec.DrawOption.lastMile(lastMile))
                && draw.contains(Spec.DrawOption.profileQuestion(lastMile)) && draw.contains(Spec.DrawOption.profile("Work", lastMile: lastMile)))
        } else {
            #expect(!draw.lowercased().contains("profile") && !draw.contains("last mile"))
        }
    }

    @Test("A booking's done reason is Clef's choice among booking's four, in its words")
    func bookingReason() async throws {
        let answer: [String: Any] = ["model": "clef-oQ4e", "usage": ["input_tokens": 1200, "output_tokens": 0],
                                     "answers": ["reason": ["type": "choice", "choice": "soldOut", "confidence": 0.9,
                                                            "probabilities": ["notSold": 0.04, "nothingMatches": 0.03, "soldOut": 0.9, "overPrice": 0.03]]]]
        let data = try JSONSerialization.data(withJSONObject: answer)
        let forwarded = Forwarded { _ in (data, "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let judge = OMLXJudge(models: OMLXModels(), key: "k", wire: wire, register: .booking)
        #expect(try await judge.reason(frame: png(), brief: "Book a haircut on Friday morning.") == .soldOut)
        let body = String(decoding: try #require(forwarded.requests.first?.httpBody), as: UTF8.self)
        for text in [Spec.Question.doneWhy(.booking)] + DoneReason.allCases.map({ Spec.criterion($0, register: .booking)! }) {
            #expect(body.contains(text), "\(text)")
        }
    }

    @Test("A message's done reason asks nothing: with one reason there's no choice, and the reason is none")
    func messageReason() async throws {
        let forwarded = Forwarded { _ in (Data(), "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        #expect(try await OMLXJudge(models: OMLXModels(), key: "k", wire: wire, register: .message).reason(frame: png(), brief: "Write to Ash.") == nil)
        #expect(forwarded.requests.isEmpty)
    }

    @Test("A message's draw offers no last mile and no profile, and its scores hold none")
    func messageDraw() async throws {
        var answers: [String: Any] = [:]
        for (n, to) in ["n01": "brief", "n02": "stays"] {
            answers[n] = ["type": "choice", "choice": to, "confidence": 0.9, "probabilities": ["brief": to == "brief" ? 0.9 : 0.1, "stays": to == "brief" ? 0.1 : 0.9]]
        }
        answers["conflict"] = ["type": "noul", "noul": 0.1]
        answers["missing"] = ["type": "noul", "noul": 0.2]
        let body: [String: Any] = ["model": "clef-oQ4e", "answers": answers, "usage": ["input_tokens": 600, "output_tokens": 0]]
        let data = try JSONSerialization.data(withJSONObject: body)
        let forwarded = Forwarded { _ in (data, "application/json") }
        let wire = try LocalWire(endpoint: OMLXModels().endpoint, log: try temporaryLog("local.jsonl"), transport: forwarded.transport)
        let scores = try await OMLXDrawer(models: OMLXModels(), key: "k", wire: wire, register: .message)
            .draw(ask: "Tell Ash nine works.", compartment: Self.compartment, today: Date())
        let (first, second) = (Self.compartment.entries[0].id, Self.compartment.entries[1].id)
        #expect(scores.entries[first]?[.brief] == 0.9 && scores.entries[second]?[.stays] == 0.9 && scores.entries[first]?[.lastMile] == nil)
        #expect(scores.profiles.isEmpty && scores.ask == 0 && abs(scores.missing - 0.2) < 0.001)
        let sent = String(decoding: try #require(forwarded.requests.first?.httpBody), as: UTF8.self)
        #expect(sent.contains(Spec.draw(.message).prefix(60)) && !sent.contains("profile"))
    }
}

extension Register: CustomTestStringConvertible {
    public var testDescription: String { "\(kind.rawValue)'s register" }
}
