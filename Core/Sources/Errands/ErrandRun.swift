import Foundation
import Mask

/// What the person sees before a press that can't be undone: the real page's own facts.
public struct Sheet: Sendable, Codable, Equatable {
    public var site: String
    /// What's pressed, by its own words.
    public var press: String
    /// The page as it stands, by its lines: what it says, and what its boxes hold.
    public var title: String
    public var lines: [String]
    /// What it's paid with, where it's paid.
    public var pays: String?

    init(site: String, press: Line, page: Page, pays: String? = nil) {
        self.site = site
        self.pays = pays
        self.press = press.words
        title = page.lines.first { $0.kind == .heading }?.words ?? page.title
        lines = page.lines.compactMap { line in
            switch line.kind {
            case .heading, .text: line.words
            case .box where OwnSteps.isCard(line): nil
            case .box: line.holds.flatMap { $0.isEmpty ? nil : "\(line.words): \($0)" }
            case .tick: line.isOn == true ? line.words : nil
            case .choice: line.isOn == true ? [line.question, line.words].compactMap(\.self).joined(separator: ": ") : nil
            case .link, .button, .picture: nil
            }
        }
    }
}

/// The person, by Face ID on their phone; or a stand-in.
@MainActor
public protocol Approving: AnyObject {
    func says(_ sheet: Sheet) async throws -> Bool
    /// The code `site` has just sent the person; nil when they give none.
    func code(from site: String) async throws -> String?
}

extension Approving {
    public func code(from site: String) async throws -> String? { nil }
}

/// How an errand ended.
public enum Ending: Sendable, Codable, Equatable {
    /// Claude's closing words, with the real details in them: for the person.
    case done(String)
    /// The person said no.
    case declined
    /// Something was about to leave that mustn't, and didn't.
    case heldBack(HeldBack.Why)
    /// It took more requests than an errand may.
    case tooLong
    /// The site wants something only the person can do, such as opening an account, or it turned the sign-in down.
    case needsThePerson
    /// Something of ours, the site's or Claude's line went wrong. Its words stay home.
    case broke(String)
}

/// An errand from the ask to its last page. Claude gets the errand as told, the page as shown and Threshold's own fixed
/// words, and nothing else. What it writes reaches the page only through the mask.
@MainActor
public final class ErrandRun {
    public static let mostTurns = 30

    private let errand: Errand
    private let site: String
    private let mask: any Masking
    private let page: any SitePage
    private let claude: any Doing
    private let person: any Approving
    private let record: Record
    private let own: Own
    private let mostTurns: Int
    private var soFar: [Talk.Done] = []
    /// What was entered to sign in.
    private var entered: Set<String> = []

    /// `site` is its address as the person sees it on the sheet.
    public init(_ errand: Errand, site: String, mask: any Masking, page: any SitePage, claude: any Doing, person: any Approving, record: Record, own: Own = Own(), mostTurns: Int = ErrandRun.mostTurns) {
        self.errand = errand
        self.site = site
        self.mask = mask
        self.page = page
        self.claude = claude
        self.person = person
        self.record = record
        self.own = own
        self.mostTurns = mostTurns
    }

    /// The first request, as it would go. Nothing is asked.
    public func firstAsking() async throws -> Asking {
        let told = try await mask.told(), shown = try await mask.shown(OwnSteps.without(try await signedIn()))
        return Asking(instructions: Talk.instructions, words: Talk.words(errand: told, today: today, soFar: [], page: shown))
    }

    public func run() async throws -> Ending {
        let ending: Ending
        do { ending = try await turns() } catch let held as HeldBack { ending = .heldBack(held.why) } catch is OnlyThePerson { ending = .needsThePerson } catch { ending = .broke("\(error)") }
        try record.end(ending)
        return ending
    }

