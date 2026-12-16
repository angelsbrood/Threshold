import Foundation
import Local
import MockKit

/// The sites a task can be routed to (milestone 8, B2): the development kit's sites and the three
/// originals, bundled with Threshold, each with what the router reads of it and the family a run
/// on it starts. Never anything of the sealed split's: a file of another split is refused.
public struct SiteBook: Sendable {
    public struct Site: Sendable {
        public var descriptor: SiteDescriptor
        /// The kit's spec, for a kit site; nil for an original, whose family is its own.
        public var spec: KitSpec?
    }

    public private(set) var sites: [Site]

    public init(_ sites: [Site]) {
        self.sites = sites
    }

    /// What the router reads: each site's descriptor, in the book's order.
    public var descriptors: [SiteDescriptor] { sites.map(\.descriptor) }

    /// The descriptor of the site at `host`, or nil when the book has none.
    public func descriptor(host: String) -> SiteDescriptor? { sites.first { $0.descriptor.host == host }?.descriptor }

    /// The originals by host: their own families, not the kit's re-expressions of them.
    static let originals: [String: GroundFamily] = Dictionary(uniqueKeysWithValues: [GroundFamily.shop, .booking, .messages].map { ($0.host, $0) })

    /// The family a run on `host` starts: an original's own, or the kit site's, walking to
    /// `expect` in `variant` when an eval's scenario gives them.
    public func family(_ host: String, expect: KitExpect? = nil, variant: String? = nil) throws -> GroundFamily {
        guard let site = sites.first(where: { $0.descriptor.host == host }) else { throw Refusal(description: "the site book has no \(host)") }
        if let original = Self.originals[host] { return original }
        guard var spec = site.spec else { throw Refusal(description: "\(host) has no spec") }
        // A patient portal (C5) is behind the synthetic household's account, which the phone's
        // sign-ins compartment holds.
        if spec.portal != nil, spec.account == nil { spec.account = .household }
        return try .kit(spec, expect: expect, variant: variant)
    }

    /// The development book: the kit's development sites, the outlined sites (milestone 8, C5:
    /// the clinic's portal) and the three originals, from an `Eval` folder (the repository's, or
    /// the copy bundled in Threshold for macOS).
    public static func development(_ eval: URL) throws -> SiteBook {
        try load([eval.appending(path: "scenarios"), eval.appending(path: "originals"), eval.appending(path: "outlined")])
    }

    /// One scenario file, as far as the book reads it.
    private struct File: Decodable {
        var split: String?
        var domain: String
        var site: KitSpec
    }

    /// The book from scenario files (`<folder>/*.json`, in name order), `folders` in turn. Refuses
    /// a file of another split than dev, and a host twice.
    public static func load(_ folders: [URL]) throws -> SiteBook {
        let decoder = JSONDecoder()
        var sites: [Site] = []
        for folder in folders {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in files {
                let file = try decoder.decode(File.self, from: Data(contentsOf: url))
                guard file.split == nil || file.split == "dev" else { throw Refusal(description: "\(url.lastPathComponent) isn't in the dev split: the book holds none of the sealed sites") }
                let spec = file.site
                guard !sites.contains(where: { $0.descriptor.host == spec.host }) else { throw Refusal(description: "\(spec.host) is in the book twice") }
                let descriptor = SiteDescriptor(host: spec.host, name: spec.name, kind: spec.kind.rawValue, domain: file.domain, line: spec.tagline)
                sites.append(Site(descriptor: descriptor, spec: originals[spec.host] == nil ? spec : nil))
            }
        }
        return SiteBook(sites)
    }
}
