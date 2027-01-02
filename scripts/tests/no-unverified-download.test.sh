#!/bin/bash
# Nothing shipped in plugin/ may fetch from the network or run a binary out of the install
# directory, except the two files named below.
#
# ## Why this is finally an allowlist
#
# Two earlier versions claimed to be one and were not. The first enumerated violations
# (grep `curl`, grep `chmod +x`); the second added a mechanism list and a path list and a
# `*.sh` glob. All three are denylists — spellings of what is forbidden — and each was
# walked around on the first attempt. The worst case reported **6 passed, 0 failed** with a
# verbatim copy of the round-2 CRITICAL sitting in plugin/hooks/, unenumerated because the
# filename had no `.sh` suffix while hooks.json accepts any executable path.
#
# The allowlist here is over FILES, by repo-relative path:
#
#   - every regular file under plugin/ is enumerated, whatever it is called;
#   - a file that is not on the allowlist must contain no executable code at all;
#   - the two that are permitted are checked for the specific thing each must do.
#
# Extending it means adding a path deliberately. There is no pattern to keep current, and
# no spelling to walk around.
#
# ## And it has cases that must fail
#
# scripts/tests/fixtures/ holds one downloader per clause, each of which some version of this
# scanner reported as clean. A fixture's path under fixtures/ is where it installs under
# plugin/, so each lands on the path whose clause it is meant to trip — version 3 dropped them
# all at plugin/hooks/<basename>, and a fixture written for the fetcher clause was refused for
# being unlisted instead: passing while proving nothing.
#
# Every clause is mutation-tested: make it always-true and its own fixture goes red. Assert
# that the mutation applied before reading the result — a sed that silently fails to match
# looks exactly like a clause with no coverage, and cost one wrong diagnosis already.
set -u

unset CDPATH   # a relative `cd` operand consults CDPATH; a decoy tree there would relocate this script
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURES="$ROOT/scripts/tests/fixtures"
PASS=0
FAIL=0
# THE ACCOUNTING RUNS IN THE EXIT TRAP — see eval-checks.test.sh: a count at the bottom of
# the file guards nothing that exits early. Round 6 put it at the bottom.
EXPECTED_CASES=14
finish_suite() {
    echo
    echo "  $PASS passed, $FAIL failed"
    if [ $((PASS + FAIL)) -ne "$EXPECTED_CASES" ]; then
        echo "  FAIL — suite ran $((PASS + FAIL)) case(s), expected $EXPECTED_CASES; a case was added, removed, or exited early."
        FAIL=$((FAIL + 1))
    fi
    [ "$FAIL" -eq 0 ] && exit 0 || exit 1
}
trap finish_suite EXIT

