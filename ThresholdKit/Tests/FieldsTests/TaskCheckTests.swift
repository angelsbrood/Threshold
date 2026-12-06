import Fields
import Testing

/// The phone's check on a typed task (question 7): the field it names, and what it lets by.
struct TaskCheckTests {
    static func held(_ text: String) -> AutofillField? {
        TaskCheck.heldField(in: text, values: SyntheticProfile.values)
    }

    @Test func aTaskHoldingAValueNamesItsField() {
        #expect(Self.held("ship it to 77 Lanternwick Quay please") == .streetAddress)
        #expect(Self.held("email the receipt to ottoline.quaxby@example.test") == .email)
        #expect(Self.held("use my card 4242424242424242") == .ccNumber)
        #expect(Self.held("born 1937-08-19") == .bday)
        #expect(Self.held("deliver to Port Quillmere") == .addressLevel2)
    }

    @Test func caseDoesntHideAValue() {
        #expect(Self.held("SHIP IT TO 77 LANTERNWICK QUAY") == .streetAddress)
        #expect(Self.held("for ottoline QUAXBY") == .name)
    }

    @Test func numbersAreFoundByTheirDigits() {
        #expect(Self.held("card 4242 4242 4242 4242") == .ccNumber)
        #expect(Self.held("card 4242-4242-4242-4242") == .ccNumber)
        #expect(Self.held("call me on (202) 555-0147") == .telNational)
        #expect(Self.held("call +1 202 555 0147") == .tel)
    }

    /// A name that's also the card's name, and a given name inside it: the longest value
    /// wins, then the field the standard lists first.
    @Test func overlappingValuesNameOneField() {
        #expect(Self.held("Ottoline Quaxby's order") == .name)
        #expect(Self.held("for Ottoline") == .givenName)
    }

    /// Short values match ordinary text too often: they're let by, as the link's tripwire
    /// lets them by.
    @Test func ordinaryTasksAndShortValuesPass() {
        for task in ["Buy a plain white t-shirt, size M", "a Boeing 737 model kit", "anything under 94110 cents", "a Visa gift card",
                     "order 2025 12 05 1234", "Quaxby-style teapot", "ship to the United States"] {
            #expect(Self.held(task) == nil, "\(task)")
        }
    }
}
