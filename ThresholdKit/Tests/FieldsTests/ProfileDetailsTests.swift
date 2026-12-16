import Fields
import Testing

/// Milestone 8, B3: the question's words on which profile to use follow the kind's fill set.
struct ProfileDetailsTests {
    @Test func eachKindsProfileGivesWhatTheKindFills() {
        #expect(ProfileDetails(kind: "order") == .delivery)
        #expect(ProfileDetails(kind: "booking") == .contact)
        #expect(ProfileDetails(kind: "change") == .contact)
        #expect(ProfileDetails(kind: "form") == .contactAndAddress)
        #expect(ProfileDetails(kind: "message") == .none)
        #expect(ProfileDetails(kind: "answer") == .none)
        #expect(ProfileDetails(kind: "spa-day") == .none, "a kind this build doesn't know")
        #expect(ProfileDetails(kind: nil) == .delivery, "an older Mac's question is the shop's")
    }
}
