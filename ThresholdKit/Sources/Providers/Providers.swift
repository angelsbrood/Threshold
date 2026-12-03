// Providers: the tool set and the adapters that carry one composed request to
// a provider and return one action.
//
// The tool set (screenshot, mouse move, click, drag, scroll, type, key, wait) is
// defined once, in `ToolSet`, and every adapter offers it unchanged. An adapter
// is a `StepProvider`: one request per step, recorded in the `RequestLog` as it's
// sent. Adapters reach providers only through the person's own sign-in, never an
// API key.
//
// - OpenAI: the Responses API under Sign in with ChatGPT plan usage (work item 6;
//   stubbed until there's a ChatGPT Plus or Pro account).
// - Claude: a request-scoped `claude -p`, offered the tool set by an MCP server
//   that executes nothing (work item 7).
