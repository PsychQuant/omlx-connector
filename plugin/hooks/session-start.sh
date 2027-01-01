#!/bin/bash
# Keep ~/bin/omlx-claude current at the start of each session.
#
# The MCP server (usage 2) can update itself lazily — Claude Code runs its wrapper every
# time it starts the server. A command the user types has no equivalent moment, so this
# hook is it. It costs nothing when up to date: the version is read locally and no
# network call happens unless the pinned version has moved.
#
# The download, verification and install are in plugin/bin/fetch-release-binary.sh,
# shared with the MCP wrapper. They used to be inline here, which is how the round-2
# hardening ended up applied to this file and not to its twin.
set -u

BINARY_NAME="omlx-claude"
INSTALL_DIR="$HOME/bin"
BINARY="$INSTALL_DIR/$BINARY_NAME"

# oMLX itself is Apple-silicon only, so a non-arm64 host can never be useful here.
# Stay silent rather than explaining a command they were never going to run.
[[ "$(uname -m)" != "arm64" ]] && exit 0

# Derive the plugin root from this script's own location rather than trusting
# $CLAUDE_PLUGIN_ROOT to be exported into the hook's environment.
unset CDPATH   # a relative `cd` operand consults CDPATH; a decoy tree there would relocate this script
PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_JSON="$PLUGIN_ROOT/.claude-plugin/plugin.json"

DESIRED_VERSION=""
if [[ -f "$PLUGIN_JSON" ]]; then
    DESIRED_VERSION=$(grep -oE '"version":[[:space:]]*"[^"]+"' "$PLUGIN_JSON" 2>/dev/null \
        | head -1 | cut -d'"' -f4 || true)
fi

# What this hook prints on stdout goes to Claude, in every session, and its stderr is shown to
# nobody when it succeeds. So it is silent when there is nothing to say, and otherwise answers
# with `systemMessage`, which Claude Code shows to the user and not to the model.
tell_user() {
    local text=$1
    text=${text//\\/\\\\}; text=${text//\"/\\\"}; text=${text//$'\n'/\\n}
    printf '{"systemMessage":"%s"}\n' "$(printf '%s' "$text" | tr -d '\000-\037')"
}

HAD_IT=false; [[ -x "$BINARY" ]] && HAD_IT=true
SAID=$(bash "$PLUGIN_ROOT/bin/fetch-release-binary.sh" "$BINARY_NAME" "$DESIRED_VERSION" 2>&1 >/dev/null)

if [[ ! -x "$BINARY" ]]; then
    tell_user "${SAID:-$BINARY_NAME could not be installed}"
    exit 0
fi

MESSAGE=""
[[ "$SAID" == *": installed v"* ]] && MESSAGE="$SAID"

# Installed but unreachable is the failure mode people misread as "it didn't install".
# Say it once, when the command arrives, and not in every session after that.
case ":$PATH:" in
    *":$INSTALL_DIR:"*) ;;
    *) $HAD_IT || MESSAGE="$MESSAGE
$INSTALL_DIR is not on your PATH, so typing $BINARY_NAME will not find it. Add it with: echo 'export PATH=\"\$HOME/bin:\$PATH\"' >> ~/.zshrc" ;;
esac

[[ -n "$MESSAGE" ]] && tell_user "$MESSAGE"
exit 0
