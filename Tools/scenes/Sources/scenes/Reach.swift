import ArgumentParser
import Foundation
import Mask
import Scenes

/// What's real and reaches Claude on the pages an errand crosses, from the first to the last. `key` looks at every page a site might have;
/// this one only at those that count.
struct Reach: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Lists what's real on the pages that invented errands cross.")
    @OptionGroup var kinds: Kinds
    @Option(help: "The mask: key, or one of two planted faults, blind and open.") var mask = Riddles.Behind.key
    @Option(help: "Where the finds go.") var out: String

    func run() async throws {
        let trades = try kinds.all()
        var finds: [Find] = []
        for seed in kinds.seeds {
            let scene = Scene(seed, among: trades), picker = Knowing(scene.home, scene.asked, on: scene.leaves, isBlind: mask == .blind)
            let its: any Masking = mask == .open ? Open(scene) : Key(scene.asked.errand(of: scene.home), picker: picker, draw: Dice(seed &+ 77))
            finds += await Trial(scene.home, scene.asked, on: scene.leaves).run(its, asking: picker).finds.filter { ($0.check.isLeak || $0.check == .wrongAtSite || $0.check == .stopped) && $0.sign != "met by chance" }.map { var one = $0; one.seed = seed; return one }
        }
        try JSONEncoder().encode(finds).write(to: URL(filePath: out))
        let real = finds.filter { [.realInErrand, .realOnPage].contains($0.check) }
        print("\(kinds.count) errands; something real reaches Claude in \(Set(real.map(\.seed)).count): in the errand as told \(Set(real.filter { $0.check == .realInErrand }.map(\.seed)).count), on a page \(Set(real.filter { $0.check == .realOnPage }.map(\.seed)).count)")
    }
}
