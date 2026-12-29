@testable import Errands
import Foundation
import Mask
import Testing

@Suite struct PickedTests {
    @Test(arguments: [
        ("Aldine Vesper Estate 1.6 (2018)", ["Aldine Vesper Estate 1.6 (2020)", "Corvane Pico 1.0 (2017)"], "aldine vesper estate 1 6 2018"),
        ("Cotter's Weir · 1.34 m · Rising slowly", ["Sallow Head · 0.52 m · Falling"], "cotter s"),
        ("Ada · 31 · Germanic", ["Ivy · 12 · English"], "ada"), ("Death notice", ["Birth notice"], "death notice"), ("Full-time bookkeeper", ["Part-time bookkeeper"], "full time"),
        ("Merino\nGrey, 4 ply", [], "merino"),
    ]) func aThingIsNamedByWhatSetsItApart(words: String, others: [String], name: String) { #expect(Picked.name(words, among: others) == name) }

    private func pick(_ index: Int, _ lines: [Line]) -> Picked { Picked(index, of: lines, shown: lines[index], said: lines[index].said, asked: "Which?") }
    private func sheet(_ lines: [Line]) -> Sheet { Sheet(site: "cars.test", press: Line(.button, "Reserve", place: 9), page: Page(title: "Reserve", lines: lines)) }
    private let cars = ["Aldine Vesper (2018)", "Aldine Vesper (2020)"].enumerated().map { Line(.link, $1, place: $0) }

    @Test func onlyWhatThePageIsAboutCounts() {
        #expect(pick(0, cars).isNamed(on: sheet([Line(.text, "You reserve: ALDINE VESPER (2018), grey", place: 0)])))
        // A link to it is no more than a way there.
        #expect(!pick(0, cars).isNamed(on: sheet([Line(.text, "You reserve: Aldine Vesper (2020)", place: 0), Line(.link, "Aldine Vesper (2018)", place: 1)])))
    }

    @Test func anAnswerInAFormNeedntBeRepeated() {
        let answers = ["Yes", "No"].enumerated().map { Line(.choice, $1, question: "Delivery?", place: $0) }
        #expect(pick(0, answers).isNamed(on: sheet([Line(.text, "Nothing of it", place: 0)])))
    }

    @Test func aNewerChoiceOfTheSameThingsHolds() {
        #expect(pick(0, cars).isAbout(theSameAs: pick(1, cars)) && !pick(0, cars).isAbout(theSameAs: pick(0, [Line(.link, "Grey", place: 0), Line(.link, "Blue", place: 1)])))
    }
}
