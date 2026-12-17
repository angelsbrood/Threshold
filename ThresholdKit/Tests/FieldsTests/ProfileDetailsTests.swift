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

    /// Milestone 9, A1: by the fields the site will ask for, the same words as the kind's fill
    /// set gave, for every kind this build ships; no fields read as the shop's.
    @Test func theFieldsGiveWhatTheKindsFillSetGave() {
        for descriptor in CommitmentKinds.builtIn + CommitmentKinds.access + CommitmentKinds.outlined {
            #expect(ProfileDetails(fields: Array(descriptor.fills)) == ProfileDetails(kind: descriptor.kind.rawValue), "\(descriptor.kind)")
        }
        #expect(ProfileDetails(fields: [.name, .email, .tel]) == .contact)
        #expect(ProfileDetails(fields: [.email, .streetAddress]) == .contactAndAddress)
        #expect(ProfileDetails(fields: [.ccNumber]) == .delivery)
        #expect(ProfileDetails(fields: []) == .none)
        #expect(ProfileDetails(fields: nil) == .delivery)
    }

    /// Milestone 9, A1: a sign-in by its fields alone: all a sign-in's, one a secret (the
    /// current password, or a one-time code on a sign-in's second page).
    @Test func aSignInIsKnownByItsFields() {
        #expect(AutofillField.isSignIn([.username, .currentPassword]))
        #expect(AutofillField.isSignIn([.currentPassword]))
        #expect(AutofillField.isSignIn([.oneTimeCode]), "a sign-in's second page")
        #expect(AutofillField.isSignIn([.username, .currentPassword, .oneTimeCode]))
        #expect(!AutofillField.isSignIn([.username]), "no secret")
        #expect(!AutofillField.isSignIn([.username, .currentPassword, .email]), "a field no sign-in has")
        #expect(!AutofillField.isSignIn([]))
    }
}
