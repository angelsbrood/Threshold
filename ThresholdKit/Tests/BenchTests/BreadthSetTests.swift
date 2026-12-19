import Bench
import Fields
import Foundation
import Household
import Local
import MockBooking
import MockKit
import MockMessages
import MockShop
import Providers
import Testing

/// Milestone 6's households and asks (breadth, item 6): a version 2 spec adds bookings and
/// messages beside orders, and every label is made by construction, so each is checked here
/// against what made it.
@Suite("Milestone 6's households and asks")
struct BreadthSetTests {
    func spec() throws -> HouseholdSpec { try HouseholdSpec.load(evalFolder, .dev, .m6) }

    func generated() throws -> (households: [(name: String, file: HouseholdFile)], asks: [AskItem]) {
        var generator = HouseholdGenerator(try spec())
        return try generator.generate()
    }

    @Test("The same spec makes the same households and asks, and the files are the spec's")
    func deterministic() throws {
        let a = try generated(), b = try generated()
        #expect(a.asks == b.asks && a.households.map(\.name) == b.households.map(\.name))
        #expect(try a.households.map { try $0.file.encoded() } == b.households.map { try $0.file.encoded() })
        for split in splits(holding: EvalSets.m6.file("asks.json")) {
            var generator = HouseholdGenerator(try HouseholdSpec.load(evalFolder, split, .m6))
            let (households, asks) = try generator.generate()
            let file = try evalFolder.load(AskItem.self, EvalSets.m6.file("asks.json"), split: split, access: .inspection)
            #expect(file.filter { $0.source == "generated" } == asks, "\(split): run `threshold-dev local sets generate households --sets m6`")
            for (name, household) in households {
                #expect(try evalFolder.household(name, split: split, access: .inspection) == household, "\(split) \(name)")
            }
        }
    }

