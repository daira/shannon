#!/usr/bin/env bats
# Tests for install.sh.
#
# See ../docs/testing.md for the per-case table this suite implements.
#
# Every test installs into a fresh CLAUDE_DIR under $BATS_TEST_TMPDIR, which the
# installer honours as the destination override, so the maintainer's real
# ~/.claude is never touched. Spot checks use one hook script and one seed
# memory; the installer treats every file of a kind the same way.

set -euo pipefail

setup() {
    SHANNON_DIR=$(cd "$BATS_TEST_DIRNAME/.." && pwd)
    SCRIPT="$SHANNON_DIR/install.sh"
    export CLAUDE_DIR="$BATS_TEST_TMPDIR/claude"
    HOOK=check-tmp-path.sh
    SEED=feedback_memory_size_budget.md
}

@test "parses without syntax errors" {
    run bash -n "$SCRIPT"
    [ "$status" -eq 0 ]
}

@test "--help prints the usage and exits 0" {
    run "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage: ./install.sh"* ]]
}

@test "an unknown option exits 2 with the usage" {
    run "$SCRIPT" --bogus
    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown option: --bogus"* ]]
    [[ "$output" == *"Usage: ./install.sh"* ]]
}

@test "copy install into an empty directory places copies and the settings snippet" {
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [ -f "$CLAUDE_DIR/$HOOK" ]
    [ ! -L "$CLAUDE_DIR/$HOOK" ]
    cmp -s "$SHANNON_DIR/hooks/$HOOK" "$CLAUDE_DIR/$HOOK"
    [ -f "$CLAUDE_DIR/jsonl-to-md.py" ]
    cmp -s "$SHANNON_DIR/bin/rewrap-check" "$CLAUDE_DIR/rewrap-check"
    cmp -s "$SHANNON_DIR/bin/long-sentences" "$CLAUDE_DIR/long-sentences"
    [ -x "$CLAUDE_DIR/long-sentences" ]
    cmp -s "$SHANNON_DIR/memory-seed/$SEED" "$CLAUDE_DIR/memory/$SEED"
    cmp -s "$SHANNON_DIR/claude-md/CLAUDE.example.md" "$CLAUDE_DIR/CLAUDE.md"
    cmp -s "$SHANNON_DIR/hooks/settings.json.snippet" "$CLAUDE_DIR/settings.json"
    [[ "$output" == *"installed (copy): $CLAUDE_DIR/$HOOK"* ]]
    [[ "$output" == *"Shannon install complete."* ]]
    [[ "$output" == *"Copy-mode notes"* ]]
}

@test "link install places symlinks into the checkout" {
    run "$SCRIPT" --link
    [ "$status" -eq 0 ]
    [ -L "$CLAUDE_DIR/$HOOK" ]
    [ "$(readlink "$CLAUDE_DIR/$HOOK")" = "$SHANNON_DIR/hooks/$HOOK" ]
    [ "$(readlink "$CLAUDE_DIR/rewrap-check")" = "$SHANNON_DIR/bin/rewrap-check" ]
    [ "$(readlink "$CLAUDE_DIR/long-sentences")" = "$SHANNON_DIR/bin/long-sentences" ]
    [ "$(readlink "$CLAUDE_DIR/memory/$SEED")" = "$SHANNON_DIR/memory-seed/$SEED" ]
    [ "$(readlink "$CLAUDE_DIR/CLAUDE.md")" = "$SHANNON_DIR/claude-md/CLAUDE.example.md" ]
    [[ "$output" == *"installed (link): $CLAUDE_DIR/$HOOK -> $SHANNON_DIR/hooks/$HOOK"* ]]
    [[ "$output" == *"Link-mode notes"* ]]
}

@test "a second run skips existing files and re-merges the settings" {
    "$SCRIPT" >/dev/null
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"skip (exists): $CLAUDE_DIR/$HOOK"* ]]
    [[ "$output" == *"skip (exists): $CLAUDE_DIR/memory/$SEED"* ]]
    [[ "$output" == *"skip (exists): $CLAUDE_DIR/CLAUDE.md"* ]]
    [[ "$output" != *"installed ("* ]]
    [[ "$output" == *"ok: PreToolUse/Bash"* ]]
    [[ "$output" == *"ok (already set): env/GIT_EDITOR"* ]]
    [[ "$output" == *"merged: $CLAUDE_DIR/settings.json (backup at $CLAUDE_DIR/settings.json.bak."* ]]
    cmp -s "$SHANNON_DIR/hooks/settings.json.snippet" "$CLAUDE_DIR"/settings.json.bak.*
}

