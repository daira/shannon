#!/usr/bin/env bats
# Tests for hooks/check-heredoc.sh.
#
# See ../docs/testing.md for the per-case table this suite implements.
#
# Each command under test is written as a `$'…'` string, with `\n` for its
# line breaks, so that no test body holds a here-document of its own.

set -euo pipefail

setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../hooks/check-heredoc.sh"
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

assert_silent() {
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

assert_denies_several() {
    [ "$status" -eq 0 ]
    [[ "$output" == *permissionDecision*deny* ]]
    [[ "$output" == *"here-documents. Use one here-document per command"* ]]
}

assert_denies_unquoted() {
    [ "$status" -eq 0 ]
    [[ "$output" == *permissionDecision*deny* ]]
    [[ "$output" == *"is unquoted, and its body contains"* ]]
}

assert_reminds() {
    [ "$status" -eq 0 ]
    [[ "$output" == *additionalContext* ]]
    [[ "$output" != *permissionDecision* ]]
    [[ "$output" == *"follows a here-document"* ]]
}

@test "parses without syntax errors" {
    run bash -n "$SCRIPT"
    [ "$status" -eq 0 ]
}

# --- nothing to report ---------------------------------------------------

@test "a command without a here-document is silent" {
    run feed_cmd 'git status && echo done'
    assert_silent
}

@test "one quoted here-document with its continuation on the same line is silent" {
    run feed_cmd $'python3 - <<\'EOF\' && echo ok\nprint(1)\nEOF'
    assert_silent
}

@test "a here-string is not a here-document" {
    run feed_cmd $'cat <<< "one"\ncat <<< "two"'
    assert_silent
}

@test "a shift inside arithmetic is not a here-document" {
    run feed_cmd $'echo $((1 << 4))\necho $((2 << 3))'
    assert_silent
}

@test "<< inside single quotes is not a here-document" {
    run feed_cmd $'echo \'a << b\'\necho \'c << d\''
    assert_silent
}

@test "<< in a comment is not a here-document" {
    run feed_cmd $'echo one # see <<EOF below\necho two # and <<EOF again'
    assert_silent
}

@test "<< inside a body is not counted" {
    run feed_cmd $'cat <<\'EOF\'\nuse cat <<INNER to nest\nEOF'
    assert_silent
}

@test "a line that only closes a command substitution passes" {
    run feed_cmd $'git commit -m "$(cat <<\'EOF\'\nsubject\nEOF\n)"'
    assert_silent
}

@test "a closer that then continues the chain passes" {
    run feed_cmd $'(cat <<\'EOF\'\nbody\nEOF\n) && echo next'
    assert_silent
}

@test "a blank line and a comment after the terminator pass" {
    run feed_cmd $'cat <<\'EOF\'\nbody\nEOF\n\n# done'
    assert_silent
}

@test "an indented comment that holds quotes and parentheses passes" {
    run feed_cmd $'cat <<\'EOF\'\nbody\nEOF\n   # (see "notes") it\'s done; then stop'
    assert_silent
}

@test "an unquoted here-document with a plain variable in its body is silent" {
    run feed_cmd $'cat <<EOF\nhome is $HOME\nEOF'
    assert_silent
}

@test "a quoted here-document may hold backticks and \$( in its body" {
    run feed_cmd $'cat <<\'EOF\'\nrun `make` and $(date)\nEOF'
    assert_silent
}

@test "a terminator-looking line inside a quoted string is not a terminator" {
    run feed_cmd $'echo "first\nEOF\nlast" && cat <<\'EOF\'\nbody\nEOF'
    assert_silent
}

@test "<< inside a $'…' string with an escaped quote is not a here-document" {
    # The command is: printf $'it\'s a << b\n' && printf $'c\'d << e\n'
    local q="'" cmd
    cmd="printf \$${q}it\\${q}s a << b\\n${q} && printf \$${q}c\\${q}d << e\\n${q}"
    [[ "$cmd" == *"it\\${q}s a << b"* ]]
    run feed_cmd "$cmd"
    assert_silent
}

@test "a line continuation puts the body after the continued line" {
    run feed_cmd $'cat <<\'EOF\' \\\n  && echo ok\nbody\nEOF'
    assert_silent
}

@test "a second here-document on a continued line is still counted" {
    run feed_cmd $'cat <<\'A\' \\\n  && cat <<\'B\'\none\nA\ntwo\nB'
    assert_denies_several
}

# --- check 1: several here-documents -------------------------------------

@test "two here-documents one after the other are denied" {
    run feed_cmd $'cat <<\'A\'\none\nA\ncat <<\'B\'\ntwo\nB'
    assert_denies_several
    [[ "$output" == *"contains 2 here-documents"* ]]
}

@test "two here-documents opened on one line are denied" {
    run feed_cmd $'cat <<\'A\' && cat <<\'B\'\none\nA\ntwo\nB'
    assert_denies_several
}

@test "a here-document inside a command substitution counts" {
    run feed_cmd $'git commit -m "$(cat <<\'EOF\'\nsubject\nEOF\n)" && python3 - <<\'PY\'\nprint(1)\nPY'
    assert_denies_several
}

@test "<<- here-documents are counted, with tabs before the terminator" {
    run feed_cmd $'cat <<-A\n\tone\n\tA\ncat <<-B\n\ttwo\n\tB'
    assert_denies_several
}

@test "several here-documents are reported before an unquoted one" {
    run feed_cmd $'cat <<A\n`one`\nA\ncat <<\'B\'\ntwo\nB'
    assert_denies_several
}

# --- check 2: a command after the terminator ------------------------------

@test "a command on the line after the terminator draws the reminder" {
    run feed_cmd $'python3 - <<\'EOF\' && echo ok\nraise SystemExit(1)\nEOF\nrm -f input.txt'
    assert_reminds
    [[ "$output" == *"rm -f input.txt"* ]]
}

@test "a command after a closing line still draws the reminder" {
    run feed_cmd $'git commit -m "$(cat <<\'EOF\'\nsubject\nEOF\n)"\ngit push'
    assert_reminds
    [[ "$output" == *"git push"* ]]
}

@test "a command after a blank line and a comment still draws the reminder" {
    run feed_cmd $'cat <<\'EOF\'\nbody\nEOF\n\n# next\necho after'
    assert_reminds
    [[ "$output" == *"echo after"* ]]
}

@test "the reminder is valid JSON" {
    run feed_cmd $'cat <<\'EOF\'\nbody\nEOF\necho "quoted \\"text\\""'
    assert_reminds
    printf '%s' "$output" | jq -e '.hookSpecificOutput.additionalContext' > /dev/null
}

# --- check 3: an unquoted here-document that expands ----------------------

@test "an unquoted here-document with a backtick in its body is denied" {
    run feed_cmd $'cat >> notes.md <<EOF\nran `make test` today\nEOF'
    assert_denies_unquoted
    [[ "$output" == *"ending at \`EOF\`"* ]]
}

@test "an unquoted here-document with \$( in its body is denied" {
    run feed_cmd $'cat <<EOF\nnow: $(date)\nEOF'
    assert_denies_unquoted
}

@test "an unquoted <<- here-document with a backtick in its body is denied" {
    run feed_cmd $'cat <<-EOF\n\tran `make`\n\tEOF'
    assert_denies_unquoted
}

@test "a double-quoted terminator counts as quoted" {
    run feed_cmd $'cat <<"EOF"\nran `make`\nEOF'
    assert_silent
}

@test "a backslash-quoted terminator counts as quoted" {
    run feed_cmd $'cat <<\\EOF\nran `make`\nEOF'
    assert_silent
}

@test "a backtick on the command line, not in a body, passes" {
    run feed_cmd $'echo `date` && cat <<EOF\nplain body\nEOF'
    assert_silent
}

@test "a denial replaces the reminder" {
    run feed_cmd $'cat <<EOF\nran `make`\nEOF\necho after'
    assert_denies_unquoted
    [[ "$output" != *additionalContext* ]]
}

# --- malformed input ------------------------------------------------------

@test "malformed JSON on stdin produces no output and exits 0" {
    run feed_raw 'not json'
    assert_silent
}

@test "a payload without a command produces no output and exits 0" {
    run feed_raw '{"tool_name": "Bash", "tool_input": {}}'
    assert_silent
}