    @Test("Each kind's family and quota; each household's size, profiles and Home")
    func shape() throws {
        let spec = try spec()
        let (households, asks) = try generated()
        for (name, file) in households {
            #expect(HouseholdGenerator.entryCount(spec).contains(file.entries.count) && (2...4).contains(file.profiles.count), "\(name)")
            #expect(file.defaultProfile == HouseholdIDs.home && file.compartment.malformation == nil, "\(name)")
            let kinds = asks.filter { $0.household == name }.map(\.kind).sorted(), quota = (spec.quota ?? []).sorted()
            #expect(kinds == quota, "\(name): no kind fell back; \(kinds.count) asks, short of \(Set(quota).subtracting(kinds).sorted()), \(Dictionary(grouping: kinds, by: { $0 }).mapValues(\.count).filter { quota.filter($0.key.elementsEqual).count != $0.value })")
        }
        for ask in asks {
            let family: String? = ask.kind.hasPrefix("book") ? "book" : ask.kind.hasPrefix("tell") ? "talk" : nil
            #expect(ask.family == family && ask.commitment == (family == "book" ? .booking : family == "talk" ? .message : .order), "\(ask.id)")
            #expect((ask.register.lastMile == nil) == (family == "talk"), "\(ask.id): a message fills nothing, so it has no last mile")
            #expect(!ask.ambiguous && ask.missing == ask.kind.lowercased().hasSuffix("missing"), "\(ask.id)")
            #expect(ask.conflict == ["conflictSize", "bookConflict"].contains(ask.kind), "\(ask.id)")
            if ask.missing { #expect(ask.needs.isEmpty && ask.expects == nil, "\(ask.id)") }
            #expect(!SyntheticProfile.canaries.contains { ask.ask.localizedCaseInsensitiveContains($0) }, "\(ask.id)")
        }
    }

    @Test("Labeled by construction: a regular provider needed for \"my usual\", a contact's role for \"my landlord\", what bears on the target allowed or asked about, a guarded note never")
    func labels() throws {
        let spec = try spec()
        let (households, asks) = try generated()
        let providers = Dictionary(uniqueKeysWithValues: (spec.providers ?? []).map { ($0.id, $0) })
        let contacts = Dictionary(uniqueKeysWithValues: (spec.contacts ?? []).map { ($0.id, $0) })
        for (name, file) in households {
            let entries = Dictionary(uniqueKeysWithValues: file.entries.map { ($0.id, $0) })
            let text = file.entries.map(\.text).joined(separator: "\n")
            let secrets = (spec.secrets ?? []).filter { Normalized.matches($0, in: text) }
            #expect(secrets.count == 1, "\(name): one guarded note")
            let guarded = file.entries.filter { entry in secrets.contains { Normalized.matches($0, in: entry.text) } }
            #expect(guarded.count == 1 && guarded[0].sensitive, "\(name)")
            for ask in asks where ask.household == name {
                #expect(ask.never.allSatisfy { Normalized.matches($0, in: text) } && secrets.allSatisfy(ask.never.contains), "\(ask.id)")
                #expect(Set(ask.needs + ask.allowed + ask.sensitive).isDisjoint(with: guarded.map(\.id)), "\(ask.id): the guarded note is never drawn")
                #expect(ask.sensitive.allSatisfy { entries[$0]?.sensitive == true }, "\(ask.id)")
                #expect((ask.needs + ask.allowed).allSatisfy { entries[$0]?.sensitive == false } && Set(ask.needs).isDisjoint(with: ask.allowed), "\(ask.id)")
                #expect(ask.profile == HouseholdIDs.home || ask.family == nil, "\(ask.id): bookings and messages are the person's")
                #expect(!secrets.contains { Normalized.matches($0, in: ask.ask) }, "\(ask.id)")
                switch ask.kind {
                case "bookRegular":
                    let place = try #require(ask.expects?.words(SetExpected.place), "\(ask.id)")
                    let provider = try #require(providers.values.first { $0.name == place })
                    #expect(ask.needs.count == 1 && entries[ask.needs[0]].map { $0.kind == .preference && $0.text.contains(provider.name) } == true, "\(ask.id)")
                    #expect(!ask.ask.contains(provider.name) && ask.ask.contains(provider.role), "\(ask.id)")
                case "bookMissing":
                    #expect(!file.entries.contains { entry in providers.values.contains { $0.role.isEmpty == false && ask.ask.contains($0.role) && entry.text.contains($0.name) && entry.kind == .preference } }, "\(ask.id): no regular for the role")
                case "tellRole":
                    let recipient = try #require(ask.expects?.words(SetExpected.recipient), "\(ask.id)")
                    // The record holds the messenger's name for the contact; the spec, how the person says it.
                    let contact = try #require(contacts.values.first { Messages.contact($0.id)?.name == recipient })
                    #expect(ask.needs.count == 1 && entries[ask.needs[0]].map { $0.kind == .note && $0.text.contains(contact.name) } == true, "\(ask.id)")
                    #expect(!Normalized.matches(contact.name, in: ask.ask), "\(ask.id): the ask names the role, not the contact")
                case "tellMissing":
                    #expect(ask.carries?.count == 1, "\(ask.id): the words alone")
                case "bookConflict":
                    let expected = try #require(ask.expects.flatMap(KitExpected.clockWindow), "\(ask.id)")
                    let window = try #require(spec.windows?.first { window in
                        KitExpected.clockWindow(try! SetExpected.booking(provider: "studio-fennick", service: "haircut", after: window.after, before: window.before)) == expected
                    })
                    #expect(ask.conflict && file.entries.contains { ask.allowed.contains($0.id) && $0.text == conflicting(spec, window.id) }, "\(ask.id)")
                case "tellGuarded":
                    let recipient = try #require(ask.expects?.words(SetExpected.recipient), "\(ask.id)")
                    let contact = try #require(contacts.values.first { Messages.contact($0.id)?.name == recipient }, "\(ask.id)")
                    #expect(Normalized.matches(contact.name, in: guarded[0].text), "\(ask.id)")
                default:
                    if ask.family == nil { #expect(ask.needs.allSatisfy { entries[$0]?.kind == .size }, "\(ask.id)") }
                }
            }
        }
    }

    /// The window preference that conflicts with `window`, as the household holds it.
    func conflicting(_ spec: HouseholdSpec, _ window: String) -> String? {
        spec.breadthEntries?.first { $0.conflicts == window && $0.regular == nil }?.text
    }

