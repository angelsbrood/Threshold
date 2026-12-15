import Fields
import Foundation

/// The words this iPhone says for what the Mac sends as types (milestone 6): why a task
/// stopped, and each field's name. The Mac's own English stays in its log and the card's
/// technical details; these are the person's, in their language.
extension StopReason {
    /// The card's plain line for a task that stopped short.
    var line: LocalizedStringResource {
        switch self {
        case .declined: LocalizedStringResource("You chose not to go ahead.", comment: "A card's line: the person declined the release on the iPhone.")
        case .noAnswer: LocalizedStringResource("No answer came in time, so the task stopped before it began.", comment: "A card's line: the draw's question expired.")
        case .noPick: LocalizedStringResource("No option was picked, so the task stopped before anything was sent.", comment: "A card's line: a choice of options mid-task ended without a pick.")
        case .noFaceID: LocalizedStringResource("No Face ID came in time, so nothing was sent.", comment: "A card's line: the release's ask expired.")
        case .withdrawn: LocalizedStringResource("The task ended before you answered.", comment: "A card's line: the Mac withdrew its ask or question.")
        case .contextUnavailable: LocalizedStringResource("Your iPhone couldn't share your notes, so the task stopped before it began.", comment: "A card's line: the vault's notes couldn't be granted.")
        case .noSite: LocalizedStringResource("Threshold can't do this yet: none of the sites it knows does this, so nothing was sent.", comment: "A card's line: the Mac found no site it knows that fits the task, and sent nothing.")
        case .briefRefused: LocalizedStringResource("Your Mac stopped the task: what the agent would be told didn't pass its check, so the agent was told nothing.", comment: "A card's line: the brief failed its check.")
        case .writerFailed: LocalizedStringResource("Your Mac stopped the task: it couldn't write what the agent would be told, so the agent was told nothing.", comment: "A card's line: the brief couldn't be written.")
        case .drawFailed: LocalizedStringResource("Your Mac stopped the task: what it chose from your notes didn't pass its check.", comment: "A card's line: the draw on the notes failed its check.")
        case .judged: LocalizedStringResource("Your Mac stopped the task after checking the site's page.", comment: "A card's line: the Mac's judgment of the page stopped the run.")
        case .providerStopped: LocalizedStringResource("The agent stopped before there was anything to approve.", comment: "A card's line: the agent ended before the order, booking or message was ready for the person.")
        case .stepLimit: LocalizedStringResource("The agent ran out of steps before there was anything to approve.", comment: "A card's line: the agent reached its step limit.")
        case .stoppedAtTheSignal: LocalizedStringResource("Stopped at the last step, before anything was sent.", comment: "A card's line: the run stopped where the person would approve, as it was set to.")
        case .providerFailed: LocalizedStringResource("Didn't finish: the agent ran into a problem.", comment: "A card's line: a step of the agent's failed.")
        case .formRefused: LocalizedStringResource("Stopped: the site's form asked for something Threshold won't fill in.", comment: "A card's line: the filler refused the site's form.")
        case .releaseCheckFailed: LocalizedStringResource("Your Mac couldn't verify what your iPhone sent, so none of it was used.", comment: "A card's line: the release failed the Mac's check.")
        case .commitmentChanged: LocalizedStringResource("Stopped: the site changed what you approved, so nothing was sent.", comment: "A card's line: the site's order, booking or message wasn't the one approved.")
        case .handoffFailed: LocalizedStringResource("Didn't finish: the last step on the site failed.", comment: "A card's line: the handoff to the site failed.")
        case .checkFailed: LocalizedStringResource("Done, but one of Threshold's checks afterwards failed.", comment: "A card's line: the order, booking or message went through and a check failed.")
        case .notPaired: LocalizedStringResource("Your Mac has no iPhone paired.", comment: "A card's line: the Mac has no paired iPhone.")
        case .couldntStart: LocalizedStringResource("Your Mac couldn't start the task.", comment: "A card's line: the run couldn't start.")
        case .noEndState: LocalizedStringResource("Didn't finish: the run ended without saying why.", comment: "A card's line: the run ended with no end state.")
        case .other: LocalizedStringResource("Stopped.", comment: "A card's line: a reason this version doesn't know.")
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

    /// The field's name in the middle of a sentence: "your postal code".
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

/// A kind's words on this iPhone, from its descriptor's templates (milestone 7, B4). Each
/// template is its own localization key, with `%@` for each slot, as the string catalog holds
/// the first kinds' ("Book at %@?"), so a kind added as data reads in the person's language
/// once the catalog has its words, and in the descriptor's until then.
enum KindWords {
    /// `template`, each slot's value from `values`, as a resource; a slot with no value is empty.
    static func resource(_ template: String, _ values: [String: String] = [:]) -> LocalizedStringResource {
        let pieces = Template.pieces(template)
        var interpolation = String.LocalizationValue.StringInterpolation(literalCapacity: template.count, interpolationCount: pieces.count)
        for piece in pieces {
            switch piece {
            case .words(let words): interpolation.appendLiteral(words)
            case .slot(let name, let fallback): interpolation.appendInterpolation(values[name] ?? fallback.flatMap { values[$0] } ?? "")
            }
        }
        return LocalizedStringResource(String.LocalizationValue(stringInterpolation: interpolation))
    }
}

extension Commitment {
    /// Its parts' words by role, for a kind's templates: a recipient's name as `to`, a text as
    /// `text`. The first part of each role.
    var words: [String: String] {
        var words: [String: String] = [:]
        for part in parts where words[part.role] == nil {
            if let text = part.value.words { words[part.role] = text }
        }
        return words
    }
}
