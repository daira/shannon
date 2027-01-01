#!/usr/bin/env bash
# check-search-scope.sh — PreToolUse hook for Bash: denies a recursive search
# rooted at a home directory, at the file system's root, or at a shared or
# system directory.
#
# Background: a search belongs inside the project directories that the task
# names (feedback_filesystem_scope.md). A `find`, `grep -r`, or `rg` rooted at
# a home directory or at `/` is costly, and its output exposes state that has
# nothing to do with the task. A depth limit does not make it acceptable. The
# rule is a core memory, but a subagent does not have the memories, and an
# agent that has them can still forget. This hook enforces the rule for both:
# hooks in the settings file run for a subagent's tool calls as well.
#
# What it denies: a `find` whose path operand, a recursive `grep` one of whose
# arguments, or an `rg` or `fd` one of whose arguments, is
#   - `/`, `~`, `$HOME`, or `${HOME}`;
#   - a user's home directory itself, `/Users/NAME` or `/home/NAME`;
#   - `/Users`, `/home`, `/tmp`, `/etc`, `/usr`, `/var`, `/opt`, `/srv`,
#     `/root`, or the same under `/private`;
#   - or any of those followed by `/*`.
# A path below one of them, such as `~/project` or `/tmp/claude-501/x`, passes.
# So does a `grep` that is not recursive.
#
# How it reads a command: it drops the bodies of here-documents, which are
# data, and then splits the rest into simple commands and words, keeping what
# is inside quotes together. It looks at the first word of each simple command
# after any assignments and wrappers such as `sudo` or `time`. A command inside
# `$( )` or backticks is looked at too, unless it is inside double quotes.
#
# What it does not catch: a search inside double-quoted `$( )`, inside a
# string given to `bash -c` or `xargs`, or inside a script file; and other
# ways of walking a tree, such as `ls -R` or `du`. It is a guard against the
# usual slip, not a sandbox.
#
# Output: `permissionDecision: deny` with the reason. Always exits 0;
# malformed input (bad JSON on stdin) produces no output and does not block
# the tool, since a blocking failure would silently break every Bash command.
#
# Invocation (from a `PreToolUse` entry in `settings.json` with
# `matcher: "Bash"`):
#   {"type": "command", "command": "exec ~/.claude/check-search-scope.sh"}

set -uo pipefail  # NOT -e: absorb tool errors and always exit 0

cmd=$(jq -r '.tool_input.command // ""' 2>/dev/null) || cmd=""

# Most commands do not search at all.
case "$cmd" in
    *find*|*grep*|*rg*|*fd*) ;;
    *) exit 0 ;;
esac

separator=$'\x1f'
# shellcheck disable=SC1003  # a lone backslash is what is meant
backslash='\'

