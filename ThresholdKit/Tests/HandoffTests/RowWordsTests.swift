import CleanRoom
import Fields
import Foundation
@testable import Handoff
import Testing

/// The words a page puts beside a box and not in its label, a price above all (milestone 9; the planner, 2026-12-26), read
/// on made-up pages in WebKit: on the last page, in what's agreed to, and in a form held on the way.
@Suite("The words of a box's row", .serialized)
@MainActor
struct RowWordsTests {
    /// One layout: its form's boxes, the one that's looked at by the id `x`, and how the sheet is to name it.
    struct Row: Sendable, CustomTestStringConvertible {
        var name: String
        var html: String
        var said: String
        var testDescription: String { name }
        init(_ name: String, _ html: String, _ said: String) { (self.name, self.html, self.said) = (name, html, said) }
    }

    nonisolated static let rows = [
        Row("a row each", "<div><label><input type=checkbox checked id=x> Towel hire</label><span>$6 a month</span></div><div><label><input type=checkbox> Locker</label><span>$4</span></div>", "Towel hire, $6 a month"),
        Row("a line each", "<label><input type=checkbox checked id=x> Towel hire</label> <span>$6</span> <button type=button>What's this?</button><br><label><input type=checkbox> Locker</label> <span>$4</span><br>", "Towel hire, $6"),
        Row("a card with its price further down", "<div><label><input type=checkbox checked id=x> Towel hire</label><p>$6</p></div><div><label><input type=checkbox> Locker</label><p>$4</p></div>", "Towel hire, $6"),
        Row("another box on its line, and nothing beside either", "<label><input type=checkbox checked id=x> Towel hire, $6</label> <label><input type=checkbox> Locker, $4</label>", "Towel hire, $6"),
        Row("under it, two lines down", "<label><input type=checkbox checked id=x> Towel hire</label><br><small>Fresh every day</small><br><small>$6 a month</small><br><label><input type=checkbox> Locker</label><br><small>$4</small>",
            "Towel hire, Fresh every day $6 a month"),
        Row("two on a line, each before its price", "<label><input type=checkbox checked id=x> Towel hire</label> $6 <label><input type=checkbox> Locker</label> $4", "Towel hire, $6"),
        Row("the last of three on a line", "<label><input type=checkbox> Robe</label> $2 <span>a day</span> <label><input type=checkbox> Locker</label> $4 <label><input type=checkbox checked id=x> Towel hire</label> <b>$6</b> a month", "Towel hire, $6 a month"),
        Row("two on a line, each after its price", "$6 <label><input type=checkbox checked id=x> Towel hire</label> $4 <label><input type=checkbox> Locker</label>", "Towel hire, $6"),
        Row("two on a line and words before them, so whose is whose can't be told", "Extras: <label><input type=checkbox checked id=x> Towel hire</label> $6 <label><input type=checkbox> Locker</label> $4", "Towel hire (Extras: Towel hire $6 Locker $4)"),
        Row("two on a line and one price between them", "<label><input type=checkbox checked id=x> Towel hire</label> $6 <label><input type=checkbox> Locker</label>", "Towel hire (Towel hire $6 Locker)"),
        Row("two on a line and one price after both", "<label><input type=checkbox checked id=x> Towel hire</label> <label><input type=checkbox> Locker</label> $6 each", "Towel hire (Towel hire Locker $6 each)"),
        Row("two on a line over one line for both", "<div style='display:grid;grid-template-columns:200px 200px'><label><input type=checkbox checked id=x> Towel hire</label><label><input type=checkbox> Locker</label><span style='grid-column:1/3'>$6 a month for each of them, for as long as you're with us</span></div>", "Towel hire (Towel hire Locker $6 a month for each of them, for as long as you're with us)"),
        Row("a price between two, the first with a note further down", "<label><input type=checkbox checked id=x aria-describedby=h> Towel hire</label> $6 <label><input type=checkbox> Locker</label><br><br><p id=h>Bring a towel</p>", "Towel hire (Towel hire $6 Locker Bring a towel)"),
        Row("two on a line and a price that reaches under both", "<div style='display:grid;grid-template-columns:200px 200px'><label><input type=checkbox checked id=x> Towel hire</label><label><input type=checkbox> Locker</label><span>$6 each day for as long as it is used by you or by</span><i></i><b>$4</b><i></i></div>", "Towel hire (Towel hire Locker $6 each day for as long as it is used by you or by $4)"),
        Row("one box right under the other's words", "<div style='display:grid;grid-template-columns:120px 80px 120px 80px'><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span><label><input type=checkbox> Locker</label><span>$4</span><i></i><small>a month</small><i></i><small>a day</small></div>", "Towel hire, $6 a month"),
        Row("two on a line, the price of the first told as the other's", "<label><input type=checkbox checked id=x> Towel hire</label> <span id=h>$6</span> <label><input type=checkbox aria-describedby=h> Locker</label> $4", "Towel hire (Towel hire Locker $4)"),
        Row("two over their prices, and one line for both", "<div style='display:grid;grid-template-columns:200px 200px'><label><input type=checkbox checked id=x> Towel hire</label><label><input type=checkbox> Locker</label><span>$6</span><span>$4</span><small style='grid-column:1/3'>Each month for as long as you're a member, and not once a year</small></div>", "Towel hire (Towel hire Locker $6 $4 Each month for as long as you're a member, and not once a year)"),
        Row("a price of its own row that's drawn past the other box", "<div style='display:flex'><div style='display:contents'><label><input type=checkbox checked id=x> Towel hire</label><span style='order:3'>$6</span></div><span style='order:1'>Fresh</span><div style='display:contents'><label style=order:2><input type=checkbox> Locker</label><span style='order:4'>$4</span></div></div>", "Towel hire (Towel hire $6 Fresh Locker $4)"),
        Row("one under the other, a price beside both and a note on the first", "<div style='position:relative;height:60px'><label style='position:absolute;left:0px;top:0px'><input type=checkbox checked id=x aria-describedby=h> Towel hire</label><label style='position:absolute;left:0px;top:20px'><input type=checkbox> Locker</label><span style='position:absolute;left:220px;top:0px;width:70px'>$6 a month for each</span></div><p id=h>Bring a towel</p>", "Towel hire (Towel hire Locker $6 a month for each Bring a towel)"),
        Row("two on a line with their prices, and more under each", "<div style='display:grid;grid-template-columns:120px 80px 120px 80px'><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span><label><input type=checkbox> Locker</label><span>$4</span><small>Fresh</small><i></i><small>Big</small></div>", "Towel hire, $6 Fresh"),
        Row("two over their prices", "<div style='display:grid;grid-template-columns:200px 200px'><label><input type=checkbox checked id=x> Towel hire</label><label><input type=checkbox> Locker</label><span>$6</span><span>$4</span></div>",
            "Towel hire, $6"),
        Row("a table", "<table><tr><td><input type=checkbox checked id=x aria-label='Towel hire'></td><td>Towel hire</td><td>$6</td></tr><tr><td><input type=checkbox aria-label=Locker></td><td>Locker</td><td>$4</td></tr></table>",
            "Towel hire $6"),
        Row("a grid with no rows of its own", "<div style='display:grid;grid-template-columns:200px 100px'><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span><label><input type=checkbox> Locker</label><span>$4</span></div>", "Towel hire, $6"),
        Row("cards side by side", "<div style='display:flex'><div><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span></div><div><label><input type=checkbox> Locker</label><span>$4</span></div></div>", "Towel hire, $6"),
        Row("a tag beside it, the price farther off", "<div style='display:flex'><div><label><input type=checkbox checked id=x> Towel hire</label><em>Popular</em></div><div><b>$6</b></div></div><div><label><input type=checkbox> Locker</label></div>", "Towel hire, Popular $6"),
        Row("the form's only box", "<h2>Extras</h2><p>Make your visit better.</p><div><label><input type=checkbox checked id=x> Towel hire</label> <span>$6</span></div><p>Total $60</p>", "Towel hire, $6"),
        Row("words nobody sees", "<div><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span><span style='display:none'>Please tick this</span><span style='visibility:hidden'>Or this</span><span style='opacity:0'>Or that</span></div><div><input></div>", "Towel hire, $6"),
        Row("a box only its label is drawn for", "<div><input type=checkbox checked id=x style='display:none'><label for=x>Towel hire</label><span>$6</span></div><div><input></div>", "Towel hire, $6"),
        Row("a box in a long part of the page", "<section><h2>Extras</h2><p>\(String(repeating: "Make your visit better with these. ", count: 8))</p><div><label><input type=checkbox checked id=x> Towel hire</label><span>$6</span></div></section><section><input></section>",
            "Towel hire, $6"),
        Row("the site's note on it", "<label for=x>Towels</label><input type=number id=x value=2 aria-describedby=h><span id=h>$6 each</span><br><label>Name <input></label>", "Towels, $6 each"),
        Row("a note on another box of its line, which is told whose it is", "<label><input type=checkbox checked id=x> Towel hire</label> $6 <label><input type=checkbox aria-describedby=h> Locker</label> <span id=h>Bring a lock</span>", "Towel hire, $6"),
        Row("a menu", "<div><label>Towels <select id=x><option>None</option><option selected>Two</option></select></label><span>$6 each</span></div><div><input></div>", "Towels, $6 each"),
        Row("a price in its label already", "<label><input type=checkbox checked id=x> Towel hire, $6</label><br><label><input type=checkbox> Locker</label><p>Total $60</p><button>Book</button>", "Towel hire, $6"),
        Row("its price said twice", "<div><input type=checkbox checked id=x aria-label='Towel hire $6'><span>$6</span></div><div><input></div>", "Towel hire $6"),
        Row("a sentence", "<div><label><input type=checkbox checked id=x> Add towel hire.</label><span>$6 a month</span></div><div><input></div>", "Add towel hire. $6 a month"),
        Row("a box that isn't inside its form", "<input type=hidden name=k></form><div><label><input type=checkbox checked id=x form=f> Towel hire</label><span>$6</span></div><div><input form=f></div><form>", "Towel hire, $6"),
    ]