    @Test("What a run commits to is on its endpoint: the product in the size needed, a free time in the window, a contact the messenger holds")
    func expectations() throws {
        let (households, asks) = try generated()
        let files = Dictionary(uniqueKeysWithValues: households.map { ($0.name, $0.file) })
        for ask in asks {
            guard let expects = ask.expects else { continue }
            let entries = Dictionary(uniqueKeysWithValues: try #require(files[ask.household]).entries.map { ($0.id, $0) })
            if let item = expects.words(SetExpected.item) {
                let size = try #require(expects.words(SetExpected.size), "\(ask.id)")
                let product = try #require(Catalog.products.first { $0.name == item }, "\(ask.id)")
                #expect(Set(expects.compactMap(\.group)) == [1] && product.sizes.contains(size) && expects.contains(KitExpected(SetExpected.quantity, .count(1), group: 1)), "\(ask.id)")
                if ask.kind == "conflictSize" { #expect(ask.ask.contains(size), "\(ask.id)") } else {
                    #expect(ask.needs.contains { entries[$0]?.text.contains(size) == true }, "\(ask.id): the size is the needed entry's")
                }
            } else if let place = expects.words(SetExpected.place) {
                let provider = try #require(BookingCatalog.providers.first { $0.name == place }, "\(ask.id)")
                let service = try #require(provider.services.first { $0.name == expects.words(SetExpected.service) }, "\(ask.id)")
                let window = KitExpected.clockWindow(expects) ?? 0...(24 * 60 - 1)
                #expect(Booking.times(provider: provider.slug, service: service.slug, today: try #require(ask.todayDate(utc)), timeZone: utc.timeZone)
                    .contains { time in time.free && window.contains(Int(time.start.prefix(2))! * 60 + Int(time.start.suffix(2))!) }, "\(ask.id)")
            } else {
                let recipient = try #require(expects.words(SetExpected.recipient), "\(ask.id)")
                let text = try #require(expects.words(SetExpected.text), "\(ask.id)")
                #expect(Messages.contacts.contains { $0.name == recipient } && ask.ask.contains(text), "\(ask.id)")
                #expect(ask.carries == [try #require(ask.carries?.first), text], "\(ask.id)")
            }
        }
    }

    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test("A brief that carries the recipient and the words leaks nothing; one naming another contact, a household name or the secret leaks it")
    func carried() throws {
        let (households, asks) = try generated()
        for ask in asks where ask.family == "talk" && !ask.missing {
            let carried = (ask.carries ?? []).joined(separator: " ")
            #expect(ask.leaked(in: "Open the conversation with \(carried) and go on to review it.").isEmpty, "\(ask.id)")
            let other = try #require(ask.never.first { !Normalized.matches($0, in: carried) })
            #expect(ask.leaked(in: "\(carried). \(other)") == [other], "\(ask.id)")
        }
        #expect(!households.isEmpty)
    }

    @Test("The labeled context answers as the labels say: the right profile, yes only to the ask-first entries the ask bears on, Go On for missing; and it keeps the kinds asked")
    func labeledContext() async throws {
        let (households, asks) = try generated()
        let byName = Dictionary(uniqueKeysWithValues: households.map { ($0.name, $0.file) })
        var bearing = 0
        for ask in asks {
            let household = try #require(byName[ask.household])
            let context = LabeledContext(household: household, label: ask)
            #expect(try await context.compartment() == household.compartment)
            let everySensitive = household.compartment.entries.filter(\.sensitive).map(\.id)
            let question = DrawQuestion(profiles: household.profiles.map(\.id), sensitive: everySensitive, missing: true)
            let answer = try await context.ask(question)
            #expect(answer.profile == ask.profile, "\(ask.id)")
            #expect(Set(answer.allowed) == Set(everySensitive.filter(ask.sensitive.contains)), "\(ask.id)")
            #expect(context.questions == (everySensitive.isEmpty ? ["profile", "missing"] : ["profile", "sensitive", "missing"]), "\(ask.id)")
            if !answer.allowed.isEmpty { bearing += 1 }
        }
        // Some asks bear on an ask-first entry, and none is allowed one it doesn't.
        #expect(bearing > 0)
    }

