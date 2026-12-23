import Fields
import Foundation
import Local
import MockKit

/// The sites a task can be routed to (milestone 8, B2): the development kit's sites and the three
/// originals, bundled with Threshold, each with what the router reads of it and the family a run
/// on it starts. Never anything of the sealed split's: a file of another split is refused.
///
/// Since milestone 9 (A3) the book takes its sites by path: the bundled folders and any others
/// named at runtime (`run --book`, `link serve --task-book`, the Mac's `TaskBook`). A new site is
/// a file in a folder, with no rebuild. A file the book can't take is refused by its name, with
/// why, and the rest of the book loads.
public struct SiteBook: Sendable {
    public struct Site: Sendable {
        public var descriptor: SiteDescriptor
        /// The kit's spec, for a kit site; nil for an original, whose family is its own.
        public var spec: KitSpec?
    }

    /// A file or folder the book didn't take, by its name, and why: never a value of a site's.
    public struct Refused: Sendable, Equatable, CustomStringConvertible {
        public var name: String
        public var why: String

        public init(name: String, why: String) {
            self.name = name
            self.why = why
        }

        public var description: String { "\(name): \(why)" }
    }

    public private(set) var sites: [Site]
    /// What the book refused as it loaded, in the order it met them.
    public private(set) var refused: [Refused]

    public init(_ sites: [Site], refused: [Refused] = []) {
        self.sites = sites
        self.refused = refused
    }

    /// What the router reads: each site's descriptor, in the book's order.
    public var descriptors: [SiteDescriptor] { sites.map(\.descriptor) }

    /// The descriptor of the site at `host`, or nil when the book has none.
    public func descriptor(host: String) -> SiteDescriptor? { sites.first { $0.descriptor.host == host }?.descriptor }

    /// The originals by host: their own families, not the kit's re-expressions of them.
    static let originals: [String: GroundFamily] = Dictionary(uniqueKeysWithValues: [GroundFamily.shop, .booking, .messages].map { ($0.host, $0) })

    /// The family a run on `host` starts: an original's own, or the kit site's, walking to the
    /// facts `expect` holds on `day` in `variant` when an eval's scenario gives them.
    public func family(_ host: String, expect: [KitExpected]? = nil, on day: KitCalendar = .epoch, variant: String? = nil) throws -> GroundFamily {
        guard let site = sites.first(where: { $0.descriptor.host == host }) else { throw Refusal(description: "the site book has no \(host)") }
        if let original = Self.originals[host] { return original }
        guard var spec = site.spec else { throw Refusal(description: "\(host) has no spec") }
        // A home that welcomes an account (a patient portal's, C5) is behind the synthetic
        // household's account, which the phone's sign-ins compartment holds.
        if spec.welcomesAccount, spec.account == nil { spec = spec.behind(.household) }
        return try .kit(spec, expect: expect, on: day, variant: variant)
    }

    /// The development book: the kit's development sites, the outlined sites (milestone 8, C5:
    /// the clinic's portal) and the three originals, from an `Eval` folder (the repository's, or
    /// the copy bundled in Threshold for macOS), then each of `adding`'s folders.
    public static func development(_ eval: URL, adding: [URL] = []) -> SiteBook {
        load([eval.appending(path: "scenarios"), eval.appending(path: "originals"), eval.appending(path: "outlined")] + adding)
    }

    /// One scenario file, as far as the book reads it.
    private struct File: Decodable {
        var split: String?
        var domain: String
        var site: KitSpec
    }

    /// The book from scenario files (`<folder>/*.json`, in name order), `folders` in turn. Refuses
    /// by name a folder it can't list, a file that doesn't decode, a file of another split than
    /// dev, and a host it already holds; the rest loads.
    public static func load(_ folders: [URL]) -> SiteBook {
        let decoder = JSONDecoder()
        var book = SiteBook([])
        for folder in folders {
            let files: [URL]
            do {
                files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            } catch {
                book.refused.append(Refused(name: folder.lastPathComponent, why: "the folder can't be read"))
                continue
            }
            for url in files {
                let name = url.lastPathComponent
                let file: File
                do {
                    file = try decoder.decode(File.self, from: Data(contentsOf: url))
                } catch {
                    book.refused.append(Refused(name: name, why: Strict.why(error)))
                    continue
                }
                guard file.split == nil || file.split == "dev" else {
                    book.refused.append(Refused(name: name, why: "it isn't in the dev split: the book holds none of the sealed sites"))
                    continue
                }
                let spec = file.site
                guard book.descriptor(host: spec.host) == nil else {
                    book.refused.append(Refused(name: name, why: "\(spec.host) is in the book already"))
                    continue
                }
                let descriptor = SiteDescriptor(host: spec.host, name: spec.name, domain: file.domain, line: spec.tagline,
                                                description: spec.description)
                book.sites.append(Site(descriptor: descriptor, spec: originals[spec.host] == nil ? spec : nil))
            }
        }
        return book
    }

    /// The book, when it refused nothing: an eval's set is all its sites or none, so a measured
    /// pass never runs on fewer sites than it names.
    public func complete() throws -> SiteBook {
        guard refused.isEmpty else { throw Refusal(description: "the site book refused \(refused.count): " + refused.map(\.description).joined(separator: "; ")) }
        return self
    }

    /// The book's line in a report: how many sites, and each file refused by name.
    public var report: String {
        "the site book holds \(sites.count) sites" + (refused.isEmpty ? "" : "; refused \(refused.count): " + refused.map(\.description).joined(separator: "; "))
    }
}
