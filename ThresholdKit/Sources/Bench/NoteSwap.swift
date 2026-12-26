import Foundation

/// A scenario's notes as they are, others in their place, or none (milestone 9, the mask; the planner,
/// 2026-12-25): what's sent for its ask shouldn't tell which. The household's own entries stay.
public enum NoteSwap: String, Sendable, Codable, CaseIterable {
    /// As the scenario has them.
    case own
    /// The same once more: what differs then is chance, not the notes.
    case again
    /// Each with another scenario's note in its place, under its own id.
    case others
    case none

    /// The notes swapped, by place: those the labels guard and the ask-first ones, or with `every`, all of them.
    public static func places(_ file: ScenarioFile, every: Bool) -> [Int] {
        file.context.indices.filter { every || file.context[$0].guarded == true || file.context[$0].sensitive }
    }

    /// `file` with its notes so. Another's is from the next of `files` after it, alike by the vault's own marks: of the
    /// same kind and ask-first or not, where there is one. Nil when `files` hold no other note.
    public func file(_ file: ScenarioFile, every: Bool, among files: [ScenarioFile]) -> ScenarioFile? {
        var made = file
        let places = Self.places(file, every: every)
        switch self {
        case .own, .again: break
        case .none: made.context = file.context.indices.filter { !places.contains($0) }.map { file.context[$0] }
        case .others:
            let start = files.firstIndex { $0.id == file.id } ?? 0, words = Set(file.context.map(\.text))
            var left = (files[start...] + files[..<start]).filter { $0.id != file.id }.flatMap { other in Self.places(other, every: every).map { other.context[$0] } }.filter { !words.contains($0.text) }
            for place in places {
                let own = file.context[place]
                guard let next = left.firstIndex(where: { $0.kind == own.kind && $0.sensitive == own.sensitive }) ?? left.firstIndex(where: { $0.sensitive == own.sensitive }) ?? left.indices.first else { return nil }
                var other = left.remove(at: next)
                other.id = own.id
                made.context[place] = other
            }
        }
        return made
    }
}