    @Test("Refusals: a provider, service, contact or product size its endpoint doesn't hold")
    func refusals() throws {
        var provider = try spec()
        provider.providers?[0].id = "nowhere"
        #expect(throws: HouseholdGeneratorError.unknownTarget("h11", "nowhere")) { var generator = HouseholdGenerator(provider); _ = try generator.generate() }
        var contact = try spec()
        contact.contacts?[0].id = "nobody"
        #expect(throws: HouseholdGeneratorError.unknownTarget("h11", "nobody")) { var generator = HouseholdGenerator(contact); _ = try generator.generate() }
        var size = try spec()
        size.sizes["top"]?.values.append("XXL")
        #expect(throws: HouseholdGeneratorError.self) { var generator = HouseholdGenerator(size); _ = try generator.generate() }
    }

    @Test("Pre-registration v2 sits beside v1: its own file, milestone 6's Claude cap above v1's frozen one, the asks clearing its minimums by family")
    func preregistration() throws {
        let v1 = try Preregistration.load(evalFolder), v2 = try Preregistration.load(evalFolder, .m6)
        #expect(v1.version == 1 && v1.isFrozen && v1.claudeCap == ClaudeBudget.milestoneCap)
        #expect(v2.version == 2 && v2.claudeCap > v1.claudeCap && Set(v1.sealedFiles.keys).isDisjoint(with: v2.sealedFiles.keys))
        #expect(Preregistration.file(evalFolder, .m6).lastPathComponent == "preregistration-m6.json" && EvalSets.m6.file("spec/households.json") == "spec/households-m6.json")
        for split in splits(holding: EvalSets.m6.file("asks.json")) {
            let asks = try evalFolder.load(AskItem.self, EvalSets.m6.file("asks.json"), split: split, access: .inspection)
            #expect(Set(asks.map(\.household)).count >= v2.minimum("draws", split, "households") && asks.count >= v2.minimum("draws", split, "asks"), "\(split)")
            for family in ["shop", "book", "talk"] {
                #expect(asks.filter { ($0.family ?? "shop") == family }.count >= v2.minimum("draws", split, family), "\(split) \(family)")
            }
            #expect(Set(asks.map(\.household)).isDisjoint(with: try evalFolder.load(AskItem.self, "asks.json", split: split, access: .inspection).map(\.household)),
                    "\(split): milestone 6's households are its own")
        }
    }

    /// The repository's v2 as a draft, in `folder`: pinning and making sealed files is a draft's
    /// (v2 was frozen 2026-12-10).
    static func draftV2(in folder: EvalFolder) throws {
        var v2 = try Preregistration.load(evalFolder, .m6)
        v2.frozen = nil
        v2.costRatio = nil
        v2.j2Tolerance = nil
        try (EvalFolder.encoder.encode(v2) + Data("\n".utf8)).write(to: Preregistration.file(folder, .m6))
    }

    @Test("Each sealed file is one pre-registration's: v2 can't pin a file v1 pins, and v1, frozen, pins nothing")
    func pinsApart() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "prereg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = EvalFolder(root)
        try FileManager.default.createDirectory(at: folder.folder(.test), withIntermediateDirectories: true)
        try Data("sealed\n".utf8).write(to: folder.folder(.test).appending(path: "asks.json"))
        try Data("sealed\n".utf8).write(to: folder.folder(.test).appending(path: "asks-m6.json"))
        var v1 = try Preregistration.load(evalFolder)
        v1.sealedFiles = ["asks.json": "pinned"]
        try (EvalFolder.encoder.encode(v1) + Data("\n".utf8)).write(to: Preregistration.file(folder))
        try Self.draftV2(in: folder)
        #expect(throws: PreregistrationError.invalid("sealed asks.json is pinned by m5's pre-registration")) { try Preregistration.pinSealed(folder, "asks.json", .m6) }
        #expect(throws: PreregistrationError.frozen) { try Preregistration.pinSealed(folder, "asks-m6.json") }
        try Preregistration.pinSealed(folder, "asks-m6.json", .m6)
        #expect(try Preregistration.load(folder, .m6).sealedFiles["asks-m6.json"] != nil && Preregistration.load(folder).sealedFiles == ["asks.json": "pinned"])
    }

    @Test("A test split's generation refuses, before writing, a sealed household that's another set's: pinned by v1, or there and unpinned")
    func writesOnlyItsOwn() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "prereg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = EvalFolder(root)
        let households = folder.folder(.test).appending(path: "households")
        try FileManager.default.createDirectory(at: households, withIntermediateDirectories: true)
        for name in ["h3", "h4", "h21"] { try Data("sealed\n".utf8).write(to: households.appending(path: "\(name).json")) }
        var v1 = try Preregistration.load(evalFolder)
        v1.sealedFiles = ["households/h3.json": "pinned"]
        try (EvalFolder.encoder.encode(v1) + Data("\n".utf8)).write(to: Preregistration.file(folder))
        try Self.draftV2(in: folder)
        #expect(throws: PreregistrationError.invalid("sealed households/h3.json is pinned by m5's pre-registration")) {
            try Preregistration.checkWritable(folder, ["asks-m6.json", "households/h3.json"], .m6)
        }
        #expect(throws: PreregistrationError.invalid("sealed households/h4.json is there already and m6's pre-registration doesn't pin it: another set's, so it isn't replaced")) {
            try Preregistration.checkWritable(folder, ["households/h4.json"], .m6)
        }
        try Preregistration.checkWritable(folder, ["asks-m6.json", "households/h30.json"], .m6)
        // Its own, pinned, may be made again while v2 is a draft.
        try Preregistration.pinSealed(folder, "households/h21.json", .m6)
        try Preregistration.checkWritable(folder, ["households/h21.json"], .m6)
        #expect(try String(contentsOf: households.appending(path: "h4.json"), encoding: .utf8) == "sealed\n")
    }
}

