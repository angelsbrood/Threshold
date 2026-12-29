import Mask

/// The key tells Claude no detail of the vault, only what each is.
extension Key: Filling {
    public func tellings() -> [Telling] { [] }
    public var isLabelling: Bool { true }
}

extension Key: PickMasking {}

extension Key: Reminding {
    public func reminder(of note: String, for page: Page) async throws -> Reminder? { await heard(of: note, on: page).map { Reminder(words: $0) } }
}
