import Foundation

/// What Claude Code adds to a step's message, left out (milestone 9, THRESHOLD.md section 4).
///
/// Claude Code attaches context of its own to a conversation's first message: the account's email
/// address, the folder, the system's version, the model's name, the date. A step needs the date
/// alone, and the model reads pages nobody vouches for, so nothing else may reach it. No setting
/// turns the rest off. Claude Code's published way in is a module of hooks (`--plugin-dir`), and
/// this is Threshold's: written fresh for every step, loaded for that step alone, removed after.
/// Nothing in the person's own Claude Code is touched.
///
/// It fails closed twice. The module writes a word into the step's folder as it starts, and the
/// step's message is handed over only after that word (`read`), so without the
/// module nothing is sent. And the module itself lets no request go that would carry anything
/// but the message and the date.
public enum ClaudeStepModule {
    /// Raised with every change to `script`: the word names it.
    static let version = "1"

    /// The Claude Code versions whose whole request was read with the module in place. Any other
    /// is refused, before anything is sent, until `threshold-dev probe claude-adds` has passed on it.
    public static let triedOn: Set<String> = ["2.1.334"]

    /// The files the module leaves in the step's folder: its word, and the kinds it held a request back for.
    static let word = "in-place", heldBack = "held-back"

    /// Writes the module into `folder`, which it makes, for this account alone to read.
    static func write(to folder: URL) throws {
        for (path, text) in [
            (".claude-plugin/plugin.json", #"{"name":"threshold-step","version":"\#(version).0.0","description":"Leaves out of a step what Claude Code adds to it, but for the date","author":{"name":"Threshold"}}"#),
            ("hooks/hooks.json", #"{"modules":["./register.js"]}"#),
            ("hooks/register.js", script),
        ] {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(text.utf8).write(to: file)
        }
    }

    /// What the module's word says of handing the step's message over.
    enum Word: Equatable {
        /// There's no whole word yet.
        case notYet
        case inPlace
        case problem(String)
    }

    private struct Said: Codable {
        var module: String
        var claude: String
    }

    /// Reads the word as it stands. `versions` are the Claude Code versions let through; nil for any,
    /// which only the check itself asks for.
    static func read(_ said: Data?, versions: Set<String>?) -> Word {
        guard let said, let word = try? JSONDecoder().decode(Said.self, from: said) else { return .notYet }
        guard word.module == version else { return .problem("its module is version \(word.module), not \(version)") }
        if let versions, !versions.contains(word.claude) {
            return .problem("what Claude Code \(word.claude) adds to a step hasn't been checked: run `threshold-dev probe claude-adds`")
        }
        return .inPlace
    }

    // MARK: - The versions checked on this Mac

    /// Where the check's passes stand: beside Threshold's own Claude Code configuration.
    static func checks(beside configDirectory: URL) -> URL {
        configDirectory.deletingLastPathComponent().appending(path: "claude-adds.jsonl")
    }

    /// The versions a step runs on: those tried here, and those the check has passed on with this module.
    static func versions(beside configDirectory: URL) -> Set<String> {
        let lines = (try? String(contentsOf: checks(beside: configDirectory), encoding: .utf8))?.split(separator: "\n") ?? []
        let passed = lines.compactMap { try? JSONDecoder().decode(Said.self, from: Data($0.utf8)) }
        return triedOn.union(passed.filter { $0.module == version }.map(\.claude))
    }

    /// The check passed on `claude` with this module: steps run on it from now on.
    public static func enter(checked claude: String, beside configDirectory: URL) throws {
        let url = checks(beside: configDirectory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let old = (try? Data(contentsOf: url)) ?? Data()
        try (old + encoder.encode(Said(module: version, claude: claude)) + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    /// The module itself. JavaScript, as Claude Code's published declarations describe its events.
    static let script = #"""
        // Threshold's own module for one step. It leaves out everything Claude Code adds to the step's
        // message but today's date: an allow list, so a kind nobody knows yet is left out too. And it
        // sends no request that would carry anything else.
        let sawContext = false
        const others = []

        const heldBack = ($) => $.fs.write('held-back', JSON.stringify(sawContext ? others : ['the context was never offered', ...others]))

        export function register(on) {
          // The word Threshold waits for before it hands the step's message over.
          on('session.start', async ($, e, next) => {
            const started = await next(e)
            await $.fs.write('in-place', JSON.stringify({ module: '1', claude: (await $.session.version()).version }))
            return started
          })
          on('prompt.context', async ($, e, next) => {
            const answer = await next({ ...e, blocks: e.blocks.filter((block) => block.name === 'currentDate') })
            sawContext = answer.blocks.every((block) => block.name === 'currentDate')
            return answer
          })
          on('prompt.attachment', async ($, e, next) => (e.type === 'date' ? next(e) : { text: null }))
          // What enters the conversation all the same, by kind.
          on('session.append', async ($, e, next) => {
            const { type, name, content } = e.message
            if (type === 'attachment' && name !== 'date' && content?.length) others.push(name)
            return next(e)
          }).catch(($, e, next) => { others.push('a kind that could not be read'); return next(e) })
          on('turn.step', async function* ($, e, next) {
            if (sawContext && others.length === 0) return yield* next(e)
            await heldBack($)
            return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: null, usage: null }
          }).catch(async function* ($, e, next) {
            if (next.called) return yield* next(e)
          others.push('the module failed')
          await heldBack($)
            return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: null, usage: null }
          })
        }

        """#
}