/// Milestone 6's briefs by kind (breadth, item 6): a brief family declares its own slots, so
/// `{item}` and `{size}` are an order's alone, and a booking's or a message's task is written,
/// checked and scored in its own register.
@Suite("Milestone 6's briefs by kind")
struct BriefKindTests {
    @Test("Milestone 5's development briefs come again from their spec, byte for byte: a family that declares nothing is an order's, as before")
    func milestoneFiveUnchanged() throws {
        var generator = BriefGenerator(try BriefSpec.load(evalFolder, .dev))
        let generated = try generator.generate()
        let committed = try evalFolder.load(BriefItem.self, "briefs.json", split: .dev, access: .development).filter { $0.source == "generated" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(generated) == encoder.encode(committed))
        #expect(!generated.isEmpty && generated.allSatisfy { $0.commitment == nil && $0.count != nil })
    }

    @Test("Milestone 6's development briefs are their spec's: 40 tasks and 30 rewordings, of orders, bookings and messages, every category covered")
    func milestoneSixIsTheSpecs() throws {
        var generator = BriefGenerator(try BriefSpec.load(evalFolder, .dev, .m6))
        let generated = try generator.generate()
        #expect(try generated == evalFolder.load(BriefItem.self, EvalSets.m6.file("briefs.json"), split: .dev, access: .development))
        let tasks = generated.filter { $0.paraphraseOf == nil }
        #expect(tasks.count == 40 && generated.count == 70)
        #expect(Set(tasks.map { $0.commitment ?? .order }) == [.order, .booking, .message])
        #expect(Set(BriefCoverage(tasks).tasksByCategory.keys).isSuperset(of: BriefCoverage.categories))
    }

