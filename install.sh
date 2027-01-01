#!/usr/bin/env bash
# install.sh — install Shannon's hooks, utility scripts, seed memories, and
# `CLAUDE.md` template into the user's `~/.claude/` directory.
#
# See the Usage string below for details, and the post-install
# message at the end of this script for activation specifics.

set -euo pipefail

MODE="copy"
DRY_RUN=0
FORCE=0

usage() {
    cat <<'EOF'
Usage: ./install.sh [--copy | --link] [--force] [--dry-run]

Install Shannon's hooks, utility scripts, seed memories, and CLAUDE.md
template into ~/.claude/.

Shannon can be installed in two modes:

  --copy     (default) Copy Shannon's files into `~/.claude/`. Existing
             files are not overwritten (the installer skips them and
             reports which were skipped).

  --link     Symlink each `~/.claude/<file>` to the Shannon source.
             Edits to memories or scripts then flow back into the
             Shannon checkout as changes that can be committed, or vice
             versa if you update the checkout. This mode is intended for
             maintainers and contributors. Requires filesystem symlink
             support (Linux / macOS / Windows Subsystem for Linux).

In both modes, existing files or links at the destination are skipped,
not overwritten, unless --force is given. A skipped destination that is a
broken symlink is reported as a warning suggesting --force.

  --force    Replace existing destinations instead of skipping them. A
             regular file is backed up to <file>.bak.<timestamp> first; an
             existing symlink is simply replaced (this repairs broken or
             mis-pointed links on re-run). Does not affect the settings.json
             merge, which already merges and backs up.

  --dry-run  Print what would be done without making changes.

  --help     Show this message.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --copy) MODE="copy" ;;
        --link) MODE="link" ;;
        --dry-run) DRY_RUN=1 ;;
        --force) FORCE=1 ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'install.sh: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

SHANNON_DIR=$(cd "$(dirname "$0")" && pwd)

# Destination root. Defaults to ~/.claude/; override with the CLAUDE_DIR
# environment variable for testing or for non-standard installs.
CLAUDE_DIR="${CLAUDE_DIR:-$HOME/.claude}"

# Verify Shannon directory structure
for required in hooks memory-seed claude-md; do
    if [ ! -d "$SHANNON_DIR/$required" ]; then
        printf 'install.sh: %s/%s missing — is this a Shannon checkout?\n' "$SHANNON_DIR" "$required" >&2
        exit 1
    fi
done

# Ensure ~/.claude/ and ~/.claude/memory/ directories exist
if [ "$DRY_RUN" -eq 1 ]; then
    printf '[dry-run] mkdir -p %s %s\n' "$CLAUDE_DIR" "$CLAUDE_DIR/memory"
else
    mkdir -p "$CLAUDE_DIR" "$CLAUDE_DIR/memory"
fi

# Symlink-support check for --link mode
if [ "$MODE" = "link" ]; then
    test_link=$(mktemp -u "$CLAUDE_DIR/.shannon-link-test.XXXXXX")
    if ! ln -s /dev/null "$test_link" 2>/dev/null; then
        printf 'install.sh: filesystem does not support symlinks (or insufficient permissions); --link is unavailable.\n' >&2
        printf 'Try --copy instead, or use WSL on Windows.\n' >&2
        exit 1
    fi
    rm -f "$test_link"
fi

