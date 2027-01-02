import Foundation
import OmlxConnectorCore

/// Identity and help text specific to the MCP server executable.
///
/// Split out of the shared `AppVersion` when the module gained a second
/// executable: the version is common to both, but the binary name, the MCP
/// `serverInfo.name`, and this help text describe only the server. Keeping them
/// here means `OmlxConnectorCore` never has to know that MCP exists.
enum MCPIdentity {
    /// Binary / product name. MUST equal the on-disk filename in ~/bin.
    static let name = "OmlxConnectorMCP"

    /// MCP `serverInfo.name`. MUST equal `mcpb/manifest.json` -> name.
    /// Claude Desktop silently drops the entire server on mismatch.
    static let mcpServerName = "omlx-connector"

    static var versionString: String { "\(name) \(AppVersion.current)" }

    static var helpMessage: String {
        """
        \(name) \(AppVersion.current) — delegate work to local models on oMLX

        Sends text tasks to an oMLX server: by default one on this machine, or one on
        another Mac you own (see the README). To keep a text from the cloud model that
        calls the tools, give them the path of a file: text in a tool call has already
        been sent to that model.

        This is usage 2 — Claude answers you and hands selected work to a local
        model. For usage 1, where the local model is the agent itself, run
        `omlx-claude` instead.

        USAGE
          \(name)                 Run as an MCP server over stdio (default)
          \(name) --ping          Check that the oMLX server is reachable, then exit
          \(name) --call <tool> [<json>|-]
                                  Run one tool with these arguments, or with those from
                                  the input, print its reply, then exit. Other users of
                                  this machine can see a command line, and the shell keeps
                                  it: give a confidential text with - or as input_path.
          \(name) --version, -v   Print version
          \(name) --help, -h      Print this message

        ENVIRONMENT
          OMLX_BASE_URL     oMLX server base URL (default: \(OmlxConfig.defaultBaseURL))
                            Only the scheme, host and port: a path other than /v1 is
                            refused. Non-loopback hosts are refused unless
                            OMLX_ALLOW_REMOTE=1.
          OMLX_ALLOW_REMOTE Set to 1 to permit a non-loopback host. Only do this for a
                            machine you control; the privacy guarantee is that content
                            stays on hardware you own. An SSH forward to a port on this
                            machine is usually the better way: see the README.
          OMLX_TOKEN        API key of the oMLX server, if it requires one. When it is
                            not set, the key in the settings of oMLX on this machine is
                            used, for the address in those settings only. Sent only to
                            the address in OMLX_BASE_URL, and to another machine only
                            over https or through an SSH forward. With a key and an
                            http address on another machine, nothing is sent.
          OMLX_MODEL        Default model id. If unset, the server picks a model for
                            text: one that is loaded, and among those one that you
                            marked in oMLX as a favorite or pinned. It never picks one
                            for OCR or speech, or one that is hidden in oMLX.
          OMLX_TIMEOUT      Per-request timeout in seconds (default: \(Int(OmlxConfig.defaultTimeout))).
                            Cold-starting a large model can take 30s or more.
        """
    }
}
