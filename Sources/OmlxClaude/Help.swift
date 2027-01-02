import Foundation
import OmlxConnectorCore

enum LauncherIdentity {
    /// Binary / product name. MUST equal the on-disk filename in ~/bin.
    static let name = "omlx-claude"

    static var versionString: String { "\(name) \(AppVersion.current)" }

    static var helpMessage: String {
        """
        \(name) \(AppVersion.current) — run Claude Code itself on a local model

        This is usage 1: the local model *is* the agent, and Claude is not involved.
        For usage 2 — Claude answering you and handing selected work to a local
        model — install the MCP server; see the README.

        USAGE
          \(name)                          Pick a model interactively
          \(name) --model <model-id>       Use a specific model
          \(name) --model <id> -p "..."    Non-interactive, one question
          \(name) --version, -v            Print version
          \(name) --help, -h               Print this message

        Every other argument is forwarded to Claude Code untouched, so --resume,
        --continue and the rest behave as they always do. One exception: this launch
        turns auto mode off, which also overrides --permission-mode auto. See AUTO
        MODE below.

        FLAGS THAT DO NOT REACH CLAUDE CODE
        These belong to oMLX. `omlx launch` parses them itself, so `claude` never
        sees them:

          --model      selects the *oMLX* model to serve, which oMLX then maps onto
                       Claude Code's tiers. This is not `claude --model`.
          --host       oMLX server host      (default: see ENVIRONMENT)
          --port       oMLX server port      (default: see ENVIRONMENT)
          --api-key    oMLX server API key
          --opus / --sonnet / --haiku        per-tier model overrides
          --cross-session                    see `omlx launch --help`
          --tools-profile                    see `omlx launch --help`

        oMLX matches flags with argparse, which also accepts unambiguous prefixes —
        so an abbreviation of one of the names above is absorbed too, rather than
        forwarded. Spell Claude Code's flags in full. One of them is a prefix of oMLX's
        --tools-profile even then: put --tools after a `--`, as in
        `\(name) --model m -- --tools Read`.

        WHAT OMLX ADDS ON ITS OWN
        `--disallowedTools LSP` is injected unless you pass your own
        --disallowedTools. A language server attaching mid-session appends its whole
        schema to the tools array, which re-prefills the conversation on a
        prefix-caching server (jundot/omlx#2349). Pass your own --disallowedTools to
        take that decision back.

        ENVIRONMENT
        The server address is worked out the way `omlx launch` works it out, so the
        address checked here is the one oMLX connects to: --host / --port, then
        OMLX_URL, then OMLX_HOST / OMLX_PORT, then server.host / server.port in oMLX's
        settings.json, then \(ProbeTarget.defaultHost):\(ProbeTarget.defaultPort). A comma list
        connects to its first entry, and a wildcard bind (0.0.0.0, ::) to \(ProbeTarget.defaultHost).
        When oMLX also serves HTTPS, it is always \(ProbeTarget.defaultHost), as in oMLX itself.

          OMLX_URL     http://host:port. oMLX does not read this variable, so it is
                       handed to `omlx launch` as --host / --port; flags you pass
                       override the part they name. https, a path, a query or
                       credentials are refused — omlx launch could not use them.
          OMLX_TOKEN   Auth token for the oMLX server. --api-key outranks it. With
                       neither, no credential is asserted and oMLX's own configured
                       key is left in force. With OMLX_ALLOW_REMOTE=1 the key goes to
                       the other machine over plain http, as `omlx launch` sends it.
          OMLX_ALLOW_REMOTE
                       Set to exactly 1 to permit a non-loopback server. See below.
          OMLX_ALLOW_AUTO_MODE
                       Set to exactly 1 to leave Claude Code's auto mode alone. See
                       AUTO MODE below.

        AUTO MODE
        This launch asserts `disableAutoMode`, so the session does not start in auto
        mode and `auto` is absent from the Shift+Tab cycle. Auto mode is Claude Code's
        built-in starting mode on Pro, Max and Team plans (Claude Code 2.1.228 and later;
        2.1.233 on native Windows): a classifier reviews each action instead of you. That
        trade is calibrated for a hosted model doing the acting — and replacing the acting
        model with a local one is the entire point of this command, so the calibration no
        longer holds. This assertion is what turns it off: with Claude Code 2.1.300 the
        same session without it starts in auto, local model or not.

        Passing --permission-mode auto is overridden by this, and you will be told when
        that happens rather than left to find out. To keep auto mode, set
        OMLX_ALLOW_AUTO_MODE=1; exactly 1, as with OMLX_ALLOW_REMOTE.

        Two limits worth stating plainly. Managed (MDM/policy) settings outrank
        --settings, so a policy that leaves auto mode on wins and is only named here. And
        a --settings of your own replaces ours, this key included; see below.

        THE LOOPBACK GATE
        A non-loopback address — from any of the sources above — is refused unless
        OMLX_ALLOW_REMOTE=1. So is one this command cannot read the way oMLX does: an
        OMLX_PORT Python might parse differently, or a settings.json it cannot parse. This
        is not caution about the preflight: the address resolved here is written into
        ANTHROPIC_BASE_URL through --settings, which outranks every settings file you
        write, so a remote one takes the entire session and the API token with it. The
        MCP server applies the same rule to the same policy. Set OMLX_ALLOW_REMOTE=1
        only for an oMLX instance on a machine you own.

        One scope beats --settings: managed (MDM / policy) settings, which this command
        cannot override. It refuses to launch when policy sets ANTHROPIC_BASE_URL off
        this machine, turns on a cloud provider switch (CLAUDE_CODE_USE_BEDROCK and its
        siblings, which this launch otherwise asserts off), sets a no_proxy without the
        server's address, names a policyHelper, or cannot be read the way Claude Code
        reads it. Of its other keys, those that change what this launch or oMLX sets are
        named at launch. The rest are not, telemetry that exports the conversation
        included. Read here: managed-settings.json, managed-settings.d/*.json and the
        com.anthropic.claudecode MDM profile. Not readable here: server-managed settings
        from the claude.ai console — Claude Code's documentation says it skips them when
        ANTHROPIC_BASE_URL points somewhere other than Anthropic's API, as this launch's
        does.

        Not checked: how Claude Code is signed in. An organisation can have its users sign
        in to a gateway or a provider of its own, and this has not been tried with such an
        account. If yours does, check where a session goes before you rely on this command.

        IF YOU PASS YOUR OWN --settings
        Claude Code reads only the LAST one and discards the rest — it does not merge
        them. Yours is forwarded after this launch's, so yours replaces the whole
        override, not just the keys it names: the base URL, the credential, the
        timeout, disableAutoMode, all of it. This launch says so when it sees one.

        Yours therefore has to set, in "env", every key that decides where the session
        goes: ANTHROPIC_BASE_URL on this machine, each provider switch to "0", and NO_PROXY
        and no_proxy with the server's address. If one is missing, this launch refuses and
        prints what to add. Claude Code would otherwise take it from your other settings,
        where it can name another machine. Next to "env" it may hold only what this launch
        sets itself: Claude Code skips the whole file when it does not accept a value. Put
        other settings in your user or project settings. See issue #10.

        ON CLAUDE_CODE_DISABLE_1M_CONTEXT
        This launch sets it, and you should not read that as bounding your context.
        Claude Code honours it only for model ids it recognizes, and an oMLX-served
        id never is — it will tell you so itself at startup. It is therefore NOT a
        fix for jundot/omlx#2716; see issue #6 in this repository.

        YOUR SETTINGS
        This command changes none of them. The session does, like every session of
        Claude Code: /model and /config save your choice for later sessions too.
        In the list of /model, `s` instead of Enter changes the model for this session
        only. The files of this launch are in ~/Library/Caches/omlx-claude. They go away
        after the session, or at a later launch when something still used them. A
        background session uses them until `claude rm`.

        WHY THIS EXISTS RATHER THAN `omlx launch claude`
        `omlx launch claude` passes its configuration as environment variables, but
        Claude Code ranks a settings-file `env` block above inherited environment.
        Anyone whose ~/.claude/settings.json sets ANTHROPIC_BASE_URL — common with
        gateway or rate-limiting plugins — has the launcher's value silently
        overridden, and the failure reads as `401 Invalid bearer token` while the
        oMLX log shows nothing arrived (jundot/omlx#2715). This command re-asserts
        those keys through --settings, a CLI argument, which outranks user, project and
        local settings and applies to this launch only. Managed/policy settings still
        outrank it; see above.
        """
    }
}