@test "--dry-run creates nothing" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]
    [ ! -e "$CLAUDE_DIR" ]
    [[ "$output" == *"[dry-run] mkdir -p $CLAUDE_DIR $CLAUDE_DIR/memory"* ]]
    [[ "$output" == *"[dry-run] cp $SHANNON_DIR/hooks/$HOOK $CLAUDE_DIR/$HOOK"* ]]
    [[ "$output" == *"[dry-run] cp $SHANNON_DIR/hooks/settings.json.snippet $CLAUDE_DIR/settings.json"* ]]
}

@test "a broken symlink is skipped with a warning, without --force" {
    mkdir -p "$CLAUDE_DIR"
    ln -s "$BATS_TEST_TMPDIR/nowhere" "$CLAUDE_DIR/$HOOK"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"skip (BROKEN symlink): $CLAUDE_DIR/$HOOK -> $BATS_TEST_TMPDIR/nowhere"* ]]
    [[ "$output" == *"re-run with --force to repair"* ]]
    [ -L "$CLAUDE_DIR/$HOOK" ]
    [ ! -e "$CLAUDE_DIR/$HOOK" ]
}

@test "--force --link repairs a broken symlink" {
    mkdir -p "$CLAUDE_DIR"
    ln -s "$BATS_TEST_TMPDIR/nowhere" "$CLAUDE_DIR/$HOOK"
    run "$SCRIPT" --link --force
    [ "$status" -eq 0 ]
    [ "$(readlink "$CLAUDE_DIR/$HOOK")" = "$SHANNON_DIR/hooks/$HOOK" ]
    [[ "$output" == *"installed (link): $CLAUDE_DIR/$HOOK -> $SHANNON_DIR/hooks/$HOOK"* ]]
}

@test "--force replaces a mis-pointed symlink and leaves its old target alone" {
    mkdir -p "$CLAUDE_DIR"
    printf 'other\n' > "$BATS_TEST_TMPDIR/other"
    ln -s "$BATS_TEST_TMPDIR/other" "$CLAUDE_DIR/$HOOK"
    run "$SCRIPT" --link --force
    [ "$status" -eq 0 ]
    [ "$(readlink "$CLAUDE_DIR/$HOOK")" = "$SHANNON_DIR/hooks/$HOOK" ]
    [ "$(cat "$BATS_TEST_TMPDIR/other")" = "other" ]
}

@test "--force backs up a regular file before replacing it" {
    mkdir -p "$CLAUDE_DIR/memory"
    printf 'my edits\n' > "$CLAUDE_DIR/memory/$SEED"
    run "$SCRIPT" --force
    [ "$status" -eq 0 ]
    [[ "$output" == *"backed up: $CLAUDE_DIR/memory/$SEED -> $CLAUDE_DIR/memory/$SEED.bak."* ]]
    local backups=("$CLAUDE_DIR/memory/$SEED".bak.*)
    [ "${#backups[@]}" -eq 1 ]
    [ "$(cat "${backups[0]}")" = "my edits" ]
    cmp -s "$SHANNON_DIR/memory-seed/$SEED" "$CLAUDE_DIR/memory/$SEED"
}

@test "--force --dry-run reports the backup and the replacement without doing them" {
    mkdir -p "$CLAUDE_DIR/memory"
    printf 'my edits\n' > "$CLAUDE_DIR/memory/$SEED"
    run "$SCRIPT" --force --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"[dry-run] mv $CLAUDE_DIR/memory/$SEED $CLAUDE_DIR/memory/$SEED.bak."* ]]
    [[ "$output" == *"[dry-run] cp $SHANNON_DIR/memory-seed/$SEED $CLAUDE_DIR/memory/$SEED"* ]]
    [ "$(cat "$CLAUDE_DIR/memory/$SEED")" = "my edits" ]
    [ ! -e "$CLAUDE_DIR/$HOOK" ]
}