    /// What the last page's form has set, by its words.
    private func set(_ page: FormHoldTests.Page, rowWords: Bool = true) async throws -> [AlreadySet] {
        let text = try #require(try await page.page("return JSON.stringify((\(SetControls.ofForm(rowWords: rowWords))).call(document.getElementById('f')))") as? String)
        return try #require(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).array).map { try SetControls.read($0, controls: []) }
    }

    @Test("What the last page has set stands on the sheet with the words of its own row, and with the whole row's where code can't tell whose they are", .timeLimit(.minutes(1)), arguments: rows)
    func lastPage(_ row: Row) async throws {
        let page = try await FormHoldTests.Page("<form id=f style='font:16px sans-serif;width:800px'>\(row.html)</form>")
        let said = try await set(page).map(\.label)
        #expect(said.first == row.said && said.count == 1, "\(said)")
    }

    @Test("A choice's words are its own button's, a drawn box's too; one with no words of its own stays without, and a detail's row isn't read", .timeLimit(.minutes(1)))
    func kinds() async throws {
        let page = try await FormHoldTests.Page("""
            <form id=f><fieldset><legend>Delivery</legend><div><label><input type=radio name=d checked> Courier</label><span>$14</span></div><div><label><input type=radio name=d> Post</label><span>$3</span></div></fieldset>
            <div><div role=switch aria-checked=true>Gift wrap</div><span>$4</span></div><div><div role=switch aria-checked=false>Ribbon</div><span>$2</span></div>
            <div><input type=checkbox checked><span>$9</span></div><div><label>Email <input type=email value="wren@example.com"></label><span>We never share it</span></div></form>
            """)
        let set = try await set(page)
        #expect(set.map(\.label) == ["Delivery", "", "Email", "Gift wrap, $4"], "\(set)")
        #expect(set.map { $0.own?.label } == ["Delivery", nil, nil, "Gift wrap"], "only where the row adds something, and never a detail's")
        #expect(set.first?.state == .chosen("Courier, $14") && set.map(\.line).map { $0 == nil } == [false, true, true, false], "\(set)")
    }

