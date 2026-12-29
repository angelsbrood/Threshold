import Foundation

/// What finds have in common, read off the secret and where it stood, so that a thousand of them become a few causes to look into.
struct Signs: Sendable {
    /// The line never had it: a made-up word that's somebody else's real one.
    static let chance = "met by chance"
    /// The words that stand somewhere with a small first letter, in an address or a file's name too; those of the ask and the needed notes.
    private let small: Set<String>, told: Set<String>

    init(_ home: Household, _ asked: Asked, _ leaves: [Leaf]) {
        func words(_ text: String) -> [Substring] { text.split { !$0.isLetter && $0 != "'" } }
        small = Set((leaves.flatMap { [$0.title] + $0.puts.flatMap(\.all) } + [asked.all]).flatMap { words($0.text) }.filter { $0.first!.isLowercase }.map { Aligned.plain(String($0)) })
        told = Set(([asked.ask] + asked.notes.filter(\.isNeeded).map(\.words)).flatMap(\.secrets).map { Aligned.plain($0.text) })
    }

    func sign(of secret: String, _ kind: Secret.Kind?, in line: String) -> String {
        let plain = Aligned.plain(secret), isTold = told.contains(plain) ? "in the errand too" : "on a page alone"
        switch kind {
        case .name:
            if secret.unicodeScalars.contains(where: { $0.properties.isAlphabetic && $0.value > 0x24F && !(0x1E00...0x1EFF ~= $0.value) }) { return "in letters of its own, \(isTold)" }
            if line.unicodeScalars.contains(where: \.properties.isDefaultIgnorableCodePoint) { return "with a mark nobody sees" }
            if plain.split(separator: " ").contains(where: { small.contains(String($0)) }) { return "also somewhere in small letters, \(isTold)" }
            return "\(plain.count < 4 ? "short" : line.count == secret.count ? "alone in its line" : "other"), \(isTold)"
        case .birthday:
            if let year = secret.firstMatch(of: /(19|20)\d\d/).flatMap({ Int($0.0) }) { if year > 2010 { return "in the last 15 years" } } else { return "without its year" }
            return secret.contains("-") ? "with hyphens" : line.contains("-") ? "with hyphens" : "other"
        case .place: return secret.contains("P.O.") ? "a P.O. box" : secret.first?.isNumber == true ? "begins with a number" : "other, \(isTold)"
        case .family, .fact: return isTold
        default: return "-"
        }
    }
}
