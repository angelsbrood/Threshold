import ArgumentParser

@main
struct ThresholdDev: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "threshold-dev",
        abstract: "Development tool for Threshold: the clean room, end to end.",
        subcommands: [Image.self, VM.self, Run.self, SignIn.self, SignOut.self, Shop.self, Probe.self]
    )
}

/// The error a command throws until its work item lands.
struct NotBuiltYet: Error, CustomStringConvertible {
    let workItem: Int
    var description: String { "not built yet: work item \(workItem)" }
}

enum ProviderName: String, CaseIterable, ExpressibleByArgument {
    case openai
    case claude
}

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

// MARK: - vm

struct VM: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "vm",
        abstract: "Start or stop a clean room by hand, for debugging.",
        subcommands: [Up.self, Down.self]
    )

    struct Up: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Clone the golden image, boot it headless and wait for the guest helper."
        )
        func run() async throws { throw NotBuiltYet(workItem: 3) }
    }

    struct Down: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Stop the clean room and delete its disk clone."
        )
        func run() async throws { throw NotBuiltYet(workItem: 3) }
    }
}

// MARK: - run

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run one task in a fresh clean room up to checkout, then report."
    )

    @Option(help: "The provider whose model drives the clean room.")
    var provider: ProviderName

    @Option(help: "The task, as the person would state it.")
    var task: String

    func run() async throws { throw NotBuiltYet(workItem: 8) }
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
            abstract: "Launch Claude Code's own sign-in, then check `claude auth status`. Threshold never handles the credential."
        )
        func run() async throws { throw NotBuiltYet(workItem: 7) }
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

// MARK: - shop

struct Shop: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run the mock shop on the VM network's host-side address.",
        subcommands: [Start.self, Reset.self]
    )

    struct Start: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Start the mock shop and its request log."
        )
        func run() async throws { throw NotBuiltYet(workItem: 5) }
    }

    struct Reset: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Empty the cart and start a fresh request log."
        )
        func run() async throws { throw NotBuiltYet(workItem: 5) }
    }
}
