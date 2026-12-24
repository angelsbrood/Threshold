import Foundation
import MockEndpoint
import Testing
@testable import MockKit

/// The same pages in other elements (milestone 9): what a person reads and clicks is as it was,
/// and what a program could tell from the kit's own markup is gone.
@Suite("Pages drawn in other elements")
struct KitDrawnTests {
    static let sites = [KitSpecs.order, KitSpecs.booking, KitSpecs.message, KitSpecs.form, KitSpecs.change, KitSpecs.answer, KitAccountTests.behind]

    static func drawn(_ drawn: [KitDrawn]?, _ spec: KitSpec) -> KitSpec {
        var spec = KitLinksTests.with(KitLinksTests.full, spec)
        spec.drawn = drawn
        return spec
    }

    /// What a page says, tags and style taken out, a button's words read where either markup keeps them.
    static func words(_ page: String) -> String {
        page.replacingOccurrences(of: "(?s)<style>.*?</style>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "<input[^<>]* type=\"submit\" value=\"([^\"]*)\">", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }

    /// The elements a page holds, by tag.
    static func tags(_ page: String) -> Set<String> {
        Set(KitBrowser.elements(in: page).map(\.tag))
    }

    @Test("A walk clicks the same ids, asks the same addresses, reads the same words and makes the same record, whichever is drawn")
    func sameSite() async throws {
        for spec in Self.sites {
            let own = try await KitSpecs.check(Self.drawn(nil, spec), facts: nil)
            for drawn in KitDrawn.allCases.map({ [$0] }) + [KitDrawn.allCases] {
                let other = try await KitSpecs.check(Self.drawn(drawn, spec), facts: nil)
                #expect(other.problems.isEmpty, "\(spec.host) \(drawn): \(other.problems)")
                #expect(other.exchanges == own.exchanges && other.confirmed?.facts == own.confirmed?.facts && other.signalled?.facts == own.signalled?.facts, "\(spec.host) \(drawn)")
                for (page, was) in zip(other.bodies, own.bodies) {
                    #expect(Self.words(page) == Self.words(was), "\(spec.host) \(drawn)")
                    let ids = KitBrowser.elements(in: page).compactMap { $0.attributes["id"] }
                    #expect(ids == KitBrowser.elements(in: was).compactMap { $0.attributes["id"] }, "\(spec.host) \(drawn)")
                }
            }
        }
    }

    @Test("Text is in no element that says what it is; a time carries no date; a radio button has no class of the kit's and no button is one")
    func nothingLeft() async throws {
        var seen: Set<String> = []
        for spec in Self.sites {
            let own = try await KitSpecs.check(Self.drawn(nil, spec), facts: nil).bodies.filter { !$0.isEmpty }
            for page in own {
                seen.formUnion(Self.tags(page))
                if page.contains("class=\"choice\"") { seen.insert("choice") }
            }
            for page in try await KitSpecs.check(Self.drawn([.text], spec), facts: nil).bodies {
                #expect(Self.tags(page).isDisjoint(with: ["p", "ul", "li", "table", "tr", "td", "th", "dl", "dt", "dd", "h3"]), "\(spec.host): \(Self.tags(page))")
                #expect(!page.contains("</p>") && !page.contains("</td>") && !page.contains("colspan"))
            }
            for page in try await KitSpecs.check(Self.drawn([.times], spec), facts: nil).bodies { #expect(!page.contains("<time") && !page.contains("</time>") && !page.contains("datetime")) }
            for page in try await KitSpecs.check(Self.drawn([.controls], spec), facts: nil).bodies { #expect(!Self.tags(page).contains("button") && !page.contains("class=\"choice\"")) }
        }
        // The sites do show each of them, drawn as the kit draws them.
        #expect(seen.isSuperset(of: ["p", "ul", "li", "table", "tr", "td", "th", "dl", "dt", "dd", "h3", "time", "button", "choice"]), "\(seen)")
    }

    @Test("An element keeps its own classes, ids and labels, and only what a table's cell may say goes")
    func attributes() {
        #expect(KitDrawn.text.redraw(#"<table class="rows" id="rows"><tr><th colspan="2" scope="colgroup">A</th></tr><tr id="row-b" class="x"><td>B</td></tr></table>"#)
                    == #"<div class="grid rows" id="rows"><div class="row"><span class="cell head">A</span></div><div id="row-b" class="row x"><span class="cell">B</span></div></div>"#)
        #expect(KitDrawn.text.redraw(#"<p id="note" data-eval-x="p">a &lt;p&gt; b</p><h3>c</h3>"#) == #"<div class="text" id="note" data-eval-x="p">a &lt;p&gt; b</div><h4>c</h4>"#)
        #expect(KitDrawn.times.redraw(#"<a id="t"><time datetime="2026-12-28T09:00">9am</time></a>"#) == #"<a id="t">9am</a>"#)
        #expect(KitDrawn.controls.redraw(#"<label class="choice" id="c"><button id="b" type="submit">Say &quot;yes&quot;</button>"#)
                    == #"<label class="pick" id="c"><input id="b" type="submit" value="Say &quot;yes&quot;">"#)
    }

    @Test("The file says what it's drawn in, once each, and a name the kit doesn't have is refused")
    func asData() throws {
        var spec = KitSpecs.answer
        spec.drawn = [.times, .text]
        #expect(spec.problems.isEmpty)
        #expect(try JSONDecoder().decode(KitSpec.self, from: JSONEncoder().encode(spec)) == spec)
        for wrong in [[], [KitDrawn.text, .text]] {
            spec.drawn = wrong
            #expect(spec.problems.count == 1, "\(wrong)")
        }
        let text = String(decoding: try JSONEncoder().encode(KitSpecs.answer), as: UTF8.self)
        #expect(!text.contains("drawn"))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(KitSpec.self, from: Data(("{\"drawn\": [\"pictures\"], " + text.dropFirst()).utf8)) }
    }
}
