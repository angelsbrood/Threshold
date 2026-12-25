import Fields
import Foundation
import Grants
import Link

/// The words this iPhone says for what the Mac sends as types (milestone 6): why a task
/// stopped, and each field's name. The Mac's own English stays in its log and the card's
/// technical details; these are the person's, in their language.
extension StopReason {
    /// The card's plain line for a task that stopped short.
    var line: LocalizedStringResource {
        switch self {
        case .declined: LocalizedStringResource("You chose not to go ahead.", comment: "A card's line: the person declined the release on the iPhone.")
        case .noAnswer: LocalizedStringResource("No answer came in time, so the task stopped.", comment: "A card's line: a question on this iPhone expired, before the task began or midway.")
        case .noPick: LocalizedStringResource("No option was picked, so the task stopped.", comment: "A card's line: a choice of options mid-task ended without a pick.")
        case .noFaceID: LocalizedStringResource("No Face ID came in time.", comment: "A card's line: the release's ask expired.")
        case .withdrawn: LocalizedStringResource("The task ended before you answered.", comment: "A card's line: the Mac withdrew its ask or question.")
        case .contextUnavailable: LocalizedStringResource("Your iPhone couldn't share your notes, so the task stopped before it began.", comment: "A card's line: the vault's notes couldn't be granted.")
        case .noSite: LocalizedStringResource("Threshold can't do this yet: none of the sites it knows does this, so nothing was sent.", comment: "A card's line: the Mac found no site it knows that fits the task, and sent nothing.")
        case .depends: LocalizedStringResource("This depends on something Threshold can't check yet, so nothing was sent. Ask again and say what you want done.", comment: "A card's line: the ask says to do one thing or another, or to do it only if something is so, and neither the ask nor the person's notes say which it is.")
        case .briefRefused: LocalizedStringResource("Your Mac stopped the task: what the agent would be told didn't pass its check, so the agent was told nothing.", comment: "A card's line: the brief failed its check.")
        case .writerFailed: LocalizedStringResource("Your Mac stopped the task: it couldn't write what the agent would be told, so the agent was told nothing.", comment: "A card's line: the brief couldn't be written.")
        case .drawFailed: LocalizedStringResource("Your Mac stopped the task: what it chose from your notes didn't pass its check.", comment: "A card's line: the draw on the notes failed its check.")
        case .judged: LocalizedStringResource("Your Mac stopped the task after checking the site's page.", comment: "A card's line: the Mac's judgment of the page stopped the run.")
        case .nothingFits: LocalizedStringResource("Nothing the site offered fits what you asked for, so your Mac stopped the task there.", comment: "A card's line: the Mac checked every option on a page of the site against what the person asked for, and none fits.")
        case .numberMissing: LocalizedStringResource("The site needs a number your Mac couldn't find in your request, so your Mac stopped the task there. Ask again and include it.", comment: "A card's line: a page of the site requires a number, and the Mac found none in what the person asked for.")
        case .dateMissing: LocalizedStringResource("The site needs a date or time your Mac couldn't find in your request, so your Mac stopped the task there. Ask again and include it.", comment: "A card's line: a page of the site requires a date or a time, and the Mac found none in what the person asked for.")
        case .providerStopped: LocalizedStringResource("The agent stopped before there was anything to approve.", comment: "A card's line: the agent ended before what the site would commit to was ready for the person.")
        case .stepLimit: LocalizedStringResource("The agent ran out of steps before there was anything to approve.", comment: "A card's line: the agent reached its step limit.")
        case .stoppedAtTheSignal: LocalizedStringResource("Stopped at the last step.", comment: "A card's line: the run stopped where the person would approve, as it was set to.")
        case .providerFailed: LocalizedStringResource("Didn't finish: the agent ran into a problem.", comment: "A card's line: a step of the agent's failed.")
        case .pageStopped: LocalizedStringResource("Didn't finish: your Mac couldn't go on from one of the site's pages.", comment: "A card's line: Threshold on the Mac met something on a page of the site that it couldn't handle; the agent did nothing wrong.")
        case .beforeTheAgent: LocalizedStringResource("Didn't finish: your Mac ran into a problem before the agent began.", comment: "A card's line: the run stopped before the agent took a step.")
        case .formRefused: LocalizedStringResource("Stopped: the site's form asked for something Threshold won't fill in.", comment: "A card's line: the filler refused the site's form.")
        case .detailMissing: LocalizedStringResource("The site needs a detail of yours that this task didn't have.", comment: "A card's line: the site's last page requires one of the person's own details, which the task's profile doesn't have, and this iPhone can't say which or whose.")
        case .releaseCheckFailed: LocalizedStringResource("Your Mac couldn't verify what your iPhone sent, so none of it was used.", comment: "A card's line: the release failed the Mac's check.")
        case .commitmentChanged: LocalizedStringResource("Stopped: the site changed what you approved.", comment: "A card's line: what the site would commit to wasn't what the person approved.")
        case .handoffFailed: LocalizedStringResource("Didn't finish: something went wrong at the last step on the site.", comment: "A card's line: the handoff to the site failed, and the Mac can't tell whether its last button was pressed.")
        case .checkFailed: LocalizedStringResource("Done, but one of Threshold's checks afterwards failed.", comment: "A card's line: the site's commitment went through and a check failed.")
        case .notPaired: LocalizedStringResource("Your Mac has no iPhone paired.", comment: "A card's line: the Mac has no paired iPhone.")
        case .couldntStart: LocalizedStringResource("Your Mac couldn't start the task.", comment: "A card's line: the run couldn't start.")
        case .noEndState: LocalizedStringResource("Didn't finish: the run ended without saying why.", comment: "A card's line: the run ended with no end state.")
        case .other: LocalizedStringResource("Stopped.", comment: "A card's line: a reason this version doesn't know.")
        }
    }
}

