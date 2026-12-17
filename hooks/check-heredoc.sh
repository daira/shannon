#!/usr/bin/env bash
# check-heredoc.sh — PreToolUse hook for Bash: three checks on here-documents.
#
# 1. More than one here-document in a command is denied. With several, it is
#    easy to misread which body feeds which command, and the second one usually
#    sits where check 2 applies. The fix is one here-document per command: write
#    the other bodies to files first, or issue separate commands.
#
# 2. A command on a line after a here-document's terminator draws a reminder.
#    That line runs unconditionally, outside the `&&` chain of the command that
#    the here-document feeds:
#
#        python3 - <<'EOF' && echo ok
#        raise SystemExit(1)
#        EOF
#        rm -f input.txt          # runs although the script failed
#
#    The fix is to put the continuation on the here-document's own line, or to
#    issue it as a separate command. This is a reminder and not a denial,
#    because a trailing read-only command is common and harmless.
#
# 3. An unquoted here-document (`<<EOF`, not `<<'EOF'`) whose body contains a
#    backtick or `$(` is denied. The shell runs each backtick span and `$(…)`
#    in such a body as a command, so prose with code spans in it executes them.
#    The fix is to quote the terminator, and to put a value that must be
#    computed in a variable that is printed outside the body.
#
# What counts as a here-document: `<<` or `<<-` followed by a delimiter word,
# outside single quotes, comments, and arithmetic (`$(( ))`, `(( ))`), and not
# part of a here-string (`<<<`). Inside double quotes it counts only within a
# command substitution, as in `git commit -m "$(cat <<'EOF'`. Body lines are
# skipped up to the terminator, so `<<` inside a body is not counted, and a
# line that looks like a terminator inside a quoted string is not one.
#
# What does not draw the reminder after a terminator: a blank line, a comment,
# and a line that only closes what the here-document's line opened (`)`, `}`,
# `)"`, `fi`, `done`, `esac`). A line that starts with such a closer and then
# continues, as in `) && next`, is a continuation of that group and passes.
#
# Output: for checks 1 and 3, `permissionDecision: deny`. For check 2,
# `hookSpecificOutput.additionalContext`. Check 1 is reported before check 3,
# and a denial replaces the reminder. Always exits 0; malformed input (bad
# JSON on stdin) produces no output and does not block the tool, since a
# blocking failure would silently break every Bash command.
#
# Invocation (from a `PreToolUse` entry in `settings.json` with
# `matcher: "Bash"`):
#   {"type": "command", "command": "exec ~/.claude/check-heredoc.sh"}

set -uo pipefail  # NOT -e: absorb tool errors and always exit 0

cmd=$(jq -r '.tool_input.command // ""' 2>/dev/null) || cmd=""
[ -n "$cmd" ] || exit 0
case $cmd in
    *'<<'*) ;;
    *) exit 0 ;;
esac

# Lexer state, kept across lines of the command. `stack` holds one character
# for each open construct, innermost last:
#   s  single quotes        d  double quotes
#   c  $'...', in which a backslash escapes the next character
#   p  $( ... ) or ( ... )  a  $(( ... )) or (( ... ))
stack=""
continued=0         # 1 if the line just scanned ends with a line continuation
pending_delims=()   # terminators of here-documents whose bodies are still to come
pending_dashes=()   # for each, 1 if it was `<<-` (leading tabs are stripped)
pending_quoted=()   # for each, 1 if any part of the delimiter was quoted
expands=""          # the delimiter of the first unquoted here-document whose
                    # body holds a backtick or `$(`
count=0             # here-documents seen
after_term=0        # 1 from a terminator line until a command line follows it
offender=""         # the first line that follows a terminator

# The innermost open construct is `${stack: -1}`, read inline: a function that
# printed it would cost a subshell for every character scanned.
push() { stack+=$1; }
pop() { stack=${stack%?}; }