    @Test("What the site wants agreed to has its row's words as well, and is ticked only while they're the same", .timeLimit(.minutes(1)))
    func agreed() async throws {
        let page = try await FormHoldTests.Page("<form id=f><div><label><input type=checkbox required id=x> I want the cover</label><b id=price>$12 a month</b></div><div><input type=checkbox required><span>$9</span></div></form>")
        func controls(_ body: String) async throws -> String? { try await page.page("const list = (\(DevToolsFormPage.controlsOfForm)).call(document.getElementById('f')); " + body) as? String }
        #expect(try await controls("return JSON.stringify((\(DevToolsFormPage.describeControls(rowWords: true))).call(list).map(c => c.agreement))") == "[\"I want the cover, $12 a month\",null]")
        func tick() async throws -> String? { try await controls("return `${(\(DevToolsFormPage.tick(rowWords: true))).call(list[0], 'I want the cover, $12 a month')} ${list[0].checked}`") }
        try await page.page("price.textContent = '$21 a month'")
        #expect(try await tick() == "false false", "it costs something else by now")
        try await page.page("price.textContent = '$12 a month'")
        #expect(try await tick() == "true true")
    }

    @Test("Without the switch a last page's lines, what it wants agreed to and what's ticked are the boxes' own words, whatever stands beside them", .timeLimit(.minutes(1)))
    func off() async throws {
        let page = try await FormHoldTests.Page("""
            <form id=f><div><label><input type=checkbox checked> Towel hire</label><span>$6</span></div><fieldset><legend>Delivery</legend><div><label><input type=radio name=d checked> Courier</label><span>$14</span></div><div><label><input type=radio name=d> Post</label></div></fieldset>
            <div><label>Towels <input type=number value=2 aria-describedby=h></label><span id=h>$6 each</span></div><div><label>Size <select><option selected>M</option></select></label><span>$2 more</span></div>
            <div><div role=switch aria-checked=true>Gift wrap</div><span>$4</span></div><div><label><input type=checkbox required id=x> I want the cover</label><b>$12 a month</b></div></form>
            """)
        let bare = try await set(page, rowWords: false), whole = try await set(page)
        #expect(bare.map(\.label) == ["Towel hire", "Delivery", "Towels", "Size", "Gift wrap"] && bare.map(\.state) == [.on, .chosen("Courier"), .holds("2"), .chosen("M"), .on], "\(bare)")
        #expect(whole.map(\.label) == ["Towel hire, $6", "Delivery", "Towels, $6 each", "Size, $2 more", "Gift wrap, $4"] && whole.map(\.state) == [.on, .chosen("Courier, $14"), .holds("2"), .chosen("M"), .on], "\(whole)")
        // What the site's own record can call each is kept beside it, in the same reading.
        #expect(bare.allSatisfy { $0.own == nil } && whole.map(\.own) == bare.map { .init(label: $0.label, state: $0.state) } && whole.map(\.ownLine) == bare.map(\.line), "\(whole)")
        let agreed = "(list => [(\(DevToolsFormPage.describeControls(rowWords: false))).call(list).map(c => c.agreement).filter(a => a), (\(DevToolsFormPage.tick(rowWords: false))).call(x, 'I want the cover, $12 a month'), (\(DevToolsFormPage.tick(rowWords: false))).call(x, 'I want the cover')])"
        #expect(try await page.page("return JSON.stringify(\(agreed)((\(DevToolsFormPage.controlsOfForm)).call(document.getElementById('f'))))") as? String == "[[\"I want the cover\"],false,true]")
    }