extension StopReason {
    /// Whether the card says after `line` how far the task got with the site: for the person's own no
    /// or none in time, a page that changed under them, and one that requires what they didn't give. The
    /// other lines say where it stopped.
    var saysReached: Bool {
        switch self {
        case .declined, .noAnswer, .noPick, .noFaceID, .commitmentChanged, .detailMissing: true
        default: false
        }
    }
}

/// How far a stopped task got with its site, in one sentence that every card and the approval sheet
/// share (milestone 9; the person's words, 2026-12-24). It's said only where it's known: on a card, from
/// what the Mac read of the run (`Footprint.reached`); on the sheet, since this iPhone signed nothing.
enum ReachedWords {
    static let nothingSent = LocalizedStringResource("Nothing was sent.", comment: "After why a task stopped: the site's log shows that nothing was sent to it.")
    static let untaken = LocalizedStringResource("The last step wasn't taken.", comment: "After why a task stopped: the last button on the site, such as Place Order, was never pressed, though the site may have some of it, such as a chosen time.")
    static let unconfirmed = LocalizedStringResource("The site didn't confirm this, so it may or may not have gone through. Check with the site before you ask again.", comment: "A card's line: the last button on the site, such as Place Order, was pressed, and no confirmation came.")
    static let notSignedIn = LocalizedStringResource("You weren't signed in.", comment: "The sign-in sheet, once it ended without the person's approval.")

    /// `why`, then `sentence`; or a line so made, then what the person can do about it.
    static func after(_ why: LocalizedStringResource, _ sentence: LocalizedStringResource) -> LocalizedStringResource {
        LocalizedStringResource("\(why) \(sentence)", comment: "Whole sentences: why a task stopped or how an approval ended, then how far it got with the site, such as: No Face ID came in time. The last step wasn't taken.")
    }
}

extension Footprint.Reached {
    var sentence: LocalizedStringResource {
        switch self {
        case .pages: ReachedWords.nothingSent
        case .beforeTheLastStep: ReachedWords.untaken
        case .lastStep: ReachedWords.unconfirmed
        }
    }
}

/// Why this iPhone answered an ask no by itself, the person tapping nothing (milestone 9): each has
/// a card's line of its own, true of it alone, where the Mac knows only that the answer was no.
enum OwnNo: String {
    /// The ask's facts can't all be shown.
    case notShowable = "not-showable"
    case vaultUnreadable = "vault-unreadable"
    /// The ask needs the headache journal, and its standing grant isn't on.
    case journalOff = "journal-off"
    case journalShort = "journal-short"
    case journalUnreadable = "journal-unreadable"
    /// The sign-in it names isn't here, is for another site, or lacks a field it asks for.
    case signIn = "sign-in"
    /// The profile it names isn't here, or its fields are split otherwise than this iPhone would.
    case profile

    /// Why the journal gave no summary.
    init(journal outcome: GrantOutcome) {
        switch outcome {
        case .notFound: self = .journalShort
        case .unavailable(.notGranted): self = .journalOff
        default: self = .journalUnreadable
        }
    }

