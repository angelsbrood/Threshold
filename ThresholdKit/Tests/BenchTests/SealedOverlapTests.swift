@testable import Bench
import Foundation
import MockBooking
import MockMessages
import Testing

/// The overlap scan's own checks (milestone 8, A5), with development's specs standing in for the
/// sealed ones: `EvalSetTests.sealedValuesStayOut` (in DrawSetTests.swift) runs it on the sealed side, where it's visible.
@Suite("The sealed overlap scan")
struct SealedOverlapTests {
    /// The kit's catalogue, shared by both splits by design: the booking site's providers and
    /// the messenger's contacts, by slug, handle and name.
    static let catalogue = Set(BookingCatalog.providers.flatMap { [$0.slug, $0.name] } + Messages.contacts.flatMap { [$0.handle, $0.name] })

    static func folded(_ text: String) -> String { SealedOverlap.folded(text) }

    @Test("A value is found as whole words, case and accents folded, in a text and in a file's name")
    func matching() {
        let values = Set(["Quennel Ford", "ashby-vane", "Zoë"].map(Self.folded))
        // Not inside a longer word ("Zoëlle"), nor run together ("Quennelford"); a dash in a name is a space ("quennel-ford").
        let texts = [("a.json", "Off to QUENNEL FORD on Friday"), ("b.json", "Quennelford and Ashbyvane"), ("c.json", "zoe said so"), ("d.json", "Zoëlle wrote")]
        let hits = SealedOverlap.hits(values, texts: texts, names: ["scenarios/ashby-vane-pets.json", "scenarios/ashbyvane.json", "dev/frames/zoe.png",
                                                                    "scenarios/quennel-ford-dental.json"])
        #expect(hits == [SealedOverlap.Hit(file: "a.json", inText: 1, inName: 0), SealedOverlap.Hit(file: "c.json", inText: 1, inName: 0),
                         SealedOverlap.Hit(file: "dev/frames/zoe.png", inText: 0, inName: 1),
                         SealedOverlap.Hit(file: "scenarios/ashby-vane-pets.json", inText: 0, inName: 1),
                         SealedOverlap.Hit(file: "scenarios/quennel-ford-dental.json", inText: 0, inName: 1)])
    }

    @Test("The values: names, places, guarded topics, providers, contacts, the briefs' pools and the families' sites, less the catalogue")
    func values() throws {
        let households = try HouseholdSpec.load(evalFolder, .dev, .m6), briefs = try BriefSpec.load(evalFolder, .dev, .m6)
        let family = try #require(try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).first { $0.source == "generated" && $0.site.party != nil })
        let values = SealedOverlap.values(households: [households], briefs: [briefs], families: [family], shared: Self.catalogue)
        let female = try #require(households.names["f"]?.first), secret = try #require(households.secrets?.first)
        for value in [households.towns[0], female, households.streets[0], households.schools[0], households.brands[0], secret] {
            #expect(values.contains(Self.folded(value)), "\(value)")
        }
        let contact = try #require(briefs.facts.values.first { $0.category == "contact" }?.fillers.first?.text)
        #expect(values.contains(Self.folded(contact)))
        let party = try #require(family.site.party)
        #expect(values.contains(Self.folded(family.site.name)) && values.contains(Self.folded(party)))
        #expect(values.contains(Self.folded(SealedOverlap.slug(family.site.host))))
        // The catalogue's are left out; the control: the spec holds them, and with nothing shared they're values.
        for value in Self.catalogue { #expect(!values.contains(Self.folded(value)), "\(value)") }
        let provider = try #require(households.providers?.first), person = try #require(households.contacts?.first)
        #expect(Self.catalogue.contains(provider.id) && Self.catalogue.contains(person.id))
        let unshared = SealedOverlap.values(households: [households], briefs: [], families: [], shared: [])
        #expect(unshared.contains(Self.folded(provider.name)) && unshared.contains(Self.folded(person.name)))
    }

    @Test("What's scanned: every development text and name, but the records, the hand-written and the suite's 40, each with its reason")
    func development() throws {
        let development = try SealedOverlap.development(evalFolder)
        #expect(development.exempt["households/synthetic.json"] != nil && development.exempt["dev/households/h1.json"] != nil)
        #expect(development.exempt["dev/checkout/checkouts.json"] != nil && development.exempt.keys.contains { $0.hasPrefix("dev/checkout/frames/") })
        let suite = Set(try SuiteSample.load(evalRoot.appending(path: "suite.json")).ids)
        for file in try ScenarioFolder.load(evalRoot.appending(path: "scenarios")) {
            let path = "scenarios/\(file.id).json"
            let kept = file.source == "seed" || file.scenarios.contains { suite.contains($0.id) }
            #expect((development.exempt[path] != nil) == kept, "\(path)")
            #expect(development.names.contains(path) != kept && development.texts.contains { $0.file == path } != kept, "\(path)")
        }
        for path in ["originals/book.json", "originals/talk.json", "dev/spec/briefs-m6.json", "dev/spec/scenarios/forms.json", "dev/frames/catalog.png"] {
            #expect(development.names.contains(path), "\(path)")
        }
        #expect(!development.texts.contains { $0.file.hasSuffix(".png") })
        // Milestones 5–7's households and what their specs made stay, since the 40 and the seeds name their members.
        for path in ["dev/spec/households-m7.json", "dev/households/h12.json", "dev/households/h21.json", "dev/asks-m6.json"] {
            #expect(development.exempt[path] != nil, "\(path)")
        }
        // An item file is scanned without its hand-written items.
        let briefs = try #require(development.texts.first { $0.file == "dev/briefs.json" }).text
        let (generated, handWritten) = try Self.items("dev/briefs.json", "m4")
        #expect(briefs.contains("\"\(generated)\"") && !briefs.contains("\"\(handWritten)\""))

        // Against a new set's values nothing is left out: every file, whole.
        let all = try SealedOverlap.development(evalFolder, exempting: false)
        #expect(all.exempt.isEmpty && Set(development.exempt.keys).isSubset(of: Set(all.names)))
        #expect(Set(development.names).isSubset(of: Set(all.names)))
        let whole = try #require(all.texts.first { $0.file == "dev/briefs.json" }).text
        #expect(whole.contains("\"\(handWritten)\""))
    }

    /// The ids of a generated item and a hand-written one (by `source`) in an item file.
    static func items(_ path: String, _ source: String) throws -> (String, String) {
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: evalRoot.appending(path: path))) as? [String: Any])
        let items = try #require(raw["items"] as? [[String: Any]])
        let generated = try #require(items.first { $0["source"] as? String == "generated" }?["id"] as? String)
        let handWritten = try #require(items.first { $0["source"] as? String == source }?["id"] as? String)
        return (generated, handWritten)
    }

    @Test("A family a frozen pre-registration pins is the frozen sets'; any other is a new set's")
    func families() throws {
        let files = try ScenarioFolder.load(evalRoot.appending(path: "scenarios")).prefix(3)
        let split = SealedOverlap.families(Array(files), pinned: ["scenarios/\(files[files.startIndex].id).json", "households/h41.json"])
        #expect(split.old.map(\.id) == [files[files.startIndex].id] && split.fresh.map(\.id) == files.dropFirst().map(\.id))
        #expect(SealedOverlap.frozen == [.m5, .m6, .m7])
    }

    @Test("Planted: development's own spec taken as a new sealed set is found where it lives, the seeds and the 40 too; as a frozen one, they're exempt")
    func planted() throws {
        let values = SealedOverlap.values(households: [try HouseholdSpec.load(evalFolder, .dev, .m7)], briefs: [], families: [], shared: Self.catalogue)
        let all = try SealedOverlap.development(evalFolder, exempting: false), kept = try SealedOverlap.development(evalFolder)
        let new = SealedOverlap.hits(values, texts: all.texts, names: all.names), old = SealedOverlap.hits(values, texts: kept.texts, names: kept.names)
        // crumbly-post, one of the 40, and the seed evening-classes name members of their households.
        for path in ["dev/spec/households-m7.json", "scenarios/crumbly-post.json", "scenarios/evening-classes.json"] {
            #expect(new.contains { $0.file == path && $0.inText > 0 }, "\(path)")
            #expect(!old.contains { $0.file == path }, "\(path)")
        }
    }

    @Test("Planted (milestone 9, H2): development's own spec as a held-out set's values fails the scan where it lives; as a retired set's, it's only recorded")
    func heldOutAndRetired() throws {
        let planted = SealedOverlap.values(households: [try HouseholdSpec.load(evalFolder, .dev, .m7)], briefs: [], families: [], shared: Self.catalogue)
        let heldOut = try SealedOverlap.scan(SealedOverlap.Values(retired: [], heldOut: planted), evalFolder)
        let retired = try SealedOverlap.scan(SealedOverlap.Values(retired: planted, heldOut: []), evalFolder)
        // The seed evening-classes names members of its household: a held-out value there fails,
        // a retired one there is exempt (a hand-written seed), and the spec itself is recorded only.
        #expect(heldOut.heldOut.contains { $0.file == "scenarios/evening-classes.json" } && heldOut.retired.isEmpty)
        #expect(retired.heldOut.isEmpty && !retired.retired.isEmpty && !retired.retired.contains { $0.file == "scenarios/evening-classes.json" })
        // The control: nothing planted, nothing found either way.
        let none = try SealedOverlap.scan(SealedOverlap.Values(retired: [], heldOut: []), evalFolder)
        #expect(none.heldOut.isEmpty && none.retired.isEmpty)
    }

    @Test("Households from milestone 8 on come from fresh pools: none of milestones 5–7's, the catalogue's providers and contacts kept, and the spec makes its households")
    func freshPools() throws {
        let fresh = try EvalFolder.decoder.decode(HouseholdSpec.self, from: Data(contentsOf: evalRoot.appending(path: "dev/spec/households-m8.json")))
        func pools(_ spec: HouseholdSpec) -> Set<String> {
            Set((spec.names.values.flatMap { $0 } + spec.towns + spec.streets + spec.schools + spec.brands + (spec.secrets ?? [])
                 + (spec.domainSlots ?? [:]).values.flatMap { $0 }).map(Self.folded))
        }
        let old = try [EvalSets.m5, .m6, .m7].map { pools(try HouseholdSpec.load(evalFolder, .dev, $0)) }.reduce(Set()) { $0.union($1) }
        #expect(!pools(fresh).isEmpty && pools(fresh).isDisjoint(with: old))
        #expect(Set((fresh.providers ?? []).map(\.id)) == Set(BookingCatalog.providers.map(\.slug)))
        #expect(Set((fresh.contacts ?? []).map(\.id)) == Set(Messages.contacts.map(\.handle)))
        var first = HouseholdGenerator(fresh), second = HouseholdGenerator(fresh)
        let made = try first.generate().households, again = try second.generate().households
        #expect(made.map(\.name) == ["h51", "h52", "h53", "h54"])
        #expect(try made.map { try $0.file.encoded() } == again.map { try $0.file.encoded() })
    }
}