    @Test("A form held on the way has the row's words for the sheet alone: what home reads a box by stays the site's question, and where the row adds nothing there's none", .timeLimit(.minutes(1)))
    func held() async throws {
        let page = try await FormHoldTests.Page("""
            <form action="/ask"><div><label><input type=checkbox name=a> Towel hire</label><span>$6</span></div><fieldset><legend>Delivery</legend><div><label><input type=radio name=d> Courier</label><span>$14</span></div><div><label><input type=radio name=d> Post</label></div></fieldset>
            <div><label>Lockers <input type=number name=n aria-describedby=h></label><span id=h>4 at most</span><span>$4 each</span></div><div><label>Size <select name=s><option>M</option></select></label></div>
            <div><label>Notes <input name=w></label><span>For the desk</span></div><div><label>Email <input type=email name=e></label><span>We never share it</span></div>
            <div><label>Postcode <input name=p inputmode=numeric autocomplete=postal-code></label><span>5 figures</span></div><button id=go>Next</button></form>
            """)
        try await page.page("go.click()")
        let boxes = try #require(try await page.held()).boxes
        #expect(boxes.map(\.asks?.question) == ["Towel hire", "Delivery", "Lockers (4 at most)", "Size", "Notes", "Email", "Postcode"], "\(boxes.map(\.asks))")
        #expect(boxes.map(\.onSheet) == [FormBox("Towel hire, $6", .tick), FormBox("Delivery", .list, answers: ["Courier, $14", "Post"]), FormBox("Lockers (4 at most) $4 each", .number), nil, nil, nil, nil], "\(boxes.map(\.onSheet))")
        #expect(boxes[1].asks?.answers == ["Courier", "Post"] && boxes.allSatisfy { $0.alone == nil })
    }