    private var today: String { errand.today.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: .gmt).weekday(.wide).day().month(.wide).year()) }

    private func turns() async throws -> Ending {
        let told = try await record.timing("mask") { try await mask.told() }
        for turn in 1...mostTurns {
            let real = try await signedIn()
            let shown = try await record.timing("mask") { try await mask.shown(OwnSteps.without(real)) }
            try record.page(real, shown: shown, turn: turn)
            let asking = Asking(instructions: Talk.instructions, words: Talk.words(errand: told, today: today, soFar: soFar, page: shown))
            try record.asked(asking, turn: turn)
            let answer = try await record.timing("claude") { try await claude.answer(asking, turn: turn) }
            try record.answered(answer, turn: turn)
            if let done = answer.done, answer.steps.isEmpty { return .done(try await mask.real(done, for: nil)) }
            var went: String?
            if answer.steps.isEmpty { went = Talk.nothingAsked }
            for (index, step) in answer.steps.enumerated() {
                let before = try await record.timing("page") { try await page.read() }
                // The page Claude looked at has to be the one that's there: only what these steps did to its boxes may differ.
                guard Self.isSame(before, real) else { went = Talk.went(index, of: answer.steps.count, Talk.leftOver); break }
                if let why = try await take(step, on: before, shown: shown) {
                    if why == Talk.declined { return .declined }
                    went = Talk.went(index, of: answer.steps.count, why)
                    break
                }
            }
            soFar.append(Talk.Done(note: answer.note, went: went))
        }
        return .tooLong
    }

    /// Does one step on the real page. Returns why not, in Threshold's own words, where it couldn't.
    private func take(_ step: Answer.Step, on real: Page, shown: Page) async throws -> String? {
        do {
            if step.kind == .back { try await act(.back); return nil }
            guard let line = step.number.flatMap(shown.line), let own = real.lines.first(where: { $0.place == line.place }) else { return Talk.noSuchLine }
            switch (step.kind, own.kind) {
            // A button on a page that's paid on can't be only the way on, whatever Claude takes it for.
            case (.press, .button) where real.lines.contains(where: OwnSteps.isCard): return try await final(own, on: real)
            case (.press, .link), (.press, .button): try await act(.press(place: own.place))
            // Pressing an answer or a tick box can only mean choosing it.
            case (.choose, .tick), (.choose, .choice), (.press, .tick), (.press, .choice): try await act(.choose(place: own.place))
            case (.write, .box):
                let words = try await mask.real(step.words ?? "", for: line)
                // Before it's even on the page: a page's own script may send a box as it's written in.
                guard mask.madeUp(in: words).isEmpty else { throw HeldBack(.madeUp) }
                try await act(.write(words, place: own.place))
            case (.final, .link), (.final, .button): return try await final(own, on: real)
            default: return Talk.noSuchLine
            }
            return nil
        } catch let snag as Snag { return Talk.went(snag) } catch let refusal as Key.Refusal { return refusal.description }
    }

    private struct OnlyThePerson: Error {}

    /// The page as it stands once Threshold has signed in, where the site asks for that. Claude sees the page after it, and never that there was one before.
    private func signedIn() async throws -> Page {
        var real = try await record.timing("page") { try await page.read() }
        // Nothing is tried twice in one errand: asked for the same again, the site has turned it down.
        while let step = OwnSteps.signIn(on: real, with: own, but: entered) {
            switch step {
            case .enter(let boxes, let button):
                guard entered.isDisjoint(with: boxes.values) else { throw OnlyThePerson() }
                entered.formUnion(boxes.values)
                for (place, words) in boxes.sorted(by: { $0.key < $1.key }) { try await act(.write(words, place: place)) }
                try await act(.press(place: button))
            case .code(let box, let button):
                guard entered.insert("a code").inserted else { throw OnlyThePerson() }
                guard let code = try await record.timing("person", { try await person.code(from: site) }) else { throw OnlyThePerson() }
                try await act(.write(code, place: box))
                try await act(.press(place: button))
            case .cant: throw OnlyThePerson()
            }
            real = try await record.timing("page") { try await page.read() }
        }
        return real
    }

    /// The press that can't be undone: the person sees the real page, and it's pressed only if they agree and the page still says the same.
    private func final(_ line: Line, on real: Page) async throws -> String? {
        let cards = real.lines.filter(OwnSteps.isCard)
        guard cards.isEmpty || !own.card.isEmpty else { throw OnlyThePerson() }
        let sheet = Sheet(site: site, press: line, page: real, pays: cards.isEmpty ? nil : own.cardEnds)
        guard try await record.timing("person", { try await person.says(sheet) }) else { try record.sheet(sheet, agreed: false); return Talk.declined }
        try record.sheet(sheet, agreed: true)
        guard try await page.read() == real else { return Talk.leftOver }
        if !cards.isEmpty {
            // Only now, and only while it's still the page the person saw.
            for box in cards {
                guard let words = own.card(for: box) else { if box.kind == .box { throw OnlyThePerson() } else { continue } }
                if box.kind == .box { try await act(.write(words, place: box.place)) } else if words == box.words { try await act(.choose(place: box.place)) }
            }
            guard Self.isSame(try await page.read(), real) else { return Talk.leftOver }
        }
        try await act(.press(place: line.place))
        return nil
    }

    private func act(_ deed: Deed) async throws { try await record.timing("page") { try await page.act(deed) } }

    /// Whether both are the same page, whatever its boxes hold.
    static func isSame(_ one: Page, _ other: Page) -> Bool {
        func bare(_ page: Page) -> [Line] { page.lines.map { var line = $0; line.holds = nil; line.isOn = line.isOn.map { _ in false }; return line } }
        return one.title == other.title && bare(one) == bare(other)
    }
}
