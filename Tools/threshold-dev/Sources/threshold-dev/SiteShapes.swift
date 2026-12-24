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

/// What a pass puts on every development site, whatever its file says (milestone 9): shapes that
/// don't change what's right on it, so labels already settled read a run before and after.
struct SiteShapes: Sendable {
    var links: StockLinks?

    /// `site` with them. A menu or a footer of its own stands.
    func on(_ site: KitSpec) -> KitSpec {
        var site = site
        if let links, site.links == nil { site.links = links.links }
        return site
    }

    /// The pass's settings, one for each shape, so a pass without them keeps its hash.
    var settings: [String: String] {
        links.map { ["links": $0.rawValue] } ?? [:]
    }

    /// Why they can't go on the scenarios in `folder`, or nil: only the repository's own sites, all
    /// development. Never an unseen set's, which are read by path from outside it.
    static func refusal(_ folder: URL) -> String? {
        let own = Repository.root.appending(path: "Eval").standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard !(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/").hasPrefix(own) else { return nil }
        return "--links is for the repository's own development sites, in Eval/: never for an unseen set"
    }
}
