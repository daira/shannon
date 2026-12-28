#!/usr/bin/env bats
# Tests for hooks/check-search-scope.sh.
#
# See ../docs/testing.md for the per-case table this suite implements.

setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../hooks/check-search-scope.sh"
}

# Build a `Bash` PreToolUse payload via jq (so the command string can
# safely contain shell metacharacters) and pipe it to the script.
feed_cmd() {
    local payload
    payload=$(jq -nc --arg cmd "$1" '{tool_name: "Bash", tool_input: {command: $cmd}}')
    bash "$SCRIPT" <<< "$payload"
}

# Pipe a raw payload (for malformed / missing-field cases).
feed_raw() {
    bash "$SCRIPT" <<< "$1"
}

denied() {
    [ "$status" -eq 0 ]
    [[ "$output" == *'"permissionDecision": "deny"'* ]]
}

passed() {
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "parses without syntax errors" {
    run bash -n "$SCRIPT"
    [ "$status" -eq 0 ]
}

# ---- find ----------------------------------------------------------------

@test "find from the root is denied" {
    run feed_cmd 'find / -name foo'
    denied
    [[ "$output" == *"find /"* ]]
    [[ "$output" == *"feedback_filesystem_scope.md"* ]]
}

@test "find from a home directory by its path is denied, even with a depth limit" {
    run feed_cmd 'find /Users/someone -maxdepth 6 -type f -name "zip-0274*"'
    denied
}

@test "find from ~ is denied" {
    run feed_cmd 'find ~ -name foo'
    denied
}

@test "find from ~/ is denied" {
    run feed_cmd 'find ~/ -name foo'
    denied
}

@test "find from a quoted \$HOME is denied" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'find "$HOME" -name foo'
    denied
}

@test "find from \${HOME} is denied" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'find ${HOME} -type d'
    denied
}

@test "find from /home/NAME on Linux is denied" {
    run feed_cmd 'find /home/someone -name foo'
    denied
}

@test "find from /tmp is denied" {
    run feed_cmd 'find /tmp -name "*.log"'
    denied
}

@test "find from /private/tmp is denied" {
    run feed_cmd 'find /private/tmp -name "*.log"'
    denied
}

@test "find from /etc is denied" {
    run feed_cmd 'find /etc -name "*.conf"'
    denied
}

@test "find from a glob over home directories is denied" {
    run feed_cmd 'find /Users/* -name foo'
    denied
}

@test "find with a root as its second path is denied" {
    run feed_cmd 'find . /usr -name foo'
    denied
}

@test "find after options that precede the paths is denied" {
    run feed_cmd 'find -L / -name foo'
    denied
}

@test "find by its full path is denied" {
    run feed_cmd '/usr/bin/find / -name foo'
    denied
}

@test "the two finds that a subagent ran over a home directory are denied" {
    run feed_cmd 'find /Users/someone -maxdepth 6 -type f \( -name "zip-0274*" -o -name "zip-274*" \) 2>/dev/null | head; find /Users/someone -maxdepth 5 -type d -name "bonsai*" 2>/dev/null | head'
    denied
}

@test "find in the current directory passes" {
    run feed_cmd 'find . -name foo'
    passed
}

@test "find with no path passes" {
    run feed_cmd 'find -name foo'
    passed
}

@test "find below a home directory passes" {
    run feed_cmd 'find /Users/someone/project -name foo'
    passed
}

@test "find below ~ passes" {
    run feed_cmd 'find ~/project/src -name "*.rs"'
    passed
}

@test "find below /tmp in the harness's own scratch directory passes" {
    run feed_cmd 'find /tmp/claude-501/session/scratchpad -name foo'
    passed
}

@test "a root that is only the argument of a find test passes" {
    run feed_cmd 'find . -newer / -name foo'
    passed
}

# ---- grep, rg, fd --------------------------------------------------------

