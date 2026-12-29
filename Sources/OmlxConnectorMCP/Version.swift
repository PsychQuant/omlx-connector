import Foundation

/// Single source of truth for version and identity strings.
///
/// `scripts/build-release.sh` hard-fails if any mirror of these values drifts
/// (mcpb/manifest.json, plugin/.claude-plugin/plugin.json,
/// .claude-plugin/marketplace.json).
enum AppVersion {
    static let current = "0.3.1"

    /// Binary / product name. MUST equal the on-disk filename in ~/bin.
    static let name = "OmlxConnectorMCP"

    /// MCP `serverInfo.name`. MUST equal `mcpb/manifest.json` -> name.
    /// Claude Desktop silently drops the entire server on mismatch.
    static let mcpServerName = "omlx-connector"

    static let displayName = "oMLX Connector"

    static var versionString: String { "\(name) \(current)" }

    static var helpMessage: String {
        """
        \(name) \(current) — delegate work to local models on oMLX

        Sends text tasks to an oMLX server running on this machine. To keep a text from
        the cloud model that calls the tools, give them the path of a file: text in a
        tool call has already been sent to that model.

        USAGE
          \(name)                 Run as an MCP server over stdio (default)
          \(name) --ping          Check that the oMLX server is reachable, then exit
          \(name) --version, -v   Print version
          \(name) --help, -h      Print this message

        ENVIRONMENT
          OMLX_BASE_URL     oMLX server base URL (default: \(OmlxConfig.defaultBaseURL))
                            Non-loopback hosts are refused unless OMLX_ALLOW_REMOTE=1.
          OMLX_ALLOW_REMOTE Set to 1 to permit a non-loopback host. Only do this for a
                            machine you control; the privacy guarantee is that content
                            stays on hardware you own.
          OMLX_TOKEN        API key of the oMLX server, if it requires one. Sent only to
                            the address in OMLX_BASE_URL, and to another machine only
                            over https.
          OMLX_MODEL        Default model id. If unset, the server picks the first
                            model reported by /v1/models at call time.
          OMLX_TIMEOUT      Per-request timeout in seconds (default: \(Int(OmlxConfig.defaultTimeout))).
                            local_translate waits at least 600.
                            Cold-starting a large model can take 30s or more.
        """
    }
}
