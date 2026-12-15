import ArgumentParser
import Foundation
import Orchestrator
import Providers

@main
struct ThresholdDev: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "threshold-dev",
        abstract: "Development tool for Threshold: the clean room, end to end.",
        subcommands: [Image.self, VM.self, Run.self, SignIn.self, SignOut.self, ShopCommand.self, EndpointCommand.self, LinkCommand.self, PairCommand.self, PhoneCommand.self, LocalCommand.self, GrantsCommand.self, ScenariosCommand.self, SuiteCommand.self, Probe.self]
    )
}

/// The error a command throws until its work item lands.
struct NotBuiltYet: Error, CustomStringConvertible {
    let workItem: Int
    var description: String { "not built yet: work item \(workItem)" }
}

/// The providers `run` and `probe tools` take: Orchestrator's.
typealias ProviderName = Orchestrator.Provider

extension Orchestrator.Provider: @retroactive ExpressibleByArgument {}

// MARK: - image

struct Image: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage the golden Linux image.",
        subcommands: [Build.self]
    )

    struct Build: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Build the golden image from a Debian cloud image and the cloud-init seed.",
            discussion: """
            Downloads and checks the pinned Debian image if needed, builds the guest helper, \
            and boots a clone with no network device. Packages come through the room's egress \
            proxy, which lets the build reach deb.debian.org and nothing else. Guest/README.md \
            records the build.
            """
        )

        @Option(help: "The image configuration folder.")
        var config: String = Repository.root.appending(path: "Guest/image").path
        @Option(help: "A built guest helper. Without it, scripts/build.sh guest builds one.")
        var helper: String?
        @Option(help: "Where the golden image goes. Its build log and record go beside it.")
        var output: String = ThresholdPaths.images.appending(path: "golden.raw").path
        @Option(help: "Minutes the build may take.")
        var timeout: Int = 30

        func run() async throws { try await buildImage(self) }
    }
}

// MARK: - signin / signout

struct SignIn: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signin",
        abstract: "Sign in to a provider with your own account.",
        subcommands: [OpenAI.self, Claude.self]
    )

    struct OpenAI: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "openai",
            abstract: "Sign in with ChatGPT and grant plan usage. Tokens go to the host Keychain."
        )
        func run() async throws { throw NotBuiltYet(workItem: 6) }
    }

    struct Claude: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "claude",
            abstract: "Check Threshold's Claude Code sign-in, and run Claude Code's own sign-in if it's missing. Threshold never handles the credential.",
            discussion: """
                Reads `claude auth status` for Threshold's Claude Code configuration directory. If it isn't signed in \
                to a Claude plan, runs `claude auth login --claudeai` in this terminal, then checks again. The sign-in \
                is Anthropic's own flow, and its credential stays in Claude Code's store (the login Keychain).
                """
        )
        @Option(help: "Threshold's Claude Code configuration directory.")
        var configDir: String = ThresholdPaths.claudeConfig.path

        func run() async throws {
            try await signInClaude(configDirectory: URL(filePath: configDir))
        }
    }
}

struct SignOut: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "signout",
        abstract: "Remove a provider sign-in that Threshold holds.",
        subcommands: [OpenAI.self]
    )

    struct OpenAI: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "openai",
            abstract: "Delete the ChatGPT tokens from the host Keychain."
        )
        func run() async throws { throw NotBuiltYet(workItem: 6) }
    }
}

// MARK: - signin claude

private func signInClaude(configDirectory: URL) async throws {
    let executable = ThresholdPaths.claudeExecutable
    try FileManager.default.createDirectory(at: configDirectory, withIntermediateDirectories: true)
    var status = try await ClaudeCodeStep.authStatus(executable: executable, configDirectory: configDirectory)
    if status.loggedIn, !status.onClaudePlan {
        throw Refusal(description: "Claude Code is signed in with \(status.authMethod ?? "an unknown method"), not a Claude plan. Threshold uses no API billing: sign out with CLAUDE_CONFIG_DIR set to \(configDirectory.path), then run this again")
    }
    if !status.loggedIn {
        print("[signin] Threshold's Claude Code isn't signed in. Starting Claude Code's own sign-in (claude auth login --claudeai).")
        print("[signin] If its page opens in a browser without your passkey, open the URL it prints in Safari instead.")
        let exit = try await ClaudeCodeStep.login(executable: executable, configDirectory: configDirectory)
        status = try await ClaudeCodeStep.authStatus(executable: executable, configDirectory: configDirectory)
        guard status.onClaudePlan else {
            throw Refusal(description: "the sign-in didn't complete (claude auth login exited \(exit)); Claude Code still isn't signed in to a Claude plan")
        }
    }
    print("[signin] Claude Code is signed in to a Claude \(status.subscriptionType?.capitalized ?? "") plan in \(configDirectory.path)" + (status.loginExpiresAt.map { ", login good until \($0)" } ?? "") + ". Threshold never reads the credential.")
}