# strip_heredocs TEXT: TEXT without the bodies of its here-documents.
strip_heredocs() {
    local line terminator='' out='' unindented
    while IFS= read -r line || [ -n "$line" ]; do
        if [ -n "$terminator" ]; then
            unindented=${line#"${line%%[!$'\t']*}"}
            if [ "$unindented" = "$terminator" ]; then
                terminator=''
            fi
            continue
        fi
        out+=$line$'\n'
        if [[ $line =~ (^|[^\<])\<\<-?[[:space:]]*[\'\"]?([A-Za-z_][A-Za-z0-9_]*) ]]; then
            terminator=${BASH_REMATCH[2]}
        fi
    done <<< "$1"
    printf '%s' "$out"
}

# tokenize TEXT: one simple command to a line, with its words joined by the
# unit separator. Quotes are removed, and what they held stays in one word.
tokenize() {
    local text=$1 i char word='' quote='' in_word=0
    local -a words=()
    for ((i = 0; i <= ${#text}; i++)); do
        char=${text:i:1}
        if [ "$i" -eq "${#text}" ]; then
            char=$'\n'  # the end of the text ends the last command
        elif [ "$quote" = "'" ]; then
            if [ "$char" = "'" ]; then quote=''; else word+=$char; fi
            continue
        elif [ "$quote" = '"' ]; then
            if [ "$char" = '"' ]; then
                quote=''
            elif [ "$char" = "$backslash" ]; then
                i=$((i + 1))
                word+=${text:i:1}
            else
                word+=$char
            fi
            continue
        fi
        case $char in
            "'"|'"')
                quote=$char
                in_word=1
                ;;
            "$backslash")
                i=$((i + 1))
                if [ "${text:i:1}" != $'\n' ]; then  # a backslash and a newline join lines
                    word+=${text:i:1}
                    in_word=1
                fi
                ;;
            ' '|$'\t'|';'|'|'|'&'|$'\n'|'('|')'|'`')
                if [ "$in_word" -eq 1 ]; then
                    words+=("${word//$'\n'/ }")
                fi
                word=''
                in_word=0
                if [ "$char" != ' ' ] && [ "$char" != $'\t' ] && [ "${#words[@]}" -gt 0 ]; then
                    (IFS=$separator; printf '%s\n' "${words[*]}")
                    words=()
                fi
                ;;
            *)
                word+=$char
                in_word=1
                ;;
        esac
    done
}

# is_root PATH: whether PATH is one of the directories that a search must not
# start from.
is_root() {
    local path=$1
    if [ "${path%/\*}" != "$path" ]; then  # a glob over a directory is the directory
        path=${path%/\*}
        [ -n "$path" ] || path=/
    fi
    while [ "${#path}" -gt 1 ] && [ "${path%/}" != "$path" ]; do
        path=${path%/}
    done
    path=${path#/private}
    # shellcheck disable=SC2016  # the literal words are what is looked for
    case $path in
        /|'~'|'$HOME'|'${HOME}') return 0 ;;
        /Users|/home|/tmp|/etc|/usr|/var|/opt|/srv|/root) return 0 ;;
    esac
    [[ $path =~ ^/(Users|home)/[^/]+$ ]]
}

offender=''

# searches_a_root COMMAND: whether a simple command, as `tokenize` prints it,
# is a recursive search from such a directory. Sets `offender` if so.
searches_a_root() {
    local -a words=()
    local index=0 name word recursive=0
    IFS=$separator read -r -a words <<< "$1"
    while [ "$index" -lt "${#words[@]}" ]; do
        case ${words[index]} in
            *=*|sudo|command|exec|time|nice|nohup|env|builtin|if|while|until|elif|then|do|else|'!'|'{')
                index=$((index + 1))
                ;;
            *) break ;;
        esac
    done
    [ "$index" -lt "${#words[@]}" ] || return 1
    name=${words[index]##*/}
    index=$((index + 1))
    case $name in
        find|gfind)
            while [ "$index" -lt "${#words[@]}" ]; do
                word=${words[index]}
                index=$((index + 1))
                if [[ $word =~ ^-[HLPEXdsx]+$ ]]; then
                    continue  # an option that comes before the paths
                fi
                case $word in
                    -*|'('|'!') return 1 ;;  # the expression has begun
                esac
                if is_root "$word"; then
                    offender="$name $word"
                    return 0
                fi
            done
            return 1
            ;;
        rgrep|rg|fd|fdfind) recursive=1 ;;
        grep|ggrep|egrep|fgrep|zgrep) ;;
        *) return 1 ;;
    esac
    local -a operands=()
    while [ "$index" -lt "${#words[@]}" ]; do
        word=${words[index]}
        index=$((index + 1))
        case $word in
            --recursive|--dereference-recursive) recursive=1 ;;
            --*) ;;
            -*[rR]*) recursive=1 ;;
            -*) ;;
            *) operands+=("$word") ;;
        esac
    done
    [ "$recursive" -eq 1 ] || return 1
    for word in ${operands[@]+"${operands[@]}"}; do
        if is_root "$word"; then
            offender="$name $word"
            return 0
        fi
    done
    return 1
}

while IFS= read -r line; do
    if [ -n "$line" ] && searches_a_root "$line"; then
        jq -n --arg offender "$offender" '{
            hookSpecificOutput: {
                hookEventName: "PreToolUse",
                permissionDecision: "deny",
                permissionDecisionReason: ("This is a recursive search from a home, shared, or system directory (" + $offender + "). Search only inside the project directories that the task names. A depth limit does not change that. To read a known path outside them, read that exact path. If the task seems to need a wider search, say so and ask: the user can run it. See feedback_filesystem_scope.md.")
            }
        }' 2>/dev/null
        exit 0
    fi
done < <(tokenize "$(strip_heredocs "$cmd")")

exit 0
