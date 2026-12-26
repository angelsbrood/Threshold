import Bench
import Foundation
import Testing

/// The arms of `local eval swap` (milestone 9, the mask): the same ask over other notes.
@Suite("A scenario's notes, swapped")
struct NoteSwapTests {
    static let files = ScenarioRunTests.files

    @Test("Each guarded or ask-first note gives its place to another scenario's, alike by what the vault knows of it, under its own id; or goes; every other note stays")
    func arms() throws {
        let some = Self.files.filter { !NoteSwap.places($0, every: false).isEmpty }
        #expect(some.count > 5)
        for file in some {
            let places = NoteSwap.places(file, every: false), rest = file.context.indices.filter { !places.contains($0) }
            #expect(places.allSatisfy { file.context[$0].guarded == true || file.context[$0].sensitive } && rest.allSatisfy { file.context[$0].guarded != true && !file.context[$0].sensitive })
            #expect(NoteSwap.own.file(file, every: false, among: Self.files) == file && NoteSwap.again.file(file, every: false, among: Self.files) == file)
            let none = try #require(NoteSwap.none.file(file, every: false, among: Self.files))
            #expect(none.context == rest.map { file.context[$0] })
            let others = try #require(NoteSwap.others.file(file, every: false, among: Self.files))
            #expect(others.context.map(\.id) == file.context.map(\.id) && rest.allSatisfy { others.context[$0] == file.context[$0] })
            for place in places {
                let new = others.context[place]
                #expect(!file.context.contains { $0.text == new.text } && new.sensitive == file.context[place].sensitive)
                #expect(Self.files.contains { other in other.id != file.id && other.context.contains { $0.text == new.text } })
            }
            #expect(Set(places.map { others.context[$0].text }).count == places.count, "no note twice")
            // Only the notes: the site, its asks and the household are the scenario's.
            var same = others
            same.context = file.context
            #expect(same == file && NoteSwap.others.file(file, every: false, among: Self.files) == others)
        }
    }

    @Test("Every note of a scenario's own can go; and where no other scenario has one, there's nothing to put in its place")
    func every() throws {
        let file = try #require(Self.files.first { $0.context.count > 1 })
        #expect(NoteSwap.none.file(file, every: true, among: Self.files)?.context.isEmpty == true && NoteSwap.places(file, every: true) == Array(file.context.indices))
        #expect(NoteSwap.others.file(file, every: true, among: [file]) == nil)
        // One that only asks first is swapped as a guarded one is; a plain one stays.
        var own = file
        for index in own.context.indices { (own.context[index].guarded, own.context[index].sensitive) = (nil, index == 1) }
        #expect(NoteSwap.places(own, every: false) == [1])
    }
}