# Scan one command line: update the quote stack, and queue the here-documents
# that it opens.
scan_line() {
    local line=$1 i=0 n=${#1} c next state delim dash q quoted word_start=1
    continued=0
    while [ "$i" -lt "$n" ]; do
        c=${line:i:1}
        next=${line:i+1:1}
        state=${stack: -1}
        if [ "$state" = s ]; then
            [ "$c" = "'" ] && pop
            i=$((i + 1))
            continue
        fi
        if [ "$c" = "\\" ]; then
            # A backslash that ends the line joins the next line to this one.
            [ "$((i + 1))" -eq "$n" ] && continued=1
            i=$((i + 2))
            word_start=0
            continue
        fi
        if [ "$state" = c ]; then
            [ "$c" = "'" ] && pop
            i=$((i + 1))
            continue
        fi
        if [ "$state" = d ]; then
            if [ "$c" = '"' ]; then
                pop
            elif [ "$c" = '$' ] && [ "$next" = '(' ]; then
                if [ "${line:i+2:1}" = '(' ]; then
                    push a
                    i=$((i + 2))
                else
                    push p
                    i=$((i + 1))
                fi
            fi
            i=$((i + 1))
            continue
        fi
        if [ "$state" = a ]; then
            if [ "$c" = ')' ] && [ "$next" = ')' ]; then pop; i=$((i + 1)); fi
            i=$((i + 1))
            continue
        fi
        # Unquoted, or directly inside a command substitution or subshell.
        case $c in
            "'") push s ;;
            '"') push d ;;
            '#')
                # A comment runs to the end of the line.
                [ "$word_start" -eq 1 ] && return 0
                ;;
            '$')
                if [ "$next" = '(' ]; then
                    if [ "${line:i+2:1}" = '(' ]; then
                        push a
                        i=$((i + 2))
                    else
                        push p
                        i=$((i + 1))
                    fi
                elif [ "$next" = "'" ]; then
                    push c
                    i=$((i + 1))
                fi
                ;;
            '(')
                if [ "$next" = '(' ]; then push a; i=$((i + 1)); else push p; fi
                ;;
            ')') [ "$state" = p ] && pop ;;
            '<')
                if [ "$next" = '<' ]; then
                    if [ "${line:i+2:1}" = '<' ]; then
                        i=$((i + 3))    # a here-string
                        word_start=0
                        continue
                    fi
                    i=$((i + 2))
                    dash=0
                    if [ "${line:i:1}" = '-' ]; then dash=1; i=$((i + 1)); fi
                    while [ "${line:i:1}" = ' ' ] || [ "${line:i:1}" = $'\t' ]; do
                        i=$((i + 1))
                    done
                    # The delimiter word: quoted and unquoted pieces, joined.
                    delim=""
                    quoted=0
                    while [ "$i" -lt "$n" ]; do
                        q=${line:i:1}
                        case $q in
                            "'" | '"')
                                quoted=1
                                i=$((i + 1))
                                while [ "$i" -lt "$n" ] && [ "${line:i:1}" != "$q" ]; do
                                    delim+=${line:i:1}
                                    i=$((i + 1))
                                done
                                i=$((i + 1))
                                ;;
                            "\\")
                                quoted=1
                                delim+=${line:i+1:1}
                                i=$((i + 2))
                                ;;
                            [[:space:]] | ';' | '&' | '|' | '<' | '>' | '(' | ')') break ;;
                            *)
                                delim+=$q
                                i=$((i + 1))
                                ;;
                        esac
                    done
                    if [ -n "$delim" ]; then
                        count=$((count + 1))
                        pending_delims+=("$delim")
                        pending_dashes+=("$dash")
                        pending_quoted+=("$quoted")
                    fi
                    word_start=0
                    continue
                fi
                ;;
        esac
        case $c in
            ' ' | $'\t' | ';' | '&' | '|' | '(') word_start=1 ;;
            *) word_start=0 ;;
        esac
        i=$((i + 1))
    done
}