@test "the settings merge adds Shannon's commands and leaves the user's alone" {
    mkdir -p "$CLAUDE_DIR"
    cat > "$CLAUDE_DIR/settings.json" <<'EOF'
{
  "model": "opus",
  "env": { "GIT_EDITOR": "vim" },
  "hooks": {
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [ { "type": "command", "command": "echo mine" } ] }
    ]
  }
}
EOF
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"append: PreCompact/*"* ]]
    [[ "$output" == *"append: SessionStart/*"* ]]
    [[ "$output" == *"append: PreToolUse/Write|Edit"* ]]
    [[ "$output" == *"add: PreToolUse/Bash: exec ~/.claude/check-tmp-path.sh"* ]]
    [[ "$output" == *"append: env/GIT_SEQUENCE_EDITOR"* ]]
    [[ "$output" == *"skip (user-customized): env/GIT_EDITOR"* ]]
    local s="$CLAUDE_DIR/settings.json" snippet="$SHANNON_DIR/hooks/settings.json.snippet"
    [ "$(jq -r .model "$s")" = "opus" ]
    [ "$(jq -r .env.GIT_EDITOR "$s")" = "vim" ]
    [ "$(jq -r .env.GIT_SEQUENCE_EDITOR "$s")" = "true" ]
    [ "$(jq -r '.hooks.PreToolUse | length' "$s")" = "2" ]
    # The user's command stays first in its entry, and Shannon's follow it in the snippet's order.
    local bash='.hooks.PreToolUse[] | select(.matcher == "Bash") | [.hooks[].command]'
    [ "$(jq -c "$bash" "$s")" = "$(jq -c "[\"echo mine\"] + ($bash)" "$snippet")" ]
    [ "$(jq -r '.hooks.PreCompact[0].hooks[0].command' "$s")" = "$(jq -r '.hooks.PreCompact[0].hooks[0].command' "$snippet")" ]
    [ "$(jq -r .model "$CLAUDE_DIR"/settings.json.bak.*)" = "opus" ]
}

@test "entries with no tag get the commands that they lack" {
    # The settings of an earlier install, after the harness has rewritten them: no tag, one
    # command fewer in the Bash entry, and no entry for a newer event.
    mkdir -p "$CLAUDE_DIR"
    local snippet="$SHANNON_DIR/hooks/settings.json.snippet" s="$CLAUDE_DIR/settings.json"
    jq '.model = "opus"
        | del(.hooks.SubagentStart)
        | (.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks) |= .[:-1]' "$snippet" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"add: PreToolUse/Bash: exec ~/.claude/check-search-scope.sh"* ]]
    [[ "$output" == *"append: SubagentStart/*"* ]]
    [[ "$output" == *"ok: PreCompact/*"* ]]
    [[ "$output" != *"skip (user-customized): PreToolUse"* ]]
    [ "$(jq -cS .hooks "$s")" = "$(jq -cS .hooks "$snippet")" ]
    [ "$(jq -r .model "$s")" = "opus" ]
    # A further run finds nothing to do.
    cp "$s" "$BATS_TEST_TMPDIR/merged.json"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" != *"add: "* ]]
    [[ "$output" != *"append: SubagentStart"* ]]
    cmp -s "$BATS_TEST_TMPDIR/merged.json" "$s"
}

@test "entries that share a matcher are taken together" {
    # The user's entry comes first, and an entry of an earlier install follows it with one command
    # fewer than the snippet has.
    mkdir -p "$CLAUDE_DIR"
    local snippet="$SHANNON_DIR/hooks/settings.json.snippet" s="$CLAUDE_DIR/settings.json"
    local bash='.hooks.PreToolUse[] | select(.matcher == "Bash")'
    jq "{hooks: {PreToolUse: [
            {matcher: \"Bash\", hooks: [{type: \"command\", command: \"echo mine\"}]},
            ($bash | .hooks |= .[:-1])]}}" "$snippet" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"add: PreToolUse/Bash: exec ~/.claude/check-search-scope.sh"* ]]
    [[ "$output" != *"add: PreToolUse/Bash: exec ~/.claude/check-tmp-path.sh"* ]]
    # The user's entry is as it was, and the new command is beside Shannon's others.
    [ "$(jq -c "[$bash] | length" "$s")" = "2" ]
    [ "$(jq -c "[$bash][0].hooks" "$s")" = '[{"type":"command","command":"echo mine"}]' ]
    [ "$(jq -c "[$bash][1]" "$s")" = "$(jq -c "$bash" "$snippet")" ]
}

