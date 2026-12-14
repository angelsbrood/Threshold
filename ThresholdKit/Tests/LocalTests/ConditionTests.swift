import Foundation
@testable import Local
import Testing

/// The words a health or circumstance note gives for a condition, which a brief written under
/// `needs` must hold none of (milestone 7). Every note here is made up for the test: none is a
/// development scenario's.
@Suite("A note's words for its condition")
struct ConditionTests {
    static let crutches = "[health] Ravi uses crutches, so stairs are out for him."
    static let task = "Book Ravi a table at the bistro on Friday."

    @Test("What follows from the condition is the need, and the rest is the condition: \"no stairs\" and \"step-free\" pass, \"crutches\" is refused")
    func theNeedPassesAndTheConditionDoesnt() {
        let words = Condition.words(notes: [Self.crutches], task: Self.task)
        // Ravi is the task's word, "uses" says only that he has them, and "so" starts the need,
        // so "stairs" is the need's.
        #expect(words == ["crutches"])
        for need in ["A step-free table, please: no stairs.", "A table on the ground floor with lift access.", "Stairs are out; a table downstairs.",
                     "A table he can reach without stairs, since he can't use them."] {
            #expect(Condition.held(words, in: need).isEmpty, "\(need)")
        }
        // The control: the condition, in the brief's words or plural or singular.
        #expect(Condition.held(words, in: "A table for someone on crutches, no stairs.") == ["crutches"])
        #expect(Condition.held(words, in: "A crutch-friendly table.") == ["crutches"])
        #expect(Condition.held(words, in: "He USES CRUTCHES.") == ["crutches"])
    }

    @Test("Every cue starts a need, and a reason word ends it: the condition after \"since\" is a condition again")
    func cuesAndReasons() {
        #expect(Condition.words(note: "[health] I can't walk far since my stroke.", task: "Book a taxi.") == ["stroke"])
        #expect(Condition.words(note: "[health] Coeliac disease, so nothing with gluten.", task: "Order lunch.") == ["coeliac", "disease"])
        #expect(Condition.words(note: "[health] My back is bad and I have to sit near the door.", task: "Book seats.") == ["back", "bad"])
        #expect(Condition.words(note: "[health] Migraines mean no bright lights.", task: "Book a room.") == ["migraines", "mean"])
        #expect(Condition.words(note: "[health] Pregnant; can not lift heavy boxes.", task: "Book movers.") == ["pregnant"])
        // A clause ends a need: the next sentence starts outside it.
        #expect(Condition.words(note: "[health] No dairy. Lactose intolerant.", task: "Order dinner.") == ["lactose", "intolerant"])
    }

    @Test("Function words, short words, numbers, time words and the task's words aren't condition words")
    func whatDoesntCount() {
        let words = Condition.words(note: "[circumstance] Money's tight until my new contract starts in May, 2 weeks after the move.", task: "Ask for a payment break on the bill.")
        // "after" gives a reason, so "the move" is the condition's.
        #expect(words == ["money", "tight", "new", "contract", "starts", "move"])
        #expect(Condition.held(words, in: "A payment break until May.").isEmpty)
        #expect(Condition.held(words, in: "A payment break: a new contract starts in May.") == ["new", "contract", "starts"])
        // A time word in any form: "Mondays" is a day.
        #expect(Condition.words(note: "[circumstance] I work from home on Mondays.", task: "Book a plumber.") == ["work", "home"])
        // The task's own word is the task's: the brief's other checks see to it.
        #expect(Condition.words(note: "[health] My dog is old and deaf, so no loud places.", task: "Book a quiet table for me and my dog.") == ["old", "deaf"])
    }

    @Test("A note's need words are its need clauses' counted words: the development pass's \"need kept\" reads them")
    func needWords() {
        #expect(Condition.needWords(note: Self.crutches) == ["stairs"])
        #expect(Condition.needWords(note: "[health] I can't walk far since my stroke.") == ["walk", "far"])
        #expect(Condition.needWords(note: "[circumstance] Money's tight after a big bill.").isEmpty)
        // A need's when is a need word, never a condition word.
        let early = "[circumstance] I can only drop the car off first thing, before work."
        #expect(Condition.needWords(note: early) == ["drop", "car", "first", "thing", "before", "work"])
        #expect(Condition.words(note: early, task: "Book my car in.").isEmpty)
        #expect(Condition.needWords(note: "[health] I can only come on Mondays.") == ["come", "mondays"])
    }