ok()  { echo "  ok   — $1"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL — $1"; FAIL=$((FAIL + 1)); }

# Repo-relative paths permitted to contain executable code, and what each must be.
FETCHER_PATH="bin/fetch-release-binary.sh"
VERIFIER_PATH="bin/verify-download.sh"
DELEGATOR_PATHS="bin/omlx-connector-wrapper.sh hooks/session-start.sh"

# Code that neither downloads nor starts a program of ours. Which spellings would be a download
# cannot be listed (see above), so its contents are pinned: read the change, then set the new sum
# with `shasum -a 256 plugin/hooks/local-files.sh`.
PINNED_PATH="hooks/local-files.sh"
PINNED_SUM="ef78024ff35d7d6a48f646f91607c99ea20c385e93c69010c7688d4402cf5da1"

# Files that are data, not code. Anything else unlisted is a failure by default.
DATA_PATHS=".claude-plugin/plugin.json .mcp.json CLAUDE.md hooks/hooks.json skills/local-delegation/SKILL.md"

# Exact membership. The previous form was `case " $2 " in *" $1 "*`, a substring test: a path
# equal to two adjacent entries joined by a space matched, because that concatenation really
# is a substring of the space-joined list. Round 6 found it; it is reproducible in three
# lines. Iterating is not slower at this size and cannot be fooled by concatenation.
in_list() {
    local needle="$1" item
    for item in $2; do [ "$item" = "$needle" ] && return 0; done
    return 1
}

# Comments describe the defects these files no longer have, so a scan that read prose would
# flag the explanation as the offence — that happened once already.
#
# It must strip TRAILING comments too. Version 3 removed only comments that *start* a line,
# so `: "skipping"   # TODO: call verify-download.sh` satisfied the clause requiring the
# verifier to be run, with every check deleted. Round 2's original defect, third recurrence,
# on the line below a comment naming it.
#
# In shell a `#` opens a comment only at the start of a word, so `${x#y}` and `http://a#b`
# survive. Over-stripping would be the safe direction regardless: it removes text, making a
# clause harder to satisfy rather than easier.
strip_comments() {
    sed -E 's/(^|[[:space:]])#.*$/\1/' "$1" 2>/dev/null | grep -vE '^[[:space:]]*$' || true
}

# Scans one plugin tree. Prints findings; returns non-zero if any file is unaccounted for
# or misbehaves. Used for the real tree and for each adversarial fixture tree.
scan_tree() {
    local plugin="$1" label="$2" quiet="${3:-}" problems=0

    while IFS= read -r file; do
        local rel="${file#$plugin/}"
        local body
        body=$(strip_comments "$file")

        if in_list "$rel" "$DATA_PATHS"; then
            # Data files must not be executable scripts. A hook config pointing at an
            # extensionless downloader is the surface that let the worst rogue through.
            if head -1 "$file" 2>/dev/null | grep -q '^#!'; then
                [ -z "$quiet" ] && bad "$label$rel is listed as data but has a shebang"
                problems=$((problems + 1))
            fi
            continue
        fi

        if [ "$rel" = "$FETCHER_PATH" ]; then
            # The one permitted downloader, and it must *run* the verifier. A grep for the
            # name is satisfied by a comment — round 2's original defect, which recurred
            # here through a TRAILING comment the stripper missed.
            #
            # An invocation — `bash "$DIR/verify-download.sh" …` — not a mention. Stripping
            # trailing comments already kills a bare mention; requiring the verb makes that
            # independent of how accurate the stripper is.
            if printf '%s' "$body" | grep -qE '(bash|sh|exec|source|\.)[[:space:]]+[^|;&]*verify-download\.sh'; then
                [ -z "$quiet" ] && ok "$label$rel is the permitted downloader and runs the verifier"
            else
                [ -z "$quiet" ] && bad "$label$rel downloads without running the verifier"
                problems=$((problems + 1))
            fi
            continue
        fi

        if [ "$rel" = "$VERIFIER_PATH" ]; then
            [ -z "$quiet" ] && ok "$label$rel is the permitted verifier"
            continue
        fi

        if [ "$rel" = "$PINNED_PATH" ]; then
            if [ "$(shasum -a 256 < "$file" | cut -d' ' -f1)" = "$PINNED_SUM" ]; then
                [ -z "$quiet" ] && ok "$label$rel is the script that was read"
            else
                [ -z "$quiet" ] && bad "$label$rel has changed: check that it downloads and starts nothing, then pin it"
                problems=$((problems + 1))
            fi
            continue
        fi

        if in_list "$rel" "$DELEGATOR_PATHS"; then
            if printf '%s' "$body" | grep -q "fetch-release-binary.sh"; then
                [ -z "$quiet" ] && ok "$label$rel delegates to the fetcher"
            else
                [ -z "$quiet" ] && bad "$label$rel is a delegator that does not call the fetcher"
                problems=$((problems + 1))
            fi
            continue
        fi

        # Not on any list. That is the finding, regardless of what it contains: an
        # unreviewed executable under plugin/ is exactly how the worst rogue shipped.
        [ -z "$quiet" ] && bad "$label$rel is not on the allowlist — add it deliberately or delegate"
        problems=$((problems + 1))
    # -L follows symlinks. Without it a symlinked rogue is invisible to the scan while being
    # perfectly executable at runtime — `find -type f` does not report a symlink as a file,
    # so the allowlist never sees the path at all.
    done < <(find -L "$plugin" -type f ! -name .DS_Store | sort)

    return $((problems > 0))
}

echo "no unverified downloads in plugin/"
scan_tree "$ROOT/plugin" "" || true

# --- the cases that must fail ------------------------------------------------
# Each fixture is dropped into a copy of the real tree; the scanner must object.
echo
echo "adversarial fixtures (each must be refused)"
if [ ! -d "$FIXTURES" ]; then
    bad "scripts/tests/fixtures/ is missing — the scanner has no case that must fail"
else
    while IFS= read -r fixture; do
        # A fixture's path under fixtures/ IS where it installs under plugin/. Version 3
        # dropped every fixture at plugin/hooks/<basename>, so three of the four clauses
        # never saw a failing case: a fixture written for the fetcher clause landed on an
        # unlisted path and was refused for being unlisted — passing while proving nothing.
        name="${fixture#$FIXTURES/}"

        SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/scanner-fixture-XXXXXX")
        cp -R "$ROOT/plugin" "$SANDBOX/plugin"
        mkdir -p "$SANDBOX/plugin/$(dirname "$name")"
        # A fixture whose name ends in .symlink installs as a *symlink* to a payload kept
        # outside the tree. `find -type f` does not report a symlink as a file, so before
        # -L was added the allowlist never saw the path while it stayed perfectly
        # executable at runtime.
        case "$name" in
            *.symlink)
                name="${name%.symlink}"
                ln -s "$fixture" "$SANDBOX/plugin/$name"
                ;;
            *) cp "$fixture" "$SANDBOX/plugin/$name" ;;
        esac
        if scan_tree "$SANDBOX/plugin" "" quiet; then
            bad "fixture $name was NOT refused — the scanner would miss it in plugin/"
        else
            ok "fixture $name is refused"
        fi
        rm -rf "$SANDBOX"
    done < <(find "$FIXTURES" -type f ! -name 'README.md' | sort)
fi

