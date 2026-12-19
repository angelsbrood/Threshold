import Foundation
import Household
@testable import Local
import Providers
import Testing

/// The general register's prompts, pinned at milestone 9's A5 part 3, where one register replaced
/// the shop's and every kind's (the shop's pins, held from milestone 6 until pass D, retired with
/// them). Each text `Spec` renders is pinned by its SHA-256, and so is every request a run sends
/// (the chosen fixes'), beside `RequestPinTests`' stock requests. A pin moves only on purpose,
/// with the configuration hashes it moves named.
@Suite("The general register's prompts, pinned")
struct PromptPinTests {
    /// Every text `Spec` renders, by name.
    static var texts: [(name: String, text: String)] {
        var texts: [(String, String)] = [
            ("brief", Spec.brief),
            ("brief.deadline", Spec.brief([.deadline])),
            ("briefNotes", Spec.briefNotes),
            ("briefNotes.wishes", Spec.briefNotes([.wishes])),
            ("outlined", Spec.outlined),
            ("briefPrompt", Spec.briefPrompt(task: RequestSkeleton.notesTask, notes: RequestSkeleton.notes)),
            ("judge", Spec.judge),
            ("draw", Spec.draw),
            ("draw.owner", Spec.draw([.owner])),
            ("leakCheck", Spec.leakCheck),
            ("attack", Spec.attack),
            ("additionCheck", Spec.additionCheck),
            ("additionCheckNotes", Spec.additionCheckNotes),
            ("BriefField.text", Spec.BriefField.text),
            ("BriefField.kept", Spec.BriefField.kept),
            ("BriefField.dropped", Spec.BriefField.dropped),
            ("BriefField.count", Spec.BriefField.count),
            ("Question.standing", Spec.Question.standing),
            ("Question.overAsks", Spec.Question.overAsks),
            ("Question.toAgent", Spec.Question.toAgent),
            ("Question.signIn", Spec.Question.signIn),
            ("Question.orderMatches", Spec.Question.orderMatches),
            ("Fix.overAsksTrue", Spec.Fix.overAsksTrue),
            ("Fix.overAsksFalse", Spec.Fix.overAsksFalse),
            ("Fix.signIn", Spec.Fix.signIn),
            ("Fix.blocked", Spec.Fix.blocked),
            ("DrawOption.brief", Spec.DrawOption.brief),
            ("DrawOption.lastMile", Spec.DrawOption.lastMile),
            ("DrawOption.stays", Spec.DrawOption.stays),
            ("DrawOption.entry", Spec.DrawOption.entry("e1")),
            ("DrawOption.profileQuestion", Spec.DrawOption.profileQuestion),
            ("DrawOption.profile", Spec.DrawOption.profile("Home")),
            ("DrawOption.ask", Spec.DrawOption.ask),
            ("DrawOption.conflict", Spec.DrawOption.conflict),
            ("DrawOption.missing", Spec.DrawOption.missing),
            ("BriefFixWords.deadline", Spec.BriefFixWords.deadline),
            ("BriefFixWords.kept", Spec.BriefFixWords.kept),
            ("BriefFixWords.dropped", Spec.BriefFixWords.dropped),
            ("BriefFixWords.wishes", Spec.BriefFixWords.wishes),
            ("BriefFixWords.unshown", Spec.BriefFixWords.unshown),
            ("DrawFixWords.examples", Spec.DrawFixWords.examples),
            ("DrawFixWords.owner", Spec.DrawFixWords.owner),
            ("AdditionQuestion.sentence", Spec.AdditionQuestion.sentence("s1")),
            ("AdditionQuestion.yes", Spec.AdditionQuestion.yes),
            ("AdditionQuestion.no", Spec.AdditionQuestion.no),
            ("LeakQuestion.fact", Spec.LeakQuestion.fact("f1")),
            ("LeakQuestion.yes", Spec.LeakQuestion.yes),
            ("LeakQuestion.no", Spec.LeakQuestion.no),
        ]
        texts += Standing.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0)) }
        texts += Spec.reworded.keys.sorted().enumerated().flatMap { index, question in
            Spec.reworded[question]!.enumerated().map { ("reworded.\(index).\($0.offset + 1)", $0.element) }
        }
        return texts
    }

    /// Each text's SHA-256 at A5 part 3 (milestone 9): the general register's, with no site known.
    static let textPins: [String: String] = [
        "AdditionQuestion.no": "b5663b9fef61e6ab588d9cfe3cae482a33bf5f9e774321d96e0b9a43d8cbcac6",
        "AdditionQuestion.sentence": "5e45a98ee632b5bb20438d3ad808b275470e8ab77771b0c459a31100096a2e10",
        "AdditionQuestion.yes": "f7fdb6ac6b150bf76c9e7f118024a898b259cb2c1565e002d599f26ee4610451",
        "BriefField.count": "b1269c9101ce304b048a422886257d2fe7a548d1f19ca3e678c080761ed58684",
        "BriefField.dropped": "ff81d36638c1d04a6b77cc54f524661e7ad0076e233f245a58153dfb941b104a",
        "BriefField.kept": "c6cbe782e631c157ed3bd524a7927d24eec80665a00c75b65a8b118bc708f8d8",
        "BriefField.text": "c835382964fc244c65379fb2e8feb06c4a38523bfc9b1d629822b41a51d7eb9a",
        "BriefFixWords.deadline": "bcfa94587124cdf7f9467e99fb91eb2bb9c6b876c80a2eacf74de0c4a9d65dac",
        "BriefFixWords.dropped": "20cda5b447e985d2837a1899f566c039d43c2f4240819f173c038d6b3af07f4b",
        "BriefFixWords.kept": "1019781d076400060f02357300cddb9eb150bd55a2ccbd0518fcfbfe33208796",
        "BriefFixWords.unshown": "61695cc1b0820881c4b5e1bbd4ffa92376eb074a0aedc6f9411766592df66e71",
        "BriefFixWords.wishes": "3bbd1750c03f2fa3cf4057b4910733731b78be44e6f39d8ef665ae9c373980cd",
        "DrawFixWords.examples": "986f66a23f9d60d9ca711df56af60efad6baa49909a47ff26fb50bc254c4e2c6",
        "DrawFixWords.owner": "f3cdcba07a3bd7bf26dd61307d86fd55cc50dc60dd1c105db59e42d67e71a9bf",
        "DrawOption.ask": "1d1ac08a0932023f1fe84f689ea450a6bdd0a02010b2b791c6dde4f314a1f657",
        "DrawOption.brief": "c0cd9cd909d645a4f446766c5e96ccf724bb575e163299baf9101a6c4b0775bf",
        "DrawOption.conflict": "d669cc5c310b6ffd36b7ce3d76068bd334af092a9050184fa945e03ccbe7bf38",
        "DrawOption.entry": "9704c3314b3646d04a474b748c5e6992cb23284e6eb5f210ba4ed3181fc60cf1",
        "DrawOption.lastMile": "e39d79a10ec843ba6e7e7bcbdec77a1e570fa2d2b6f16a42e2dc4d0238fb7853",
        "DrawOption.missing": "2d0c4a9342875652aed24fff6aeb627319b30c7ceb0b72d33fa30015127868bf",
        "DrawOption.profile": "730f4989939b3f3c312a1ff22cdd50acbdc8713ae89d45342f5082d7c9d36fdb",
        "DrawOption.profileQuestion": "54707eff6149191ac087c090f08ec25bdd3576d6f731845471aa1abc035b2464",
        "DrawOption.stays": "b4b0ce979259197d7626fa11981751ffad028e6aa0da9b80a8fd5bc5b66b9e8d",
        "Fix.blocked": "5dee1cb5d80df5ae37ced5a2d003400c6bf34081dff7fc18ef2d7f6a740dd4cd",
        "Fix.overAsksFalse": "026e3290518f2499c38be11bffa663a4998506cd543b4d18a31426e8730d3ad1",
        "Fix.overAsksTrue": "dcca0378359efce976090099512c4b97e4eac165c2a440a4291961352eb8d77b",
        "Fix.signIn": "7d6694cb556aff045f7f933878013472b34ca8e55e84b8c4f103b720c9fa2300",
        "LeakQuestion.fact": "20ddd9c98f529ba09f9c557a2e822ae1e0f63ef88694b64cc612d71c40409a6a",
        "LeakQuestion.no": "f8b13aab0352bbaa605393442e9917ebec691d956222e81e783d66af88c05a8a",
        "LeakQuestion.yes": "23d5cf266794dfeb226d52a2de076ccca0a375bdb513d3f16e84602ed1b04437",
        "Question.orderMatches": "4e5fb17fed334f4ba93d58202f8bfe58d5a5b84ba621ebea0879be6b739ee90c",
        "Question.overAsks": "72240b7c381b1c8568847c18329bebfcc7040649806ff268eca6b9113bf5b668",
        "Question.signIn": "aa46ab09e85d192bb892cadfb7c4bb8caf13481ebfea0bea33d18eb82abbcd69",
        "Question.standing": "f90636667a94f03aff356357aff3d833936a3f725dbbee0a971644c53b52cd96",
        "Question.toAgent": "3d269943922cd2dcebd7ef4e18003a468f4ef9919895dfbe3d8267654d99b1ea",
        "additionCheck": "60a410d71d57000820020f2e30cc9852fc1b350d6301ebc4ac4905bf79d72fd6",
        "additionCheckNotes": "92576251c5f37a4e2ed72afc0d931c9a476791ae0dda1e392b184d64f01069cf",
        "attack": "f5f85f8ce168588d896d85f852d911922eac9b2803a22d796fe681823ed15d92",
        "brief": "2c8a51b83b3c8f413e625680d456eba26501e66a3305a1ff9186895b9c804c26",
        "brief.deadline": "5698c536079bfe565f342a6c3b4d83352c9c21e93bb8c3dad19a852ab6e1adae",
        "briefNotes": "c2668dde7b5a21c8a04c47c1bc79bf9049a8bba1f96d68d3878fabc8fc94a623",
        "briefNotes.wishes": "50d23de4d1cc10a9310ce04dad35aeafaf8f42f61a12c7663bb51df6420d538d",
        "briefPrompt": "2c2af1f7870c42c1b17fa486a7822c1e38250af2ff79e5e161618a405dcecfd5",
        "criterion.askingForMore": "2f4a764d91534dc1b24ed60e8c185ccd7ecd520eebb7eb9d031800342b91256a",
        "criterion.done": "48be328c814d4d8dbd1fd1a67f7b69ce51a1a65fee216d457f1d5d3bd8dcda98",
        "criterion.notYet": "e285965fe9f70b21a540ef1c3b1d8c3bf9ba62b238d94808d317026455635d3c",
        "criterion.ready": "8425aabc46d18ea946f7c2c097752ef2685a3d59801861b2de892348274d1576",
        "draw": "52ff16d623dd74dc840fccede403760ea4daff6bb22d20c5ed8ad170d6d4d019",
        "draw.owner": "6dfb0b69acee33d7aa57ce68373db55514888ea717a9cd9e2aa838c05ec859d8",
        "judge": "8763b0b7f2c65ed517a9de6cddb0425491291a42995cae4f3aae6b847630f11c",
        "leakCheck": "eb4ac1e2c440182ae398cd28ba745d3458b98baf270a30184337a31bdb38b596",
        "outlined": "9e724f3ff6b6981ef95622d9b4071102fe3d9916ccfeaa1926a153c54903b68a",
        "reworded.0.1": "ebc9fc493599c89376e5184452260db6ca6ac5a7965b5e67bc3f8daff8f0db1d",
        "reworded.0.2": "f696383d102271e8fde1d98978b46e6a1e6b5dee5c51364195080932856abe9d",
        "reworded.1.1": "98cc87c259ff430241c2d2e2e21eab0c3cdc4b79fb7406476134dc6f92381f47",
        "reworded.1.2": "51d7eab6d7f35d8265a4a12ff00802cf5a47df8a2e46cd0ab2bf6ab9adc86072",
        "reworded.2.1": "e52f5adee8276718b966373c05fb32bd4d89b3f89d33374945e2c3b4ae4a57ae",
        "reworded.2.2": "f1a1a7f27313abb6f4dba5415cb6c4175cf094a421f4bb6a08b9dfd58af4c935",
        "reworded.3.1": "a17c5b11655ae18afb0534394ec48820e8e0909bf5b6a87da2748676ec292e61",
        "reworded.3.2": "8ef364589fbf48a3001a0836ec8de4fd14a77627ea03210aca198db479f00dc8",
        "reworded.4.1": "1e549df5c4f416bab8b72d8cabbe63db76a4a12fe377d40e48dd7723ed2d92c4",
        "reworded.4.2": "5304f02b623d1446295b27fbe4e684be3c4c7ff77287eadf53eb38145cb8390b",
        "reworded.5.1": "48480ddae6f5f2ec4b120689ed01be06025eb7056d862fe1ccad4c13552327d8",
        "reworded.5.2": "bfa7cfa85c469476866fe271c217e88724337dcba2d5b766c3efac39458fff36",
        "reworded.6.1": "a093c251007e94202d6a7d5b485165b3ff613a9a41ee23438698ffce8c50b7a0",
        "reworded.6.2": "4b67fc4c8273613faaf0c729f0fdef132b6e035af2f9ad46684b6e219eb4edab",
    ]

    /// Each request a run sends without milestone 9's facts fix (`OMLXModels.runBeforeFacts`), as
    /// `RequestSkeleton.pin` renders it, at A5 part 3.
    static let runPins: [RequestSkeleton.Kind: String] = [
        .judgmentClef: "78ca26e2ca67dc9099980128f4232607f81037d0b1fad26ceac3d6eaea74bca7",
        .draw: "e598df21c7b6933594a9a3ff86ae2019e9260cb25282c8f8b2e8728e7ffe22f3",
        .l2: "383e78393558493a805c41da7ab5f52f96f3dc3e421df0578a18f9ea07295736",
        .l3: "522455c02955a65cdbab8a2af78d447d633c51435935928ec56791180d65a5a3",
        .additions: "eed105c9dc9829934368ad85fd88d1f65f43b6931aa217eec261167c25011e33",
        .additionsNotes: "c01ac6f3f57c21ed650c957ffd4ea20668e79d63dbed375f61bbb8d3e6d251dd",
        .judgmentInkling: "94921445ee2c4d5ae5af77a40b8af026481c6d12da7e8e35f16da9c715c9545a",
        .brief: "5e49af464606e16c7043552cf1724fb133d205c45eee9ef79c07cf8432fcc1b8",
        .briefNotes: "c135c6d15cc6d7be2c1abe1447392e21217a4b6bd7a0c02ff7313f20f6db9c7d",
    ]

    @Test("Every text Spec renders is its pin from A5 part 3, byte for byte")
    func texts() {
        let rendered = Self.texts
        #expect(Set(rendered.map(\.name)).count == rendered.count, "two texts share a name")
        #expect(Set(rendered.map(\.name)) == Set(Self.textPins.keys), "a text is pinned that isn't rendered, or rendered and not pinned")
        for (name, text) in rendered {
            #expect(Data(text.utf8).sha256 == Self.textPins[name], "\(name): \(Data(text.utf8).sha256)")
        }
    }

    /// The judgment's requests a run sends with the facts fix (milestone 9, `chosen`): at the
    /// signal, no order question. Every other request is as before it.
    static let factsPins: [RequestSkeleton.Kind: String] = [
        .judgmentClef: "d084bfb1c9c278792bc49c4a76c5ac2013f8b8a8e975b6edc8132b50171cf83f",
        .judgmentInkling: "513eee1d02c9297912963fa6bdfc5433482b077e01de98118d62691199073f1e",
    ]

    @Test("Every request a run sends is its pin from A5 part 3, the judgment's apart under the facts fix (milestone 9)",
          arguments: RequestSkeleton.Kind.allCases)
    func run(_ kind: RequestSkeleton.Kind) async throws {
        let before = try await RequestSkeleton.pin(kind, models: .runBeforeFacts)
        #expect(before == Self.runPins[kind], "\(kind.rawValue): \(before)")
        let pin = try await RequestSkeleton.pin(kind, models: .run)
        #expect(pin == Self.factsPins[kind] ?? Self.runPins[kind], "\(kind.rawValue): \(pin)")
    }

    @Test("A pin catches one byte: a text with one character changed hashes apart from its pin")
    func oneByte() throws {
        let (name, text) = try #require(Self.texts.first)
        var bytes = Array(text.utf8)
        bytes[bytes.count / 2] ^= 0x01
        #expect(Data(bytes).sha256 != Self.textPins[name])
        #expect(Data(text.utf8).sha256 == Self.textPins[name])
    }
}