    var line: LocalizedStringResource {
        switch self {
        case .notShowable: LocalizedStringResource("Your iPhone couldn't show what the site asked you to approve.", comment: "A card's line: this iPhone's own check refused the ask before showing it; the person declined nothing.")
        case .vaultUnreadable: LocalizedStringResource("Your iPhone couldn't read your vault.", comment: "A card's line: this iPhone answered the ask no by itself, since it couldn't read the vault; the person declined nothing.")
        case .journalOff: LocalizedStringResource("This needed your headache journal, which is off in Settings.", comment: "A card's line: this iPhone answered the ask no by itself, since the headache journal isn't on for Threshold; the person declined nothing.")
        case .journalShort: LocalizedStringResource("Your headache journal had too few headaches in the last 90 days for a summary.", comment: "A card's line: this iPhone answered the ask no by itself, since the journal gives no summary; the person declined nothing.")
        case .journalUnreadable: LocalizedStringResource("Your iPhone couldn't read your headache journal.", comment: "A card's line: this iPhone answered the ask no by itself, since it couldn't read the journal; the person declined nothing.")
        case .signIn: LocalizedStringResource("The sign-in your Mac asked for doesn't match one on this iPhone.", comment: "A card's line: this iPhone answered the ask no by itself: it has no such sign-in, or one for another site or without a detail asked for; the person declined nothing.")
        case .profile: LocalizedStringResource("The details your Mac asked for don't match the profiles on this iPhone.", comment: "A card's line: this iPhone answered the ask no by itself: it has no such profile, or would take the details from its profiles otherwise; the person declined nothing.")
        }
    }

    // MARK: Kept across launches, by task

    private static let key = "refusedTasks"

    /// What was kept: by task, or as the list of tasks an earlier version kept, all of whose cards
    /// have said the ask couldn't be shown.
    static func kept() -> [UUID: OwnNo] {
        let defaults = UserDefaults.standard
        let kept = defaults.dictionary(forKey: key) as? [String: String]
            ?? Dictionary(uniqueKeysWithValues: Set(defaults.stringArray(forKey: key) ?? []).map { ($0, OwnNo.notShowable.rawValue) })
        return Dictionary(kept.compactMap { id, no in UUID(uuidString: id).flatMap { id in OwnNo(rawValue: no).map { (id, $0) } } }) { first, _ in first }
    }

    static func keep(_ noes: [UUID: OwnNo]) {
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: noes.map { ($0.key.uuidString, $0.value.rawValue) }), forKey: key)
    }
}

extension Footprint.Stop {
    /// The card's line for a task that stopped on a decided fact that didn't hold (milestone 9,
    /// C2): fixed words for each relation, around the fact's label in the person's terms, never a
    /// value and never a kind. A stop is the Mac's check, so it's never worded as the person's no.
    /// The Mac fills it only for a paired fact whose site value fails its relation (the planner,
    /// 2026-12-18), so the words never claim a value the site didn't show: any other stop keeps
    /// the reason's own line.
    var line: LocalizedStringResource {
        switch relation {
        case .equal:
            LocalizedStringResource("Stopped: the site's \(label) wasn't what you asked for.",
                                    comment: "A card's line: the site's value for a fact the person decided wasn't the one they said. The variable is the fact's label in the person's terms, such as Day.")
        case .atMost:
            LocalizedStringResource("Stopped: the site's \(label) was more than you allowed.",
                                    comment: "A card's line: the site's value was over the most the person allowed. The variable is the fact's label in the person's terms, such as Maximum bid.")
        case .atLeast:
            LocalizedStringResource("Stopped: the site's \(label) was less than you asked for.",
                                    comment: "A card's line: the site's value was under the least the person asked for. The variable is the fact's label in the person's terms, such as Seats.")
        case .within:
            LocalizedStringResource("Stopped: the site's \(label) was outside what you allowed.",
                                    comment: "A card's line: the site's value was outside the window or range the person gave. The variable is the fact's label in the person's terms, such as Time.")
        case .oneOf:
            LocalizedStringResource("Stopped: the site's \(label) wasn't one of those you named.",
                                    comment: "A card's line: the site's value wasn't any of the ones the person named. The variable is the fact's label in the person's terms, such as Size.")
        case .noneOf:
            LocalizedStringResource("Stopped: the site's \(label) was one you ruled out.",
                                    comment: "A card's line: the site's value was one the person ruled out. The variable is the fact's label in the person's terms, such as Day.")
        }
    }
}