    @Test("Where code can't tell whose the words of a line are, the box is called by its own label for whoever reads what it has set, and the sheet still has all of them", .timeLimit(.minutes(1)))
    func alone() async throws {
        let page = try await FormHoldTests.Page("""
            <form action="/ask"><div><label><input type=checkbox name=a checked> Towel hire</label> $6 <label><input type=checkbox name=b> Locker</label></div>
            <div><label><input type=checkbox name=c checked> Robe</label> $2 <label><input type=checkbox name=d> Mat</label> $3</div>
            <div><span role=switch aria-checked=true>Gift wrap</span> $4 <span role=switch aria-checked=false>Ribbon</span></div><button id=go>Next</button></form>
            """)
        try await page.page("go.click()")
        let form = try #require(try await page.held())
        #expect(form.boxes.map(\.alone) == [FormBox("Towel hire", .tick), FormBox("Locker", .tick), nil, nil], "\(form.boxes)")
        #expect(form.boxes[0].onSheet?.question == "Towel hire (Towel hire $6 Locker)" && form.boxes[2].onSheet?.question == "Robe, $2", "\(form.boxes)")
        #expect(form.drawn.map(\.alone) == [FormBox("Gift wrap", .tick), FormBox("Ribbon", .tick)] && form.drawn[0].onSheet?.question.contains("$4") == true, "\(form.drawn)")
    }

    @Test("What a held form's site had set, whatever kind of box it is, is told from what somebody changed since; the site's own switches are read too", .timeLimit(.minutes(1)))
    func setOnTheWay() async throws {
        let page = try await FormHoldTests.Page("""
            <form action="/ask"><fieldset><legend>Extras</legend><div><label><input type=checkbox name=a checked> Towel hire</label><span>$6</span></div><div><label><input type=checkbox name=b> Robe</label></div></fieldset>
            <fieldset><legend>Delivery</legend><div><label><input type=radio name=d checked> Courier</label></div><div><label><input type=radio name=d id=post> Post</label></div></fieldset>
            <div><label>Size <select name=s><option value="">Pick one</option><option>M</option></select></label></div><div><label>Colour <select name=c><option>Red</option><option>Blue</option></select></label></div>
            <div><label>Seats <input type=number name=n value=2></label></div><div><label>Note <input name=w></label></div><div><label>Woods <select name=o multiple><option selected>Oak</option><option>Elm</option><option selected>Ash</option></select></label><span>$3 each</span></div>
            <div><label>Shade <input type=color name=m value="#336699"></label></div><div><label>Email <input type=email name=e value="wren@example.com"></label></div><input type=hidden name=t value=k3>
            <div style="display:none"><label><input type=checkbox name=h checked> Cover, $9</label></div>
            <div><div role=switch aria-checked=true id=wrap>Gift wrap</div><span>$4</span></div><div><div role=switch aria-checked=false>Ribbon</div><span>$2</span></div>
            <div role=radiogroup aria-label="Pay"><div role=radio aria-checked=true aria-disabled=true>Now</div><div role=radio aria-checked=true aria-labelledby=l>x</div><b id=l>Later</b></div><button id=go>Next</button></form>
            """)
        try await page.page("post.click(); document.forms[0].n.value = 3; go.click()")
        let form = try #require(try await page.held()), boxes = form.boxes
        #expect(boxes.map(\.wasSet) == [true, false, true, false, true, true, false, true, true, true, true], "\(boxes)")
        #expect(boxes.map(\.isSites) == [true, true, false, true, true, false, true, true, true, true, true], "\(boxes)")
        #expect(boxes.map(\.holds) == [.tick, nil, .answer(1), nil, .answer(0), .text("3"), nil, .text("Oak, Ash"), .text("#336699"), .text(""), .tick], "\(boxes)")
        #expect(boxes[0].heading == "Extras" && boxes[0].asks?.question == "Extras: Towel hire" && boxes[0].onSheet?.question == "Extras: Towel hire, $6" && boxes[2].heading.isEmpty)
        #expect(boxes[7].asks == nil && boxes[7].onSheet == FormBox("Woods, $3 each", .words) && boxes[8].onSheet == FormBox("Shade", .words) && !boxes[10].isShown && boxes[10].asks?.question == "Cover, $9")
        #expect(!"\(form)".contains("wren@") && !"\(form)".contains("k3"), "no detail's box and no hidden one is read")
        #expect(form.drawn.map(\.onSheet) == [FormBox("Gift wrap, $4", .tick), FormBox("Ribbon, $2", .tick), FormBox("Pay", .list, answers: ["Now"]), FormBox("Pay", .list, answers: ["Later"])], "\(form.drawn)")
        #expect(form.drawn.map(\.holds) == [.tick, nil, nil, .answer(0)] && form.drawn.allSatisfy { $0.isSites && $0.wasSet && $0.asks == nil } && form.drawn.map(\.place) == [11, 12, 13, 14], "\(form.drawn)")
        // One that was pressed is the site's no more, and neither is one whose own words were.
        _ = try await page.hold("hold.touch([document.getElementById('wrap'), document.getElementById('l'), window])")
        #expect(try await page.held()?.drawn.map(\.isSites) == [false, true, true, false])
    }
}