install_file() {
    local src="$1" dst="$2" bak
    # -e || -L: catch broken symlinks too, which -e alone misses.
    if [ -e "$dst" ] || [ -L "$dst" ]; then
        if [ "$FORCE" -eq 0 ]; then
            # A broken symlink (link present, target missing) is almost
            # certainly a mistake to leave in place — warn and point at
            # --force rather than silently skipping it.
            if [ -L "$dst" ] && [ ! -e "$dst" ]; then
                printf 'skip (BROKEN symlink): %s -> %s — re-run with --force to repair\n' \
                    "$dst" "$(readlink "$dst")" >&2
            else
                printf 'skip (exists): %s\n' "$dst"
            fi
            return
        fi
        # --force: replace the existing destination. A symlink carries no
        # content of its own, so just remove it (this repairs a broken or
        # mis-pointed link on re-run); a regular file may hold user edits,
        # so back it up first.
        if [ -L "$dst" ]; then
            if [ "$DRY_RUN" -eq 1 ]; then
                printf '[dry-run] rm %s (replace existing symlink)\n' "$dst"
            else
                rm -f "$dst"
            fi
        else
            bak="$dst.bak.$(date +%s)"
            if [ "$DRY_RUN" -eq 1 ]; then
                printf '[dry-run] mv %s %s (backup before replace)\n' "$dst" "$bak"
            else
                mv "$dst" "$bak"
                printf 'backed up: %s -> %s\n' "$dst" "$bak"
            fi
        fi
    fi
    case "$MODE" in
        copy)
            if [ "$DRY_RUN" -eq 1 ]; then
                printf '[dry-run] cp %s %s\n' "$src" "$dst"
            else
                cp "$src" "$dst"
                printf 'installed (copy): %s\n' "$dst"
            fi
            ;;
        link)
            if [ "$DRY_RUN" -eq 1 ]; then
                printf '[dry-run] ln -s %s %s\n' "$src" "$dst"
            else
                ln -s "$src" "$dst"
                printf 'installed (link): %s -> %s\n' "$dst" "$src"
            fi
            ;;
    esac
}