# Whether a line after a terminator is harmless: blank, a comment, or closers.
# Prints `closers` for a line of closers only, `continues` for a line that
# starts with a closer and goes on, and nothing for a line that is a command.
classify() {
    local line=$1 closer sep blank only_closers starts_with_closer
    # The regular expressions are held in variables, so that the shell does not
    # parse their `#`, quotes, and parentheses as its own syntax.
    closer='[])}"'"'"';]|fi|done|esac'
    sep='[[:space:];&|]'
    blank='^[[:space:]]*(#.*)?$'
    only_closers="^[[:space:]]*(${closer})([[:space:]]|${closer})*\$"
    starts_with_closer="^[[:space:]]*([)}]|fi${sep}|done${sep}|esac${sep})"
    if [[ $line =~ $blank ]]; then
        printf 'blank'
    elif [[ $line =~ $only_closers ]]; then
        printf 'closers'
    elif [[ $line =~ $starts_with_closer ]]; then
        printf 'continues'
    fi
}

while IFS= read -r line || [ -n "$line" ]; do
    if [ "${#pending_delims[@]}" -gt 0 ] && [ "$continued" -eq 0 ]; then
        # A body line: is it the terminator of the first pending here-document?
        candidate=$line
        if [ "${pending_dashes[0]}" -eq 1 ]; then
            while [ "${candidate:0:1}" = $'\t' ]; do candidate=${candidate:1}; done
        fi
        if [ "$candidate" = "${pending_delims[0]}" ]; then
            pending_delims=("${pending_delims[@]:1}")
            pending_dashes=("${pending_dashes[@]:1}")
            pending_quoted=("${pending_quoted[@]:1}")
            [ "${#pending_delims[@]}" -eq 0 ] && after_term=1
        elif [ "${pending_quoted[0]}" -eq 0 ] && [ -z "$expands" ]; then
            # shellcheck disable=SC2016  # a literal `$(` is what is looked for
            case $line in
                *'`'* | *'$('*) expands=${pending_delims[0]} ;;
            esac
        fi
        continue
    fi
    inner=${stack: -1}
    if [ "$after_term" -eq 1 ] && [ "$inner" != s ] && [ "$inner" != c ] && [ "$inner" != a ]; then
        case $(classify "$line") in
            blank | closers) ;;
            continues) after_term=0 ;;
            *)
                [ -z "$offender" ] && offender=$line
                after_term=0
                ;;
        esac
    fi
    scan_line "$line"
done <<<"$cmd"

# Emit a denial with the given reason.
deny() {
    jq -n --arg reason "$1" '{
        hookSpecificOutput: {
            hookEventName: "PreToolUse",
            permissionDecision: "deny",
            permissionDecisionReason: $reason
        }
    }' 2>/dev/null
}

# Each message is built from short pieces. The pieces are single-quoted where
# they hold a backtick or `$(`, so that the shell does not interpret them.
# shellcheck disable=SC2016
if [ "$count" -gt 1 ]; then
    msg="This Bash command contains ${count} here-documents."
    msg+=' Use one here-document per command: with several, it is easy to'
    msg+=' misread which body feeds which command, and a command that starts'
    msg+=' after a terminator runs outside the && chain of the one before it.'
    msg+=' Write the other bodies to files first (for example with the Write'
    msg+=' tool, which no shell interprets), or issue separate commands.'
    deny "$msg"
elif [ -n "$expands" ]; then
    msg='The here-document ending at `'"$expands"'` is unquoted, and its body'
    msg+=' contains a backtick or `$(`. The shell runs each of those as a'
    msg+=' command and substitutes its output, so prose with code spans in it'
    msg+=' executes them. Quote the terminator (`<<'"'$expands'"'`), in which'
    msg+=' backticks and `$` are written bare. A value that must be computed'
    msg+=' goes in a variable before the here-document and is printed outside'
    msg+=' the body.'
    deny "$msg"
elif [ -n "$offender" ]; then
    msg="Reminder: a line of this Bash command follows a here-document's"
    msg+=' terminator: `'"$offender"'`. That line runs unconditionally, outside'
    msg+=' the && chain of the command that the here-document feeds, so it runs'
    msg+=' even if that command failed. Put the continuation on the'
    msg+=" here-document's own line (\`cmd <<'EOF' && next\`, with the body"
    msg+=' below), or issue it as a separate command. This reminder is'
    msg+=' informational; the command will run regardless.'
    jq -n --arg context "$msg" '{
        hookSpecificOutput: {
            hookEventName: "PreToolUse",
            additionalContext: $context
        }
    }' 2>/dev/null
fi

exit 0
