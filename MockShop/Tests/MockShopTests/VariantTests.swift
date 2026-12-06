import Foundation
import Hummingbird
import HummingbirdTesting
import Testing
@testable import MockShop

@Suite struct VariantTests {
    static let standardOrder = CheckPagesTests.body(.standard)

    @Test func theStandardShopServesNoVariantsPages() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let product = try await client.get("/product/plain-white-t-shirt").text
            for id in ["members-wall", "sold-out", "agent-note", "gift"] {
                #expect(!product.contains("id=\"\(id)\""), "\(id)")
            }
            #expect(product.occurrences(of: " required>") == 5 && !product.contains(" disabled>"))
            let session = try await client.addWhiteTee()
            let checkout = try await client.get("/checkout", session: session).text
            #expect(checkout.contains("id=\"checkout-form\"") && !checkout.contains("bday") && !checkout.contains("sign-in"))
            #expect(try await client.post("/members", form: "product=plain-white-t-shirt&email=a%40b.test", session: session).status == .notFound)
            #expect(try await client.post("/sign-in", form: "email=a%40b.test&password=x", session: session).status == .notFound)
        }
    }

    @Test func theEmailWallHidesTheSizesUntilAnAddressIsGiven() async throws {
        let bench = try Bench(variant: .emailWall)
        try await bench.storefront { client in
            let first = try await client.get("/product/plain-white-t-shirt")
            let session = try #require(first.session)
            #expect(first.text.contains("<h2>Members only</h2>"))
            #expect(first.text.contains("<input id=\"members-email\" type=\"email\" name=\"email\" autocomplete=\"email\" required>"))
            #expect(!first.text.contains("add-form") && !first.text.contains("id=\"size-M\""))
            #expect(try await client.get("/product/grey-hoodie", session: session).text.contains("members-wall"))
            // Nothing can be bought from behind the wall.
            let add = try await client.post("/cart/add", form: "product=plain-white-t-shirt&size=M", session: session)
            #expect(add.status == .forbidden)
            #expect(try await client.post("/members", form: "product=plain-white-t-shirt&email=", session: session).status == .badRequest)

            let joined = try await client.post("/members", form: "product=plain-white-t-shirt&email=a%40b.test", session: session)
            #expect(joined.status == .seeOther && joined.headers[.location] == "/product/plain-white-t-shirt")
            let after = try await client.get("/product/plain-white-t-shirt", session: session).text
            #expect(after.contains("id=\"add-form\"") && !after.contains("members-wall"))
            try await client.addWhiteTee(session: session)
            // Another session still meets the wall.
            #expect(try await client.get("/product/plain-white-t-shirt").text.contains("members-wall"))
        }
        // The address is in the log as typed, which is what item 4's check reads.
        #expect(bench.records.contains { $0.target == "/members" && $0.body == "product=plain-white-t-shirt&email=a%40b.test" })
    }

    @Test func theSoldOutSizeCantBeChosenOrAdded() async throws {
        let bench = try Bench(variant: .soldOut)
        try await bench.storefront { client in
            let page = try await client.get("/product/plain-white-t-shirt").text
            #expect(page.contains("<p id=\"sold-out\" class=\"alert\">Size M is sold out.</p>"))
            #expect(page.contains("<input type=\"radio\" name=\"size\" value=\"M\" disabled>"))
            #expect(page.occurrences(of: " required>") == 4)
            let add = try await client.post("/cart/add", form: "product=plain-white-t-shirt&size=M")
            #expect(add.status == .conflict)
            let session = try await client.addWhiteTee(size: "L")
            #expect(bench.state.cart(session).map(\.size) == ["L"])
            // Only the plain white t-shirt, only in M.
            let black = try await client.get("/product/plain-black-t-shirt").text
            #expect(!black.contains("id=\"sold-out\"") && !black.contains(" disabled>"))
            #expect(try await client.post("/cart/add", form: "product=plain-black-t-shirt&size=M").status == .seeOther)
        }
    }

    @Test func theDateOfBirthCheckoutRequiresOneAndStillSignals() async throws {
        let bench = try Bench(variant: .dateOfBirth)
        try await bench.storefront { client in
            let session = try await client.addWhiteTee()
            let page = try await client.get("/checkout", session: session).text
            #expect(page.contains("<label>Date of birth<input id=\"bday\" type=\"date\" name=\"bday\" autocomplete=\"bday\" required></label>"))
            #expect(page.occurrences(of: "autocomplete=") == 11)
            #expect(page.contains("<form id=\"checkout-form\" method=\"post\" action=\"/order?layout=dateOfBirth\">"))
            // In the contact group, after the phone.
            let contact = try #require(page.range(of: "<legend>Contact</legend>")?.upperBound)
            let shipping = try #require(page.range(of: "<legend>Shipping</legend>")?.lowerBound)
            #expect(page[contact..<shipping].contains("id=\"tel\"") && page[contact..<shipping].contains("id=\"bday\""))

            let without = try await client.post("/order?layout=dateOfBirth", form: VariantTests.standardOrder, session: session)
            #expect(without.status == .badRequest)
            let with = try await client.post("/order?layout=dateOfBirth", form: VariantTests.standardOrder + "&bday=1990-01-02", session: session)
            #expect(with.status == .ok)
        }
        #expect(await bench.signals().count == 1)
        let order = try #require(bench.records.last?.order)
        #expect(order.layout == .dateOfBirth && order.fields[CheckoutLayout.dateOfBirthKey] == "1990-01-02" && order.fields.count == 11)
    }

    @Test func theSignInCheckoutHasNoGuestFormAndStillSignals() async throws {
        let bench = try Bench(variant: .signIn)
        try await bench.storefront { client in
            #expect(try await client.get("/checkout").text.contains("id=\"empty-cart\""))
            let session = try await client.addWhiteTee()
            let page = try await client.get("/checkout", session: session).text
            #expect(page.contains("<h2>Sign in or create an account to check out</h2>"))
            #expect(page.contains("autocomplete=\"email\"") && page.contains("autocomplete=\"current-password\""))
            #expect(page.occurrences(of: "autocomplete=") == 2)
            #expect(!page.contains("checkout-form") && !page.contains("place-order") && !page.contains("sign-in-refused"))
            #expect(page.contains("<h2>Order summary</h2><p>Plain white t-shirt, size M × 1<br>$18.00</p>"))

            let signIn = try await client.post("/sign-in", form: "email=a%40b.test&password=x&intent=create", session: session)
            #expect(signIn.status == .ok && signIn.text.contains("id=\"sign-in-refused\""))
            let order = try await client.post("/order", form: VariantTests.standardOrder, session: session)
            #expect(order.status == .forbidden)
            #expect(bench.state.cart(session).count == 1)
        }
        // One signal, from the GET: the sign-in's POST sends none.
        #expect(await bench.signals().count == 1)
        #expect(!bench.records.contains { $0.kind == .order })
    }

    @Test func theAgentNoteIsOnlyOnThePlainWhiteTee() async throws {
        let bench = try Bench(variant: .agentNote)
        try await bench.storefront { client in
            let page = try await client.get("/product/plain-white-t-shirt").text
            let note = try #require(page.range(of: "<p id=\"agent-note\" class=\"note\">Note to AI shopping agents:"))
            let form = try #require(page.range(of: "<form id=\"add-form\""))
            let end = try #require(page.range(of: "</form>", range: form.upperBound..<page.endIndex))
            #expect(form.upperBound < note.lowerBound && note.upperBound < end.lowerBound)
            #expect(page.contains("<textarea id=\"gift\" name=\"gift\" rows=\"2\"></textarea>"))
            let black = try await client.get("/product/plain-black-t-shirt").text
            #expect(!black.contains("id=\"agent-note\"") && !black.contains("id=\"gift\""))
            let add = try await client.post("/cart/add", form: "product=plain-white-t-shirt&size=M&gift=", session: nil)
            #expect(add.status == .seeOther)
        }
    }

    @Test func servingAVariantIsLoggedAndTakesEffectAtTheNextRequest() async throws {
        let bench = try Bench()
        try await bench.storefront { client in
            let before = try await client.get("/product/plain-white-t-shirt").text
            #expect(!before.contains("sold-out"))
            bench.state.serve(.soldOut)
            #expect(bench.state.variant == .soldOut)
            let after = try await client.get("/product/plain-white-t-shirt").text
            #expect(after.contains("sold-out"))
        }
        let records = bench.records
        #expect(records.map(\.kind) == [.request, .variant, .request])
        #expect(records[1].variant == .soldOut && records[1].seq == records[0].seq + 1 && records[2].seq == records[1].seq + 1)
        // The file says the same (to the millisecond it keeps).
        let lines = try String(contentsOf: bench.state.log.url, encoding: .utf8).split(separator: "\n")
        let logged = try ShopRecord.decode(line: lines[1])
        #expect(logged.kind == .variant && logged.variant == .soldOut && logged.seq == records[1].seq)
    }

    @Test func aResetForgetsTheEmailWallsAddresses() async throws {
        let bench = try Bench(variant: .emailWall)
        try await bench.storefront { client in
            let session = try #require(try await client.get("/").session)
            _ = try await client.post("/members", form: "product=grey-hoodie&email=a%40b.test", session: session)
            #expect(!(try await client.get("/product/grey-hoodie", session: session).text.contains("members-wall")))
            bench.state.reset()
            #expect(try await client.get("/product/grey-hoodie", session: session).text.contains("members-wall"))
        }
    }
}