# Hook scripts: hooks/<name> → ~/.claude/<name>
for script in "$SHANNON_DIR/hooks"/*.sh "$SHANNON_DIR/hooks"/jsonl-to-md.py; do
    [ -e "$script" ] || continue
    install_file "$script" "$CLAUDE_DIR/$(basename "$script")"
done

# Utility scripts: bin/<name> → ~/.claude/<name>. ~/.claude is usually not on the PATH, so the
# seeds that use them give that path.
for script in "$SHANNON_DIR/bin"/*; do
    [ -f "$script" ] || continue
    install_file "$script" "$CLAUDE_DIR/$(basename "$script")"
done

# Seed memories: memory-seed/<name>.md → ~/.claude/memory/<name>.md
for seed in "$SHANNON_DIR/memory-seed"/*.md; do
    [ -e "$seed" ] || continue
    install_file "$seed" "$CLAUDE_DIR/memory/$(basename "$seed")"
done

# CLAUDE.md template: claude-md/CLAUDE.example.md → ~/.claude/CLAUDE.md
install_file "$SHANNON_DIR/claude-md/CLAUDE.example.md" "$CLAUDE_DIR/CLAUDE.md"

# settings.json — write the snippet directly if missing, otherwise merge.
SETTINGS="$CLAUDE_DIR/settings.json"
SNIPPET="$SHANNON_DIR/hooks/settings.json.snippet"
HISTORY="$SHANNON_DIR/hooks/settings-history.json"
if [ ! -e "$SETTINGS" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '[dry-run] cp %s %s\n' "$SNIPPET" "$SETTINGS"
    else
        cp "$SNIPPET" "$SETTINGS"
        printf 'installed (copy): %s\n' "$SETTINGS"
    fi
else
    # Merging into an existing settings.json requires jq.
    if ! command -v jq >/dev/null 2>&1; then
        cat >&2 <<'EOF'

install.sh: jq is required to merge Shannon's hooks into an existing
~/.claude/settings.json. Install jq and re-run:

  Debian / Ubuntu: sudo apt install jq
  macOS (Homebrew): brew install jq
  Other platforms: https://jqlang.github.io/jq/download/
EOF
        exit 1
    fi

    # Merge semantics. Shannon's hooks are recognized by their commands. The
    # snippet has the commands that this version registers. The file
    # hooks/settings-history.json has every command that an earlier version
    # registered and this one does not, each with the command that replaces it
    # (`by`), or null if nothing does. A command that is in neither file is the
    # user's, and is never changed or removed.
    #
    #   1. A retired command (`by` is null) is removed from every entry of its
    #      event and matcher. An entry that is left with no commands is removed.
    #   2. For each (event, matcher) in the snippet:
    #      - if the target has no entry with that matcher, append ours;
    #      - otherwise, the entries with that matcher are taken together. A
    #        superseded command is overwritten in place by its replacement,
    #        or removed if one of those entries has the replacement already.
    #        An entry that is left with no commands is removed. Then each of
    #        our commands that those entries lack is added at the end of one
    #        of them: the first that has a command of ours, or else the
    #        first.
    #
    # Nothing in the target marks an entry as Shannon's. An earlier scheme
    # tagged each entry with "_shannon": true. The tag did not last: a target
    # that the installer had written with it was found without it, with only
    # settings that the harness writes itself changed beside it. Every entry
    # then looked like the user's and was skipped, so a new hook was installed
    # and never registered. The tag is removed from the entries that step 2
    # handles.
    #
    # When a command in the snippet changes or goes, record the old one in
    # hooks/settings-history.json, and point every `by` that named it at the
    # new one. tests/install.bats checks both files against each other and
    # against the snippet's history in git.
    #
    # Top-level "env" keys from the snippet are appended when absent; a key the
    # user has set to a different value is left alone and reported.
    filter=$(cat <<'JQ_FILTER'
# The commands of a list of hooks. An entry that has no list has none.
def commands: [.[]? | select(.type == "command") | .command];
# Whether a list of commands has $c.
def has_command($c): any(.[]; . == $c);

. as $target |
$snippet[0] as $s |
$history[0].superseded as $old |

# 1. Retired commands.
reduce ($old[] | select(.by == null)) as $r (
  {result: $target, report: []};
  if (.result.hooks[$r.event] // [])
     | any(.[]; .matcher == $r.matcher and (.hooks | commands | has_command($r.command)))
  then
    .result.hooks[$r.event] |= map(
      if .matcher == $r.matcher and (.hooks | commands | has_command($r.command)) then
        .hooks |= map(select((.type == "command" and .command == $r.command) | not))
        | if (.hooks | length) == 0 then empty else . end
      else . end) |
    (if (.result.hooks[$r.event] | length) == 0 then .result.hooks |= del(.[$r.event]) else . end) |
    .report += ["remove (retired): \($r.event)/\($r.matcher): \($r.command)"]
  else . end
)

# 2. The snippet's entries.
| reduce (($s.hooks // {}) | to_entries[]) as $eventPair (.;
  $eventPair.key as $event |
  reduce $eventPair.value[] as $sEntry (.;
    $sEntry.matcher as $m |
    ($sEntry.hooks | commands) as $ours |
    (.result.hooks[$event] // []) as $entries |
    if ($entries | any(.[]; .matcher == $m) | not) then
      .result.hooks //= {} |
      .result.hooks[$event] = $entries + [$sEntry] |
      .report += ["append: \($event)/\($m)"]
    else
      [$old[] | select(.event == $event and .matcher == $m and .by != null)] as $former |
      # Overwrite or remove the commands of earlier versions. `have` is the
      # commands that the entries with this matcher have between them, as
      # they are so far.
      (reduce $entries[] as $e (
        {entries: [], notes: [],
         have: [$entries[] | select(.matcher == $m) | .hooks | commands[]]};
        if $e.matcher != $m then
          .entries += [$e]
        else
          (reduce ($e.hooks // [])[] as $h (.hooks = [];
            (if $h.type == "command"
             then ([$former[] | select(.command == $h.command)] | first)
             else null end) as $record |
            if $record == null then
              .hooks += [$h]
            elif (.have | has_command($record.by)) then
              .notes += ["remove (superseded): \($event)/\($m): \($h.command)"]
            else
              .hooks += [$h + {command: $record.by}] |
              .have += [$record.by] |
              .notes += ["update: \($event)/\($m): \($h.command)"]
            end)) |
          .hooks as $hooks |
          # An entry that is left with no commands is removed.
          (if ($hooks | length) == 0 and (($e.hooks // []) | length) > 0 then .
           else .entries += [($e + {hooks: $hooks}) | del(._shannon)] end) |
          del(.hooks)
        end)) as $rewritten |
      # The entry that takes the commands that are lacking.
      $rewritten.entries as $es |
      [range(0; $es | length) | select($es[.].matcher == $m)] as $group |
      (([$group[]
         | select($es[.].hooks | commands | any(.[]; . as $c | $ours | has_command($c)))]
        | first) // $group[0]) as $at |
      (reduce $sEntry.hooks[] as $h ($rewritten;
        if (.have | has_command($h.command)) then .
        else
          .entries[$at].hooks += [$h] |
          .have += [$h.command] |
          .notes += ["add: \($event)/\($m): \($h.command)"]
        end)) as $merged |
      .result.hooks[$event] = $merged.entries |
      .report += (if ($merged.notes | length) == 0 then ["ok: \($event)/\($m)"] else $merged.notes end)
    end
  )
)
| ($s.env // {}) as $sEnv
| reduce ($sEnv | to_entries[]) as $envPair (.;
    if (.result.env[$envPair.key] // null) == null then
      .result.env //= {} |
      .result.env[$envPair.key] = $envPair.value |
      .report += ["append: env/\($envPair.key)"]
    elif .result.env[$envPair.key] == $envPair.value then
      .report += ["ok (already set): env/\($envPair.key)"]
    else
      .report += ["skip (user-customized): env/\($envPair.key)"]
    end
  )
JQ_FILTER
)

    merged=$(jq --slurpfile snippet "$SNIPPET" --slurpfile history "$HISTORY" "$filter" "$SETTINGS")

    # Print the report
    printf '%s' "$merged" | jq -r '.report[]'

    if [ "$DRY_RUN" -eq 1 ]; then
        printf '[dry-run] would update %s\n' "$SETTINGS"
    else
        # Backup before writing, in case the merge result is unexpected.
        backup="$SETTINGS.bak.$(date +%s)"
        cp "$SETTINGS" "$backup"
        printf '%s' "$merged" | jq '.result' > "$SETTINGS"
        printf 'merged: %s (backup at %s)\n' "$SETTINGS" "$backup"
    fi
fi

cat <<'EOF'

──────────────────────────────────────────────────────────────────────
Shannon install complete.

Activation:
  - On Linux, Claude Code watches ~/.claude/settings.json and hot-reloads
    it when the file changes, so the new hook entries take effect on the
    next prompt submission in any running session — no restart needed.
  - On macOS and Windows (including WSL targeting the Windows-side
    filesystem) we have not verified that the watcher behaves the same.
    If the new hooks don't seem to fire, restart `claude`, or open the
    `/hooks` dialog and dismiss it with Esc (this forces a reload).
  - In any case, restarting `claude` is guaranteed to pick up the new
    entries.

EOF

if [ "$MODE" = "copy" ]; then
    cat <<'EOF'
Copy-mode notes:
  - Files placed in ~/.claude/ are copies of the shipped Shannon
    versions. Edits there will NOT flow back to Shannon's source;
    re-run the installer (with manual conflict handling) when Shannon
    is updated upstream.
──────────────────────────────────────────────────────────────────────
EOF
else
    cat <<'EOF'
Link-mode notes:
  - ~/.claude/<file> entries are symlinks to the Shannon source.
    Edits to either side surface as `git diff` in the Shannon repo and
    can be committed back upstream.
──────────────────────────────────────────────────────────────────────
EOF
fi
