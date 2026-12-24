import SwiftUI

/// A site's address as this iPhone draws it, on its own or in a line (milestone 9): never broken
/// with a hyphen. A hyphen is a character of an address, so one the system adds, as it does at the
/// largest text sizes, reads as another site's.
///
/// The address is set in no language, whose words the system hyphenates none of. At the
/// accessibility sizes, where one seldom fits a line, a zero-width space after each dot is where the
/// line breaks; at the others an address stays whole on the next line. That space is drawn alone: it's
/// made here and never leaves as a string, so no value that's compared, signed or sent holds one, and
/// what's read aloud is the plain line.
struct AddressText: View {
    @Environment(\.dynamicTypeSize) private var size
    private let line: AttributedString
    private let addresses: [String]

    /// An address on its own.
    init(_ address: String) {
        self.init(verbatim: address, addresses: [address])
    }

    /// A line as it is, such as a title from Apple's on-device model, that may hold any of `addresses`.
    init(verbatim line: String, addresses: [String]) {
        self.line = AttributedString(line)
        self.addresses = addresses
    }

    /// One of the app's own lines, whose variable may be any of `addresses`.
    init(_ line: LocalizedStringResource, addresses: [String]) {
        self.line = AttributedString(localized: line)
        self.addresses = addresses
    }

    var body: some View {
        let drawn = self.drawn
        if drawn == line {
            Text(line)
        } else {
            // The label is the view's, which the frame, of no size, makes it: on the Text itself the
            // accessibility audit calls a whole text clipped, as it does with no label (2026-12-24).
            Text(drawn)
                .frame(maxWidth: nil)
                .accessibilityLabel(Text(line))
        }
    }

    private var drawn: AttributedString {
        var text = line
        // The longest first, so an address isn't found inside another.
        for address in addresses.sorted(by: { $0.count > $1.count }) where !address.isEmpty {
            var piece = AttributedString(size.isAccessibilitySize ? address.replacing(".", with: ".\u{200B}") : address)
            piece.languageIdentifier = "zxx"
            var rest = text
            text = AttributedString()
            while let place = rest.range(of: address) {
                text += rest[..<place.lowerBound]
                text += piece
                rest = AttributedString(rest[place.upperBound...])
            }
            text += rest
        }
        return text
    }
}