extension AutofillField {
    /// The field's name, as a row's label: "Postal code".
    var name: LocalizedStringResource {
        switch self {
        case .name: LocalizedStringResource("Name", comment: "A vault field: the person's full name.")
        case .givenName: LocalizedStringResource("First name", comment: "A vault field.")
        case .familyName: LocalizedStringResource("Last name", comment: "A vault field.")
        case .ccName: LocalizedStringResource("Name on card", comment: "A vault field.")
        case .ccNumber: LocalizedStringResource("Card number", comment: "A vault field.")
        case .ccExp: LocalizedStringResource("Expiry", comment: "A vault field: the card's expiry date.")
        case .ccExpMonth: LocalizedStringResource("Expiry month", comment: "A vault field.")
        case .ccExpYear: LocalizedStringResource("Expiry year", comment: "A vault field.")
        case .ccCSC: LocalizedStringResource("Security code", comment: "A vault field: the card's security code.")
        case .ccType: LocalizedStringResource("Card type", comment: "A vault field.")
        case .tel: LocalizedStringResource("Phone", comment: "A vault field: the phone number with its country code.")
        case .telCountryCode: LocalizedStringResource("Phone country code", comment: "A vault field.")
        case .telNational: LocalizedStringResource("Phone number", comment: "A vault field: the phone number without its country code.")
        case .email: LocalizedStringResource("Email", comment: "A vault field.")
        case .streetAddress: LocalizedStringResource("Street", comment: "A vault field: the street address.")
        case .addressLine1: LocalizedStringResource("Address line 1", comment: "A vault field.")
        case .addressLine2: LocalizedStringResource("Address line 2", comment: "A vault field.")
        case .addressLine3: LocalizedStringResource("Address line 3", comment: "A vault field.")
        case .addressLevel1: LocalizedStringResource("State or region", comment: "A vault field.")
        case .addressLevel2: LocalizedStringResource("Town or city", comment: "A vault field.")
        case .postalCode: LocalizedStringResource("Postal code", comment: "A vault field.")
        case .country: LocalizedStringResource("Country", comment: "A vault field: the country, by its code.")
        case .countryName: LocalizedStringResource("Country name", comment: "A vault field.")
        case .bday: LocalizedStringResource("Birthday", comment: "A vault field.")
        default: LocalizedStringResource(String.LocalizationValue(label))
        }
    }

    /// Why a card stopped at a last page that requires `fields`, which the task's profile, `label`,
    /// doesn't have (the planner, 2026-12-24), and what the person can do: each field by the name of the
    /// row they add it in. Only ever for details the commitment needs and a profile can hold.
    static func lacking(_ fields: [AutofillField], from label: String) -> (why: LocalizedStringResource, advice: LocalizedStringResource) {
        var named: [String] = []
        for field in inSentenceOrder(fields) {
            let row: LocalizedStringResource = switch field {
            case .telCountryCode: LocalizedStringResource("phone country code", comment: "A vault field, mid-sentence.")
            case .addressLine1: LocalizedStringResource("address line 1", comment: "A vault field, mid-sentence.")
            case .countryName: LocalizedStringResource("country name", comment: "A vault field, mid-sentence.")
            default: field.nameInSentence
            }
            let name = String(localized: row)
            if !named.contains(name) { named.append(name) }
        }
        guard named.count > 1 else {
            return (LocalizedStringResource("The site needs your \(named.formatted()), and \(label) doesn't have it.",
                                            comment: "Why a card stopped: the site's last page requires one of the person's own details, and the profile the task used doesn't have it. The first variable names it, mid-sentence, such as phone number; the second is the profile's label, such as Studio."),
                    LocalizedStringResource("Add it to \(label), then ask again.",
                                            comment: "A card's line, after why it stopped: one of the person's own details, just named, is missing. The variable is the profile's label, such as Studio."))
        }
        return (LocalizedStringResource("The site needs your \(named.formatted()), and \(label) doesn't have them.",
                                        comment: "Why a card stopped: the site's last page requires details of the person's that the profile the task used doesn't have. The first variable lists them, such as street address and postal code; the second is the profile's label, such as Studio."),
                LocalizedStringResource("Add them to \(label), then ask again.",
                                        comment: "A card's line, after why it stopped: some of the person's own details, just named, are missing. The variable is the profile's label, such as Studio."))
    }

    /// The order a sentence names fields in: who, where, how to reach them, then the card.
    static let sentenceOrder: [AutofillField] = [
        .name, .givenName, .familyName, .organization,
        .streetAddress, .addressLine1, .addressLine2, .addressLine3, .addressLevel2, .addressLevel1, .postalCode, .country, .countryName,
        .tel, .telCountryCode, .telNational, .email,
        .ccName, .ccNumber, .ccExp, .ccExpMonth, .ccExpYear, .ccCSC, .ccType, .bday,
    ]