@test "grep -r from the root is denied" {
    run feed_cmd 'grep -r needle /'
    denied
}

@test "grep -rn from ~ is denied" {
    run feed_cmd 'grep -rn needle ~'
    denied
}

@test "grep -R from a home directory is denied" {
    run feed_cmd 'grep -R needle /Users/someone'
    denied
}

@test "grep --recursive from /etc is denied" {
    run feed_cmd 'grep --recursive needle /etc'
    denied
}

@test "rgrep from /usr is denied" {
    run feed_cmd 'rgrep needle /usr'
    denied
}

@test "rg from \$HOME is denied" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'rg needle $HOME'
    denied
}

@test "fd from the root is denied" {
    run feed_cmd 'fd needle /'
    denied
}

@test "grep that is not recursive passes on a system file" {
    run feed_cmd 'grep needle /etc/hosts'
    passed
}

@test "grep that is not recursive passes even on a root" {
    run feed_cmd 'grep -n needle /etc'
    passed
}

@test "grep -r in the current directory passes" {
    run feed_cmd 'grep -rn needle .'
    passed
}

@test "grep -r below a home directory passes" {
    run feed_cmd 'grep -r needle ~/project'
    passed
}

@test "grep -r on the output of a command substitution passes" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'grep -rn needle $(git rev-parse --show-toplevel)'
    passed
}

@test "rg with no path passes" {
    run feed_cmd 'rg needle'
    passed
}

# ---- how a command is read ----------------------------------------------

@test "a search after && is denied" {
    run feed_cmd 'cd src && find / -name foo'
    denied
}

@test "a search after a pipe is denied" {
    run feed_cmd 'echo start | grep -r needle /var'
    denied
}

@test "a search on a later line is denied" {
    run feed_cmd $'cd src\nfind ~ -name foo'
    denied
}

@test "a search after an assignment and a wrapper is denied" {
    run feed_cmd 'LC_ALL=C sudo find / -name foo'
    denied
}

@test "a search inside an unquoted command substitution is denied" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'files=$(find ~ -name foo)'
    denied
}

@test "a search inside backticks is denied" {
    # shellcheck disable=SC2016  # the payload is text that the hook reads
    run feed_cmd 'files=`find /tmp -name foo`'
    denied
}

@test "a search inside an if is denied" {
    run feed_cmd 'if find / -name foo; then echo yes; fi'
    denied
}

@test "a search continued over a backslash and a newline is denied" {
    run feed_cmd $'find \\\n  / -name foo'
    denied
}

@test "the words of a search inside a quoted string pass" {
    run feed_cmd 'echo "do not run find / -name foo; it is slow"'
    passed
}

@test "the words of a search inside a single-quoted string pass" {
    run feed_cmd "git commit -m 'deny find / and grep -r x ~'"
    passed
}

@test "the words of a search inside a here-document pass" {
    run feed_cmd $'cat >> notes.md <<\'EOF\'\nfind / -name foo\ngrep -r needle ~\nEOF'
    passed
}

@test "a search after a here-document's terminator is denied" {
    run feed_cmd $'cat > notes.md <<\'EOF\'\nsome notes\nEOF\nfind / -name foo'
    denied
}

@test "a here-string is not taken for a here-document" {
    run feed_cmd $'cat <<<EOF\nfind / -name foo'
    denied
}

@test "a command that does not search passes" {
    run feed_cmd 'ls -la /tmp'
    passed
}

@test "a command that only names find passes" {
    run feed_cmd 'echo find /'
    passed
}

# ---- malformed input -----------------------------------------------------

@test "malformed JSON produces no output and exits 0" {
    run feed_raw 'not json at all'
    passed
}

@test "a payload with no command produces no output and exits 0" {
    run feed_raw '{"tool_name": "Bash", "tool_input": {}}'
    passed
}

@test "empty input produces no output and exits 0" {
    run feed_raw ''
    passed
}
