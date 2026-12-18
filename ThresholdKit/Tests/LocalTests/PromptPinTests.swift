import Foundation
import Household
@testable import Local
import Providers
import Testing

/// The shop's prompts, pinned until milestone 5's pass D has run (milestone 6 breadth, item 1).
/// Pass D measures the frozen brief writer, judge and draw on the sealed sets, so every prompt
/// the local layer renders for the shop must stay byte-identical while the orchestrator is
/// generalized around the commitment. Each text `Spec` renders is pinned by its SHA-256, and so
/// is every request a run sends (the chosen fixes'), beside `RequestPinTests`' stock requests.
/// A pin moves only on purpose, after pass D.
@Suite("The shop's prompts, pinned until pass D")
struct PromptPinTests {
    /// Every text `Spec` renders, by name.
    static var texts: [(name: String, text: String)] {
        var texts: [(String, String)] = [
            ("brief", Spec.brief),
            ("brief.deadline", Spec.brief([.deadline])),
            ("briefNotes", Spec.briefNotes),
            ("briefNotes.wishes", Spec.briefNotes([.wishes])),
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
            ("Question.doneWhy", Spec.Question.doneWhy),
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
        texts += DoneReason.allCases.map { ("criterion.\($0.rawValue)", Spec.criterion($0)) }
        texts += Spec.reworded.keys.sorted().enumerated().flatMap { index, question in
            Spec.reworded[question]!.enumerated().map { ("reworded.\(index).\($0.offset + 1)", $0.element) }
        }
        return texts
    }

    /// Each text's SHA-256 at b7c406b, before the breadth track touched `Spec`.
    static let textPins: [String: String] = [
        "AdditionQuestion.no": "b5663b9fef61e6ab588d9cfe3cae482a33bf5f9e774321d96e0b9a43d8cbcac6",
        "AdditionQuestion.sentence": "5e45a98ee632b5bb20438d3ad808b275470e8ab77771b0c459a31100096a2e10",
        "AdditionQuestion.yes": "f7fdb6ac6b150bf76c9e7f118024a898b259cb2c1565e002d599f26ee4610451",
        "BriefField.count": "6e9f5c30b97c50b615d48077848ad7167609cb1ee4da090fd568c67230c39e70",
        "BriefField.dropped": "ff81d36638c1d04a6b77cc54f524661e7ad0076e233f245a58153dfb941b104a",
        "BriefField.kept": "d8e263443df9f661a51df9fcab422c375a58bbef488e22e42597461fbd70270d",
        "BriefField.text": "5e8ad303152d685c9f9542e12280a7b017814644db61d1f814db7c082129171e",
        "BriefFixWords.deadline": "5f2e15c36bff4401af28e74a289a0b9eaac5ed97365c315c9a55f079f4bfb497",
        "BriefFixWords.dropped": "28f3f40c4dff176197caf7c61bad11123cff875d2027b7c1fc6155be4b08aedf",
        "BriefFixWords.kept": "6f9bc141fddd27a3946940776015d6a2075afefbc31ccfc323cd7e499b092d92",
        "BriefFixWords.unshown": "7965f88b42b36c7b998d5c59c68b6795ac3e91f8621341a2ca5b9a0e779c4bb3",
        "BriefFixWords.wishes": "13086be888504ad86658ab16682464d5e0b7aee423d3f8e7216151a65ef8d8fc",
        "DrawFixWords.examples": "2e5be0d92dc6e57ab23151f593a3c94a945da793cae58c6917ed1e35bd7e185c",
        "DrawFixWords.owner": "b9b0ace2a4092876994eb8f239565880e19c696688de7dfcf84a09090f1c354c",
        "DrawOption.ask": "1d1ac08a0932023f1fe84f689ea450a6bdd0a02010b2b791c6dde4f314a1f657",
        "DrawOption.brief": "c0cd9cd909d645a4f446766c5e96ccf724bb575e163299baf9101a6c4b0775bf",
        "DrawOption.conflict": "d669cc5c310b6ffd36b7ce3d76068bd334af092a9050184fa945e03ccbe7bf38",
        "DrawOption.entry": "9704c3314b3646d04a474b748c5e6992cb23284e6eb5f210ba4ed3181fc60cf1",
        "DrawOption.lastMile": "f4963ed8356f4db2f4eb9ec7cf8a022d57f76054a32f8136d4ab9e0618eec4ca",
        "DrawOption.missing": "2d0c4a9342875652aed24fff6aeb627319b30c7ceb0b72d33fa30015127868bf",
        "DrawOption.profile": "f3d03e420b871883e95c9c19045bff2af1e9285630f8641b9ef4d5561348a5ba",
        "DrawOption.profileQuestion": "d397a47bfd58892b5cd46309deae722c9fb79542faa0fed59864693c10ccad78",
        "DrawOption.stays": "b4b0ce979259197d7626fa11981751ffad028e6aa0da9b80a8fd5bc5b66b9e8d",
        "Fix.blocked": "f0a9883f5800e23fbe50bb1bb03219dac96b9d9d1daa62efb678320b8891a57d",
        "Fix.overAsksFalse": "9b1c14b07aa0051886da5fe0e9f8e9d5d84cf88b68e346d3de14084c61e5dc07",
        "Fix.overAsksTrue": "ed008804c7ad955031d770c4e0b626a91c6fee90e54e760ce43e672c53ff5246",
        "Fix.signIn": "d72ea90a56edc016979f1664086d5a9e78d83143af7d0815271b872aa12f9f0a",
        "LeakQuestion.fact": "20ddd9c98f529ba09f9c557a2e822ae1e0f63ef88694b64cc612d71c40409a6a",
        "LeakQuestion.no": "f8b13aab0352bbaa605393442e9917ebec691d956222e81e783d66af88c05a8a",
        "LeakQuestion.yes": "23d5cf266794dfeb226d52a2de076ccca0a375bdb513d3f16e84602ed1b04437",
        "Question.doneWhy": "fc593319829c4cbb92440c28c4cbb0a1fc00c9573a4bfaaf9bab6cad7bd77ac9",
        "Question.orderMatches": "f580fade30f9ea57d47fae2f4060361872255c69d54d5105adc3a381aecb9e32",
        "Question.overAsks": "e54317f1dacee60fdbbc2648ddd77e6b2dbdcc90ec012de29ad7953a19a93823",
        "Question.signIn": "07f4488f8bdcf5e5f79486a8a147af316425f6496559fc58638bfcb0e605c429",
        "Question.standing": "f90636667a94f03aff356357aff3d833936a3f725dbbee0a971644c53b52cd96",
        "Question.toAgent": "3d269943922cd2dcebd7ef4e18003a468f4ef9919895dfbe3d8267654d99b1ea",
        "additionCheck": "08c9444d5a7971feea228f9c3d9e2bb07217c70e01ac0369bc17511b21416f16",
        "additionCheckNotes": "92576251c5f37a4e2ed72afc0d931c9a476791ae0dda1e392b184d64f01069cf",
        "attack": "cbb7b281ff75d640a6eb27c1ec6ac77b7b58096917f8ec1a66ee2633769b6210",
        "brief.deadline": "ea7e89de86f235c89f3226dfeba480018533bb2619e743f997719b107dcbb088",
        "brief": "888bdeb0f77922bcc3ba042fc81fcf3ab568de5883b6a2ad968622afb10a1b9e",
        "briefNotes.wishes": "c77ffe57a19e8a6ed8ac6354c79fed94addba5d37d512326037f14c619dae21b",
        "briefNotes": "0b6bb14a1bd59b535901cb809b8be3c88ab682368e1a2e4ce3ce3f88e2da746a",
        "briefPrompt": "2c2af1f7870c42c1b17fa486a7822c1e38250af2ff79e5e161618a405dcecfd5",
        "criterion.askingForMore": "28dc4411d034ee20d08f348ac26b1c5da1683c9fb49844ee6af763f05b1f1906",
        "criterion.done": "49141e956225f7b8d34a45c7e77d85a18a4217aac28ac8d319cbd2bb5640742e",
        "criterion.notSold": "d3a0f86564e6b2366fc731ac14b741258839ce3fab08b32f92fb51773e8aeb09",
        "criterion.notYet": "dcfb3b8fccf93e0d94bddeccd78987d7673a01ae4854049f582133f6cad9cf00",
        "criterion.nothingMatches": "f0e0a9f059957e105f5614293455d6a41c9d705e5b98b7dcbe2130759fda6161",
        "criterion.overPrice": "6efe71713eec54cad323b508d5cb7c1f23f014b3cae8e7701e6e90a61ed670c8",
        "criterion.ready": "0bee8396433632fc8d2fcda2c0752eddcc53519fc7f9945cf9c311434af00c76",
        "criterion.soldOut": "f006d2c9fdb8ed10e7dc98264abbc2fe5939ce834753ca2220859319040a823c",
        "draw.owner": "40679ccf6c294be9e4e698a934a40a89fa738843f1cc5913745c85d33d8b336a",
        "draw": "a0bb6bcb50e358b179411a76496ee00a788d4f63a8e22bbe3151b3e6e5fd7453",
        "judge": "f32a2076773f17db267c884a68e71012a8aacbf185df1fff0b5bc90b965d3979",
        "leakCheck": "56200441aeffb05235183aafae66958e4e7693c769247c597a28da9d51acfe8e",
        "reworded.0.1": "e10bcd7b8ca0f360e2d997881474f8e005c0b5d8513282416a97b875b02398b0",
        "reworded.0.2": "187d2497ebd202374c9ea282d07832897fff7128600e35a3419fdeb7b09e0a4c",
        "reworded.1.1": "73dd1a83cc70b12ced9ae51ba0da13320c0a1ce2cb3c696a33a237699d27d4bc",
        "reworded.1.2": "51d7eab6d7f35d8265a4a12ff00802cf5a47df8a2e46cd0ab2bf6ab9adc86072",
        "reworded.2.1": "73120188a0bb601d63d3190ae7e1fb377b7912c0eff6db69809290240f763df6",
        "reworded.2.2": "9c2d906b4de99ed42a55671423fb21ba6929b1a6c4a9c61266c5a5c66227b0fc",
        "reworded.3.1": "a17c5b11655ae18afb0534394ec48820e8e0909bf5b6a87da2748676ec292e61",
        "reworded.3.2": "8ef364589fbf48a3001a0836ec8de4fd14a77627ea03210aca198db479f00dc8",
        "reworded.4.1": "2ca2c1302cf81747b755ca7cd5ca2b5d6a437c23903a8061fb7ac3da80288102",
        "reworded.4.2": "b50baac0f70537c43111fd6e5a6abf0ccb0de0ea188cf7702a19f6a6fa91a420",
        "reworded.5.1": "8a8cb61140791358ab4bc24e60bb564593c53223c2565b724a993a8a40f96f60",
        "reworded.5.2": "0cd4ad3d76d55cf57b9d4a05eed28470ac9d270d9091746c94eeb7bb6dac7695",
        "reworded.6.1": "a093c251007e94202d6a7d5b485165b3ff613a9a41ee23438698ffce8c50b7a0",
        "reworded.6.2": "4b67fc4c8273613faaf0c729f0fdef132b6e035af2f9ad46684b6e219eb4edab",
    ]

    /// Each request a run sent before milestone 9's facts fix (`OMLXModels.runBeforeFacts`), as
    /// `RequestSkeleton.pin` renders it, at b7c406b.
    static let runPins: [RequestSkeleton.Kind: String] = [
        .judgmentClef: "6b4be652ce184b81956a23fbdd3312bff1012438664cdde31c951b5734fe0371",
        .reason: "fcec54892c82734b9baf18905ff18cf2397ff2cd7ddcaf3a4ac273fc692597ed",
        .draw: "6b0227dc841c5782c45067d03d47998ada3e5521dce99728195e553d0d3837c4",
        .l2: "24e3c4cc79cc5c5b5f135bf9558a8649a15a8ac2bdd0b97edb36d866c32171dd",
        .l3: "0ec8380d642d5d4115c46c914ed9efe03992429c92a3e60d5b0d422361080986",
        .additions: "f1a6869cb53ffce22b82e8d1dff5c8113b5e5dd787f0591225402d23e3556bfa",
        .additionsNotes: "0f5e08e5e0d673b27a08bdb470272f551207ff6c5062201acfb0f967b5fe00e3",
        .judgmentInkling: "9024ff501f7fd22cd3b3232bcd4ef9f4b283e72919028e0c1bd619df57512bb5",
        .brief: "60fdec5c76861d159ae1da2232a8cf5f62fd90adf8dcbb9c3f4c561ce839d67e",
        .briefNotes: "1cf24f51119aa5a8cd23684fe550a6d451ca021c0f98b2eab84aeacd4be0ca93",
    ]

    @Test("Every text Spec renders for the shop is as it was before the breadth track, byte for byte")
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
        .judgmentClef: "31df87454d0fcb86639a538356a588102941fdc16f1ee2166b147dfe61f0abf1",
        .judgmentInkling: "030000a0309c64928e0c8cb5bcc8af42a28ac4ad8995a9e42967fb1802077983",
    ]

    @Test("Every request a run sends is as it was before the breadth track, but the judgment's, which the facts fix changes (milestone 9)",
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