    /// The fields' names, mid-sentence, as the locale lists them: "name, email, and phone number".
    static func listed(_ fields: [AutofillField]) -> String {
        inSentenceOrder(fields).map { String(localized: $0.nameInSentence) }.formatted()
    }

    /// `fields` in `sentenceOrder`, any it doesn't name last, as given.
    static func inSentenceOrder(_ fields: [AutofillField]) -> [AutofillField] {
        fields.enumerated().sorted { a, b in
            let x = sentenceOrder.firstIndex(of: a.element) ?? sentenceOrder.count
            let y = sentenceOrder.firstIndex(of: b.element) ?? sentenceOrder.count
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
    }

    var nameInSentence: LocalizedStringResource {
        switch self {
        case .name: LocalizedStringResource("name", comment: "A vault field, mid-sentence: \"Your name is in this task.\"")
        case .givenName: LocalizedStringResource("first name", comment: "A vault field, mid-sentence.")
        case .familyName: LocalizedStringResource("last name", comment: "A vault field, mid-sentence.")
        case .ccName: LocalizedStringResource("name on card", comment: "A vault field, mid-sentence.")
        case .ccNumber: LocalizedStringResource("card number", comment: "A vault field, mid-sentence.")
        case .ccExp: LocalizedStringResource("expiry date", comment: "A vault field, mid-sentence: the card's.")
        case .ccCSC: LocalizedStringResource("security code", comment: "A vault field, mid-sentence.")
        case .tel, .telNational: LocalizedStringResource("phone number", comment: "A vault field, mid-sentence.")
        case .email: LocalizedStringResource("email", comment: "A vault field, mid-sentence.")
        case .streetAddress, .addressLine1, .addressLine2, .addressLine3: LocalizedStringResource("street address", comment: "A vault field, mid-sentence.")
        case .addressLevel2: LocalizedStringResource("town", comment: "A vault field, mid-sentence.")
        case .postalCode: LocalizedStringResource("postal code", comment: "A vault field, mid-sentence.")
        case .country, .countryName: LocalizedStringResource("country", comment: "A vault field, mid-sentence.")
        case .bday: LocalizedStringResource("birthday", comment: "A vault field, mid-sentence.")
        default: LocalizedStringResource(String.LocalizationValue(label.lowercased()))
        }
    }
}

/// The profile question's words, the question sheet's and Siri's (milestone 9, C2): one question
/// for any task, and under the profiles, the fields the site's page asks for, by name.
enum ProfileQuestion {
    /// The question sheet's title, and Siri's question, when it asks which profile to use.
    static let question = LocalizedStringResource("Which profile should this use?",
                                                  comment: "The question sheet's title and Siri's question when it asks which profile a task uses.")

    /// Siri's question when the vault also lacks a detail the task needs.
    static let questionGoingOn = LocalizedStringResource("Which profile should this use? Your notes don't have a detail this task needs, so it goes on without it.",
                                                         comment: "Siri's question for a task's profile, when the vault also lacks a detail the task needs.")

    /// The profiles' heading, beside other questions on the sheet.
    static let heading = LocalizedStringResource("Profile", comment: "The question sheet's heading over the profiles, beside other questions.")

    /// Under the profiles: the details the one chosen gives, by the fields the site asks for, and
    /// that `fallback`, the default profile's label, fills in the rest.
    static func footer(_ fields: [AutofillField]?, fallback: String) -> LocalizedStringResource {
        let named = (fields ?? []).filter { !AutofillField.signIn.contains($0) }
        switch named.count {
        case 0:
            return LocalizedStringResource("Its details come from the one you choose. \(fallback) fills in what it doesn't have.",
                                           comment: "Under the profiles, when the site names no detail it asks for. The variable is the default profile's label.")
        case 1:
            return LocalizedStringResource("Your \(AutofillField.listed(named)) comes from the one you choose. \(fallback) fills it in if it doesn't have it.",
                                           comment: "Under the profiles: the one detail the site asks for, such as email. The first variable names it; the second is the default profile's label.")
        default:
            return LocalizedStringResource("Your \(AutofillField.listed(named)) come from the one you choose. \(fallback) fills in what it doesn't have.",
                                           comment: "Under the profiles: the details the site asks for, such as name, address, and card number. The first variable lists them; the second is the default profile's label.")
        }
    }
}