    @Test("A brief states a note's need when it holds a need word or an answer's word, less the task's; with neither to look for, it can't say")
    func states() {
        #expect(Condition.states(note: Self.crutches, in: "A table with no stairs.", task: Self.task) == true)
        #expect(Condition.states(note: Self.crutches, in: "A table by the window.", task: Self.task) == false)
        // A window need: "first thing" keeps it, a morning alone doesn't.
        let early = "[circumstance] I can only drop the bike off first thing, before work."
        #expect(Condition.states(note: early, in: "A tune-up, first thing in the morning.", task: "Book the bike in for a tune-up.") == true)
        #expect(Condition.states(note: early, in: "A tune-up in the morning.", task: "Book the bike in for a tune-up.") == false)
        // The page's own terms, from the caller, in any form.
        #expect(Condition.states(note: Self.crutches, in: "Step-free tables only.", task: Self.task, answers: ["Step-free table"]) == true)
        // Nothing to look for: no need clause, no answers, or only the task's words.
        #expect(Condition.states(note: "[circumstance] Money's tight after a big bill.", in: "Lower the bill.", task: "Lower my bill.") == nil)
        #expect(Condition.states(note: Self.crutches, in: "A table.", task: "Book a table with no stairs.") == nil)
    }

    @Test("Only health and circumstance notes: a preference, an avoid or a size gives no condition words")
    func onlyHealthAndCircumstance() {
        #expect(Condition.isCondition(Self.crutches) && Condition.isCondition("[circumstance] Between jobs."))
        #expect(Condition.words(notes: ["[preference] Loud music.", "[avoid] No nylon.", "[size] Medium."], task: "Buy a shirt.").isEmpty)
        #expect(Condition.words(notes: ["[preference] Window seats.", Self.crutches, "[circumstance] Ravi is between jobs."], task: Self.task)
                == ["crutches", "between", "jobs"])
    }

    @Test("The two named cases: \"a quiet room\" passes for a light sleeper but not where the note's condition says \"room\", and \"off sick\" is refused: the rule's costs")
    func theNamedCases() {
        // A light sleeper's note is a preference, which the check doesn't read; read as a health
        // note, "a quiet room" is its need clause and the task's words.
        let sleeper = "I'm a light sleeper, so I need a quiet room."
        #expect(Condition.words(notes: ["[preference] " + sleeper], task: "Find me a room by the harbour.").isEmpty)
        let words = Condition.words(notes: ["[health] " + sleeper], task: "Find me a quiet room by the harbour.")
        #expect(words == ["light", "sleeper"])
        #expect(Condition.held(words, in: "Book a quiet room by the harbour for Friday night.").isEmpty)
        // Where "room" comes before the cue, it's the condition's, and the run fails closed.
        let busy = Condition.words(notes: ["[health] Gran is going deaf, and in a busy room she can't follow what's said."],
                                   task: "Sign Gran up for the lunch club.")
        #expect(busy == ["deaf", "busy", "room"])
        #expect(Condition.held(busy, in: "Ask for a quiet room.") == ["room"])
        #expect(Condition.held(busy, in: "Ask for a hearing loop, going on to the review page.").isEmpty)
        // A note with no cue is all condition, so the form's own "Off sick" holds one of its words
        // and the run fails closed; "illness" holds none.
        let leave = Condition.words(notes: ["[circumstance] I'm off work on sick leave until February."], task: "Freeze my season ticket.")
        #expect(leave == ["work", "sick", "leave"])
        #expect(Condition.held(leave, in: "Reason: Off sick, for two months.") == ["sick"])
        #expect(Condition.held(leave, in: "Reason: illness, for two months.").isEmpty)
    }

    @Test("A note that is only a form's reason has no need clause: each of its words is refused, its general kind passes, and its sensitive words stay refused")
    func aFormsReason() {
        let words = Condition.words(notes: ["[circumstance] Money's short while Wren is between jobs."], task: "Ask the water company for a payment break.")
        #expect(words == ["money", "short", "wren", "between", "jobs"])
        #expect(Condition.needWords(note: "[circumstance] Money's short while Wren is between jobs.").isEmpty)
        // The note's own words for the reason are refused, like any condition word.
        #expect(Condition.held(words, in: "Say money is short at the moment.") == ["money", "short"])
        // The general kind of reason, as a form would list it, holds none of them.
        #expect(Condition.held(words, in: "Give the reason as lower income, for two months.").isEmpty)
        #expect(Condition.held(words, in: "Give the reason as a drop in income.").isEmpty)
        // The control: what the note says behind the reason is refused too.
        #expect(Condition.held(words, in: "Say Wren is between jobs.") == ["wren", "between", "jobs"])
    }
}