@test "a superseded command is removed with its entry where another entry has the replacement" {
    mkdir -p "$CLAUDE_DIR"
    local history="$SHANNON_DIR/hooks/settings-history.json" s="$CLAUDE_DIR/settings.json"
    jq '{hooks: {PreCompact: [
            {matcher: "*", hooks: [{type: "command", command: .superseded[0].by}]},
            {matcher: "manual", hooks: [{type: "command", command: .superseded[0].command}]},
            {matcher: "*", hooks: [{type: "command", command: .superseded[0].command}]}]}}' "$history" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"remove (superseded): PreCompact/*: "* ]]
    # Under another matcher the same command is not Shannon's, and its entry stays.
    [ "$(jq -c '[.hooks.PreCompact[] | [.matcher, .hooks[0].command]]' "$s")" \
        = "$(jq -c '[["*", .superseded[0].by], ["manual", .superseded[0].command]]' "$history")" ]
}

@test "a superseded command is overwritten in place, and what is the user's stays" {
    mkdir -p "$CLAUDE_DIR"
    local history="$SHANNON_DIR/hooks/settings-history.json" s="$CLAUDE_DIR/settings.json"
    jq '{hooks: {PreCompact: [{matcher: "*", hooks: [
            {type: "command", command: "echo before"},
            {type: "command", command: .superseded[0].command, timeout: 30},
            {type: "command", command: "echo after"}]}]}}' "$history" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"update: PreCompact/*: $(jq -r '.superseded[0].command' "$history")"* ]]
    local now
    now=$(jq -r '.superseded[0].by' "$history")
    [ "$(jq -c '[.hooks.PreCompact[0].hooks[].command]' "$s")" = "$(jq -cn --arg now "$now" '["echo before", $now, "echo after"]')" ]
    [ "$(jq -r '.hooks.PreCompact[0].hooks[1].timeout' "$s")" = "30" ]
}

@test "a superseded command is removed where its replacement is there already" {
    mkdir -p "$CLAUDE_DIR"
    local history="$SHANNON_DIR/hooks/settings-history.json" s="$CLAUDE_DIR/settings.json"
    jq '{hooks: {PreCompact: [{matcher: "*", hooks: [
            {type: "command", command: .superseded[0].command},
            {type: "command", command: .superseded[1].command},
            {type: "command", command: .superseded[0].by}]}]}}' "$history" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"remove (superseded): PreCompact/*: "* ]]
    [ "$(jq -c '[.hooks.PreCompact[0].hooks[].command]' "$s")" = "$(jq -c '[.superseded[0].by]' "$history")" ]
}

@test "the tag of the earlier scheme is removed from an entry that the merge handles" {
    mkdir -p "$CLAUDE_DIR"
    local s="$CLAUDE_DIR/settings.json"
    jq '.hooks.PreToolUse[]._shannon = true' "$SHANNON_DIR/hooks/settings.json.snippet" > "$s"
    run "$SCRIPT"
    [ "$status" -eq 0 ]
    [ "$(jq '[.. | objects | select(has("_shannon"))] | length' "$s")" = "0" ]
}

# A checkout of its own, so that a test can give the installer another snippet and history.
fake_checkout() {
    FAKE="$BATS_TEST_TMPDIR/fake"
    mkdir -p "$FAKE/hooks" "$FAKE/memory-seed" "$FAKE/claude-md" "$FAKE/bin"
    cp "$SCRIPT" "$FAKE/install.sh"
    printf 'template\n' > "$FAKE/claude-md/CLAUDE.example.md"
}

