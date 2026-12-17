# A reminder to review shell scripts for quoting at commit time: design notes

Status: not built. Two designs were considered, and neither trade-off was acceptable as it stands. This note records them so that the question does not have to be worked out again.

## The problem

The seed `feedback_shell_quoting_review.md` asks for a quoting review before a shell script is committed: each expansion read, and each nested or parsed language's quoting forms listed. The seed is core, so it is in context from the start of every session. It still did not fire for a new hook script that passed `shellcheck` and its tests, because a clean `shellcheck` reads as the review being done. The review, done only when the user asked for it, found three defects.

The seed's trigger has since been tied to that moment. A mechanism that does not depend on recall would be better.

## What is settled

- The reminder fires on every commit that includes a change to a shell script, however small, since a one-line edit can introduce a quoting bug.
- It asks for effort in proportion to the change: the changed lines for a small edit, the whole script for a new one.

## Design A: a Claude Code `PreToolUse` hook on Bash

The hook recognizes a commit in the command's text, finds the repository, asks git which staged files are shell scripts, and emits `additionalContext`.

For it:

- The reminder arrives before the commit, and the command still runs. That is what a reminder should do.
- It reaches only the agent, never the user's own commits.
- It installs under `~/.claude` like every other Shannon hook, and touches no git configuration.
- It can match `jj commit` and `jj describe` as well as `git commit`. Jujutsu runs no git hooks.

Against it:

- It has to parse shell command text, which is where this kind of hook goes wrong. It must recognize `git` in command position followed by global options and `commit`, and it must work out the repository from `git -C <dir>`, an earlier `cd <dir>`, or the payload's working directory.
- A directory written with a variable or a substitution cannot be resolved from the text. The hook then has to stay silent, since naming another repository's files would be worse, so some commits are missed without any sign.
- A file that the same command adds (`git add x.sh && git commit`) is not staged yet when the hook runs. Guessing it from the command's words is one more piece of parsing.
- A `git commit` inside a quoted string or a here-document body draws the reminder too.

## Design B: a git `pre-commit` hook

Git runs the hook in the right repository with the real staged files, and the hook checks them.

For it:

- Detection is exact. There is no command text to parse, no directory to resolve, and no false positive from a quoted string.
- It can tell the agent from the user: the agent's shell sets `CLAUDECODE=1`.

Against it:

- It cannot speak before the commit without blocking it. It can print a note that is seen once the commit exists, or exit non-zero and refuse. A refusal needs a way to say that the review was done, such as an environment variable on the retry, and that turns a reminder into a ritual.
- Installation reaches into git: per repository, or for every repository through `core.hooksPath`. A global hooks path makes git ignore each repository's own hooks unless the global one chains to them. Shannon otherwise writes only under `~/.claude`.
- It does not run under Jujutsu.

## How they compare

Detection is git's to do, and delivery is the harness's. Design A delivers well and detects by fragile parsing. Design B detects exactly and can only deliver late or by refusing.

Design B is the stronger mechanism if a gate is wanted and not a reminder: the agent could not commit a shell script without stating that it had reviewed it.

A reduced Design A is also possible. It would recognize only that the command is a commit, use only the payload's working directory, and stay silent when that is not enough. The reminder would then say to check which scripts are in the commit. It has less to get wrong, and it misses more.
