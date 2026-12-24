import ArgumentParser
import Foundation
import MockKit

/// The menu and the footer a pass puts round every site (milestone 9): what `KitLinks.stock` holds,
/// alone or with its box for an email address.
enum StockLinks: String, ExpressibleByArgument, CaseIterable {
    case stock, newsletter

    var links: KitLinks {
        var links = KitLinks.stock
        if self == .newsletter { links.newsletter = "News by email" }
        return links
    }
}

/// The elements a pass draws every site's pages in (milestone 9), by name with commas between:
/// text,times,controls.
struct DrawnIn: ExpressibleByArgument {
    let elements: [KitDrawn]

    init?(argument: String) {
        let named = argument.split(separator: ",", omittingEmptySubsequences: false).map { KitDrawn(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        guard !named.contains(nil), Set(named).count == named.count else { return nil }
        elements = named.compactMap(\.self)
    }
}

/// What a pass puts on every development site, whatever its file says (milestone 9): shapes that
/// don't change what's right on it, so labels already settled read a run before and after.
struct SiteShapes: Sendable {
    var links: StockLinks?
    var drawn: DrawnIn?

    /// `site` with them. A menu or a footer of its own stands, and what it's drawn in itself.
    func on(_ site: KitSpec) -> KitSpec {
        var site = site
        if let links, site.links == nil { site.links = links.links }
        if let drawn, site.drawn == nil { site.drawn = drawn.elements }
        return site
    }

    /// The pass's settings, one for each shape, so a pass without them keeps its hash.
    var settings: [String: String] {
        var settings: [String: String] = [:]
        if let links { settings["links"] = links.rawValue }
        if let drawn { settings["drawn"] = drawn.elements.map(\.rawValue).sorted().joined(separator: ",") }
        return settings
    }

    /// Why they can't go on the scenarios in `folder`, or nil: only the repository's own sites, all
    /// development. Never an unseen set's, which are read by path from outside it.
    static func refusal(_ folder: URL) -> String? {
        let own = Repository.root.appending(path: "Eval").standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard !(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/").hasPrefix(own) else { return nil }
        return "--links and --drawn are for the repository's own development sites, in Eval/: never for an unseen set"
    }
}