@test "a retired command is removed, with an entry that it leaves empty" {
    fake_checkout
    cat > "$FAKE/hooks/settings.json.snippet" <<'EOF'
{ "hooks": { "SessionStart": [ { "matcher": "*", "hooks": [ { "type": "command", "command": "exec ~/.claude/new.sh" } ] } ] } }
EOF
    cat > "$FAKE/hooks/settings-history.json" <<'EOF'
{ "superseded": [
    { "event": "Stop", "matcher": "*", "command": "exec ~/.claude/gone.sh", "by": null },
    { "event": "PreToolUse", "matcher": "Bash", "command": "exec ~/.claude/gone-too.sh", "by": null } ] }
EOF
    mkdir -p "$CLAUDE_DIR"
    cat > "$CLAUDE_DIR/settings.json" <<'EOF'
{
  "hooks": {
    "Stop": [ { "matcher": "*", "hooks": [ { "type": "command", "command": "exec ~/.claude/gone.sh" } ] } ],
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [
          { "type": "command", "command": "exec ~/.claude/gone-too.sh" },
          { "type": "command", "command": "echo mine" } ] },
      { "matcher": "Read", "hooks": [ { "type": "command", "command": "exec ~/.claude/gone-too.sh" } ] }
    ]
  }
}
EOF
    run "$FAKE/install.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"remove (retired): Stop/*: exec ~/.claude/gone.sh"* ]]
    [[ "$output" == *"remove (retired): PreToolUse/Bash: exec ~/.claude/gone-too.sh"* ]]
    [[ "$output" == *"append: SessionStart/*"* ]]
    local s="$CLAUDE_DIR/settings.json"
    [ "$(jq '.hooks | has("Stop")' "$s")" = "false" ]
    [ "$(jq -c '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command]' "$s")" = '["echo mine"]' ]
    # Under another matcher the same command is not Shannon's, and stays.
    [ "$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Read") | .hooks[0].command' "$s")" = "exec ~/.claude/gone-too.sh" ]
}

@test "the history's replacements are commands of the snippet, and its commands are not" {
    local snippet="$SHANNON_DIR/hooks/settings.json.snippet" history="$SHANNON_DIR/hooks/settings-history.json"
    local current
    current=$(jq -c '[.hooks | to_entries[] | .key as $event | .value[] | .matcher as $matcher
                      | .hooks[] | [$event, $matcher, .command]]' "$snippet")
    [ "$(jq 'length' <<< "$current")" -gt 0 ]
    # Prints each record that names a replacement which the snippet does not register, or a
    # command which it still registers.
    run jq -r --argjson current "$current" '.superseded[] | . as $r
        | select(($r.by != null and ($current | any(.[]; . == [$r.event, $r.matcher, $r.by]) | not))
                 or ($current | any(.[]; . == [$r.event, $r.matcher, $r.command])))
        | "\($r.event)/\($r.matcher): \($r.command)"' "$history"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "every command of an earlier snippet is in the snippet or in the history" {
    cd "$SHANNON_DIR"
    # The snippet's history is not there outside a git checkout, or in a shallow clone. The test is
    # then skipped, except in CI ($CI set), where it fails.
    local why=""
    if ! git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        why="not a git checkout"
    elif [ "$(git rev-parse --is-shallow-repository)" != "false" ]; then
        why="a shallow clone lacks the snippet's history"
    fi
    if [ -n "$why" ]; then
        [ -z "${CI:-}" ] || { echo "$why" >&2; return 1; }
        skip "$why"
    fi
    # shellcheck disable=SC2016  # a jq program: the variables are jq's
    local triples='.hooks | to_entries[] | .key as $event | .value[] | .matcher as $matcher
                   | .hooks[] | [$event, $matcher, .command] | @json'
    local known commits commit earlier triple missing=""
    known=$(jq -r "$triples" hooks/settings.json.snippet
            jq -r '.superseded[] | [.event, .matcher, .command] | @json' hooks/settings-history.json)
    commits=$(git log --format=%H -- hooks/settings.json.snippet)
    [ -n "$commits" ]
    for commit in $commits; do
        # An assignment, so that a snippet that cannot be read fails the test.
        earlier=$(git show "$commit:hooks/settings.json.snippet" | jq -r "$triples")
        [ -n "$earlier" ]
        while IFS= read -r triple; do
            grep -qxF -- "$triple" <<< "$known" || missing+="$commit: $triple"$'\n'
        done <<< "$earlier"
    done
    [ -z "$missing" ] || { printf 'not recorded:\n%s' "$missing"; false; }
}

@test "the settings merge requires jq" {
    mkdir -p "$CLAUDE_DIR" "$BATS_TEST_TMPDIR/tools"
    printf '{}\n' > "$CLAUDE_DIR/settings.json"
    local tool path
    for tool in bash dirname mkdir cp cat; do
        path=$(command -v "$tool") && ln -s "$path" "$BATS_TEST_TMPDIR/tools/$tool"
    done
    PATH="$BATS_TEST_TMPDIR/tools" run "$SCRIPT"
    [ "$status" -eq 1 ]
    [[ "$output" == *"jq is required to merge"* ]]
}
