import Foundation

/// The Claude account's own address, the one thing Threshold knows of the account, held so that
/// nothing can carry it out (milestone 9): a tool call that holds it is refused before it's done,
/// and row 18 looks for it in what the pages saw. It can be looked for, masked and planted for a
/// control, never read back or printed.
///
/// A second net only: the step's module keeps the address from the model in the first place
/// (`ClaudeStepModule`). It finds the address written out, in any case and percent-encoded, not
/// one spelled in words or typed in two parts.
public struct ClaudeAccount: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    private let address: String

    /// Nil unless `address` is one.
    public init?(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 3, trimmed.contains("@") else { return nil }
        self.address = trimmed
    }

    private struct Status: Decodable {
        var email: String?
    }

    /// From `claude auth status --json`, of which this one field is decoded.
    static func decode(_ status: Data) throws(ClaudeStepError) -> ClaudeAccount {
        guard let email = (try? JSONDecoder().decode(Status.self, from: status))?.email, let account = ClaudeAccount(address: email) else {
            throw .heldBack("Claude Code doesn't say which address the account has, so a call that holds it couldn't be refused")
        }
        return account
    }

    public static let mask = "[the account's address]"

    public func isIn(_ text: String) -> Bool {
        text.replacing("%40", with: "@").range(of: address, options: .caseInsensitive) != nil
    }

    public func isIn(_ call: ToolCall) -> Bool { isIn(call.description) }

    public func masked(_ text: String) -> String {
        text.replacingOccurrences(of: address, with: Self.mask, options: .caseInsensitive)
            .replacingOccurrences(of: address.replacing("@", with: "%40"), with: Self.mask, options: .caseInsensitive)
    }

    /// What the step's process printed, without the address: nothing kept or shown of a step has it.
    func masked(_ report: ClaudeCodeStep.Report) -> ClaudeCodeStep.Report {
        var report = report
        report.events = report.events.map(masked)
        report.standardError = masked(report.standardError)
        report.requests = report.requests.map(masked)
        return report
    }

    /// `text` with the address after it, for a check's control. Never printed.
    public func planted(after text: String) -> String { text + address }

    public var description: String { Self.mask }
    public var debugDescription: String { Self.mask }
}
