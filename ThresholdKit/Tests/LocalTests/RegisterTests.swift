import Fields
import Foundation
import Household
@testable import Local
import Testing

/// The one general register (milestone 9, A5 part 3): every site's words, its fields the site's
/// own, with no shop's words but the ready line's one example, and no kind.
@Suite("The register")
struct RegisterTests {
    /// The shop's words no prompt may hold: "checkout" only as the ready line's example.
    static let shopWords = ["cart", "basket", "shop", "delivery", "deliver"]

    /// A text with a shop's word in it, the ready line's example left out.
    static func shopWord(_ text: String) -> String? {
        let text = text.lowercased().replacingOccurrences(of: "such as a checkout", with: "")
        return (shopWords + ["checkout"]).first { text.contains($0) }
    }

    /// The registers a run speaks in: no site known, a site asking for a name, email and phone,
    /// one asking for payment and an address, one asking for nothing personal, and one with no
    /// review page, where a task only finds something out.
    static let registers: [Register] = [
        .general, .general(asked: [.email, .name, .tel], commits: true), .general(asked: [.ccNumber, .postalCode, .streetAddress], commits: true), .general(asked: [], commits: true),
        .general(asked: [], commits: false),
    ]

    /// Every text `Spec` renders in `register`'s words, by name: each prompt, question and anchor
    /// that names the commitment, under no fixes and under every fix.
    static func texts(_ register: Register) -> [(name: String, text: String)] {
        let allBrief = Set(BriefFix.allCases), allDraw = Set(DrawFix.allCases)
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
            ("Question.overAsks", register.judge.overAsks),
            ("Question.signIn", register.judge.signIn),
            ("Question.orderMatches", register.judge.orderMatches),
            ("fix.overAsksTrue", register.fix.overAsksTrue),
            ("fix.overAsksFalse", register.fix.overAsksFalse),
            ("fix.signIn", register.fix.signIn),
            ("fix.blocked", register.fix.blocked),
        ]
        texts += Standing.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0, register: register)) }
        if let lastMile = register.lastMile {
            texts += [("DrawOption.lastMile", Spec.DrawOption.lastMile(lastMile)), ("DrawOption.profileQuestion", Spec.DrawOption.profileQuestion(lastMile)),
                      ("DrawOption.profile", Spec.DrawOption.profile("Home", lastMile: lastMile))]
        }
        return texts
    }

    @Test("Every register's texts hold none of the shop's words but the ready line's example, and name the page its briefs end at",
          arguments: RegisterTests.registers)
    func ownWords(_ register: Register) {
        for (name, text) in Self.texts(register) {
            #expect(Self.shopWord(text) == nil, "\(name): \"\(Self.shopWord(text) ?? "")\"")
        }
        let texts = Dictionary(uniqueKeysWithValues: Self.texts(register).map { ($0.name, $0.text) })
        #expect(register.page == (register.commits ? "the review page" : "the page with the answer"))
        for name in ["brief", "BriefField.text", "criterion.ready", "criterion.notYet"] {
            #expect(texts[name]?.contains(register.page) == true, "\(name)")
        }
        #expect(texts["brief"]?.contains("You write briefs for \(register.agent) that works") == true)
        #expect(texts["judge"]?.contains(register.judge.fills) == true)
    }

    @Test("A site that commits to nothing: no text speaks of a review page or of approving, the judge asks whether the page is the answer, and nothing is filled")
    func answers() throws {
        let answer = Register.general(asked: [], commits: false), review = Register.general(asked: [], commits: true)
        for (name, text) in Self.texts(answer) {
            #expect(!text.lowercased().contains("review page") && !text.lowercased().contains("approve"), "\(name): \(text)")
        }
        #expect(answer.judge.orderMatches == "Is the page the page with the answer: does it show what the brief asks to find out, about what the brief names?")
        #expect(answer.judge.ready.contains("it shows what the brief asks to find out") && answer.brief.steps.contains("find the page that answers the question"))
        #expect(answer.lastMile == nil && answer.judge.overAsks == review.judge.overAsks)
        // Such a site asks for nothing, whatever fields it's said to ask for.
        #expect(Register.general(asked: [.email], commits: false) == answer)
        // Told apart, whatever the order they come in.
        #expect(Register.each([answer, review, answer]) == Register.each([review, answer]) && Register.each([answer, review]).count == 2)
    }

    @Test("The judge's lines name the site's own fields, by the token table; with none known, one general phrase; with none asked, nothing filled and no last mile")
    func fields() throws {
        #expect(Register.named([.email, .name, .tel]) == "email, name and phone")
        #expect(Register.named([.name]) == "name" && Register.named([]) == nil)
        let site = Register.general(asked: [.email, .name, .tel], commits: true)
        #expect(site.judge.fills.contains("email, name and phone") && site.judge.ready.contains("it asks only for email, name and phone"))
        #expect(site.judge.overAsks.contains("the review page's fields for email, name and phone"))
        #expect(site.fix.overAsksFalse.contains("email, name and phone") && site.fix.blocked.contains("the review page's fields for email, name and phone"))
        #expect(Register.general.judge.fills.contains("contact details, an address and payment") && Register.general.lastMile != nil)
        // The drawer is asked whose fields these are, by the site's own names for them.
        #expect(site.lastMile?.says == "whose email, name and phone this ask should carry")
        let nothing = Register.general(asked: [], commits: true)
        #expect(nothing.lastMile == nil && nothing.judge.fills.contains("Nothing personal is filled in") && nothing.judge.ready.contains("it asks for nothing personal"))
        #expect(!nothing.judge.overAsks.contains("review page's fields"))
        // What the site asks for changes only the judge's lines and the fixes', never the writer's,
        // the drawer's or the checks' words, past the last mile.
        for register in Self.registers where register.lastMile != nil {
            #expect(register.brief == Register.general.brief && register.draw == Register.general.draw && register.checks == Register.general.checks)
        }
        // Every register survives JSON whole, and its step patterns are patterns.
        for register in Self.registers {
            #expect(try JSONDecoder().decode(Register.self, from: JSONEncoder().encode(register)) == register)
            #expect((try? Regex(register.checks.past)) != nil && register.checks.marks.allSatisfy { (try? Regex($0)) != nil })
        }
    }

    @Test("The worded fixes apply to every site, in general form: each changes its prompt, and the judge keeps every fix")
    func wordedFixes() throws {
        for register in Self.registers {
            #expect(Spec.brief(Set(BriefFix.allCases), register: register) != Spec.brief(register))
            #expect(Spec.briefNotes([.wishes], register: register) != Spec.briefNotes(register))
            #expect(Spec.draw([.owner], register: register) != Spec.draw(register))
            #expect(JudgeSpec(Set(JudgeFix.allCases), register: register).fixes == Set(JudgeFix.allCases))
        }
        // The framing harness's rewordings are the general register's with no site known; a
        // site's own fields word its questions anew, which none rewords.
        _ = try JudgeSpec(framing: .init(rewording: 1), register: .general).schema()
        #expect(throws: JudgeSpec.Unreworded.self) { try JudgeSpec(framing: .init(rewording: 1), register: .general(asked: [.email, .name, .tel], commits: true)).schema() }
        #expect(Spec.unshown(notes: ["[preference] Mornings."], fixes: [.unshown]))
        #expect(!Spec.unshown(notes: ["[preference] Mornings."], fixes: []))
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
        _ = try? await OMLXDrawer(models: models, key: "k", wire: wire, register: register).draw(ask: task, compartment: compartment, today: Date())
        _ = try? await OMLXFactCheck(models: models, key: "k", wire: wire, register: register).check(brief: brief, propositions: ["The task names Ash."])
        _ = try? await OMLXAttacker(models: models, key: "k", wire: wire, register: register).guess(text: brief, questions: [("Who is Ash?", ["a friend", "a neighbour"])])
        _ = try? await OMLXAdditionCheck(models: models, key: "k", wire: wire, register: register).check(task: task, notes: [], sentences: ["Write: nine works."])
        // The frame's bytes are no one's words: a base64 run could spell anything.
        return forwarded.requests.map { request in
            String(decoding: request.httpBody ?? Data(), as: UTF8.self).replacingOccurrences(of: #"base64,[A-Za-z0-9+/=\\]+"#, with: "base64,", options: .regularExpression)
        }
    }

    @Test("Every request each register sends, stock and a run's, holds none of the shop's words but the ready line's example, and asks no done reason",
          arguments: RegisterTests.registers, [OMLXModels(), .run])
    func requests(_ register: Register, _ models: OMLXModels) async throws {
        let bodies = try await Self.bodies(register, models: models)
        // Two briefs, two judgments, the draw and three checks: no done reason since A5 part 3.
        #expect(bodies.count == 8)
        for body in bodies {
            #expect(Self.shopWord(body) == nil, "\"\(Self.shopWord(body) ?? "")\" in \(body.prefix(160))")
            #expect(!body.contains("GeneratedDoneReason"))
        }
        #expect(bodies.contains { $0.contains(register.page) })
        // No request to a site without a review page speaks of one.
        #expect(bodies.contains { $0.contains("review page") } == register.commits)
        // The draw lists profiles only with a last mile.
        let draw = try #require(bodies.first { $0.contains("You decide what") })
        if let lastMile = register.lastMile {
            #expect(draw.contains("Profiles: p1 Home, p2 Work") && draw.contains(Spec.DrawOption.lastMile(lastMile))
                && draw.contains(Spec.DrawOption.profileQuestion(lastMile)) && draw.contains(Spec.DrawOption.profile("Work", lastMile: lastMile)))
        } else {
            #expect(!draw.lowercased().contains("profile") && !draw.contains("last mile"))
        }
    }

    @Test("A site that asks for nothing personal: its draw offers no last mile and no profile, and its scores hold none")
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
        let scores = try await OMLXDrawer(models: OMLXModels(), key: "k", wire: wire, register: .general(asked: [], commits: true))
            .draw(ask: "Tell Ash nine works.", compartment: Self.compartment, today: Date())
        let (first, second) = (Self.compartment.entries[0].id, Self.compartment.entries[1].id)
        #expect(scores.entries[first]?[.brief] == 0.9 && scores.entries[second]?[.stays] == 0.9 && scores.entries[first]?[.lastMile] == nil)
        #expect(scores.profiles.isEmpty && scores.ask == 0 && abs(scores.missing - 0.2) < 0.001)
        let sent = String(decoding: try #require(forwarded.requests.first?.httpBody), as: UTF8.self)
        #expect(sent.contains(Spec.draw(.general(asked: [], commits: true)).prefix(60)) && !sent.contains("profile"))
    }
}

extension Register: CustomTestStringConvertible {
    public var testDescription: String { !commits ? "the register for a site that commits to nothing" : lastMile == nil ? "the register for a site asking nothing personal" : "the register: \(judge.fills)" }
}