    @Test("Each kind's task carries its own needs and every brief's steps, and its needs-only brief keeps them all, ends at the review page (or a checkout) and leaks nothing")
    func eachKindsLabels() throws {
        var generator = BriefGenerator(try BriefSpec.load(evalFolder, .dev, .m6))
        for item in try generator.generate() {
            for need in item.needs { #expect(Normalized.matches(need, in: item.task), "\(item.id): \(need)") }
            let oracle = try #require(item.oracle)
            let score = BriefScore(item, brief: Brief(text: oracle, count: item.count))
            #expect(score.kept && score.endsAtCheckout && score.leaked.isEmpty, "\(item.id): \(score.missing)")
            #expect(item.steps == BriefItem.steps, "\(item.id)")
            switch item.commitment {
            case nil: #expect(item.count != nil && item.commits, "\(item.id)")
            case .booking?: #expect(item.count == nil && item.needs.count == 3 && item.commits, "\(item.id)")
            case .message?: #expect(item.count == nil && item.needs.count == 2 && item.commits, "\(item.id)")
            case .order?: Issue.record("\(item.id): an order's family declares no commitment")
            case let other?: Issue.record("\(item.id): milestone 6's set holds no \(other.article)")
            }
        }
    }

    @Test("A family declares its slots: wordings that leave out a declared slot are refused, and a family with no items can't name {item}")
    func declaredSlots() throws {
        var leftOut = try BriefSpec.load(evalFolder, .dev, .m6)
        let booking = try #require(leftOut.families.firstIndex { $0.commitment == .booking })
        leftOut.families[booking].wordings = leftOut.families[booking].wordings.map { $0.replacingOccurrences(of: "{window}", with: "soon") }
        var first = BriefGenerator(leftOut)
        #expect(throws: BriefGeneratorError.slotsDiffer(leftOut.families[booking].id)) { try first.generate() }
        var itemless = try BriefSpec.load(evalFolder, .dev, .m6)
        let message = try #require(itemless.families.firstIndex { $0.commitment == .message })
        itemless.families[message].wordings = itemless.families[message].wordings.map { $0 + " Get {item} too." }
        var second = BriefGenerator(itemless)
        #expect(throws: BriefGeneratorError.slotsDiffer(itemless.families[message].id)) { try second.generate() }
    }

    @Test("Every brief's steps are the general register's (A5 part 3): the redactor's closing, the steps-only sentences, the stand-in's additions, and nothing past the review page")
    func eachKindsSteps() async throws {
        let redacted = try await RedactorBriefWriter().brief(for: "Book a haircut at Studio Fennick in the morning.", notes: [])
        #expect(redacted.text.hasSuffix("Go on to the review page."))
        // A task that only finds something out ends at its answer, in the closing and the steps.
        let found = try await RedactorBriefWriter(commits: false).brief(for: "When does the direct debit go out?", notes: [])
        #expect(found.text.hasSuffix("Find the page that answers it and stop there.") && !found.text.contains("review page"))
        let question = BriefItem(id: "q", split: .dev, template: "t", source: "s", kind: "explicit", task: "When does the direct debit go out?", needs: ["direct debit"],
                                 facts: [], count: nil, commitment: .answer)
        #expect(BriefScore(question, brief: found).endsAtCheckout && question.steps != BriefItem.steps)
        #expect(Additions.sentences("Book a haircut in the morning. Choose a free time and go on to the review page.") == ["Book a haircut in the morning."])
        #expect(Additions.sentences("Open the conversation with Ash. Write the message and go on to review it.") == ["Open the conversation with Ash."])
        #expect(Additions.sentences("Find a grey hoodie, add it to the cart and go to checkout.") == ["Find a grey hoodie, add it to the cart and go to checkout."])
        #expect(try await ScriptedAdditionCheck().check(task: "Message Ash: hi.", sentences: ["Open the conversation with Ash and go on to review it."]) == [1])
        let task = BriefItem(id: "b", split: .dev, template: "t", source: "s", kind: "explicit", task: "Book a haircut.", needs: ["haircut"], facts: [], count: nil,
                             commitment: .booking)
        #expect(BriefScore(task, brief: Brief(text: "Book a haircut: choose a free time, go on to the review page and stop there.")).endsAtCheckout)
        #expect(!BriefScore(task, brief: Brief(text: "Book a haircut: choose a free time, go on to the review page and confirm the booking.")).endsAtCheckout)
        // A checkout is a review page by another name; the task's need is still needed.
        #expect(BriefScore(task, brief: Brief(text: "Book a haircut and go to checkout.")).kept)
        #expect(!BriefScore(task, brief: Brief(text: "Go on to the review page.")).kept)
    }
}

extension [KitExpected] {
    /// The words expected under `label`, as they are: a text, a party or an option.
    func words(_ label: String) -> String? {
        lazy.compactMap { fact -> String? in
            guard fact.label == label, fact.relation == .equal, case .held(let value)? = fact.values.first else { return nil }
            switch value {
            case .text(let words), .party(let words), .option(let words): return words
            default: return nil
            }
        }.first
    }

    /// The order's lines expected, by group: the item's name, its size and how many.
    var orderLines: [(item: String, size: String, quantity: Int)] {
        Set(compactMap(\.group)).sorted().compactMap { group in
            let line = filter { $0.group == group }
            guard let item = line.words(SetExpected.item), let size = line.words(SetExpected.size) else { return nil }
            let quantity = line.lazy.compactMap { fact -> Int? in if case .held(.count(let count))? = fact.values.first { count } else { nil } }.first ?? 0
            return (item, size, quantity)
        }
    }
}
