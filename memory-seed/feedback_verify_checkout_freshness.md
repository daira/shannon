---
name: Check a local checkout's freshness before citing it as upstream's current text
description: A local checkout is a snapshot, whether found just now or used for months. Before saying what a specification, a standard, an API, or any other document says now on the strength of one, check how old the copy is. `git status -sb` compares with the remote-tracking ref as of the last fetch, so it can call a months-old checkout up to date. Read the date of `HEAD` and of the remote-tracking ref's tip, and the time of the last fetch (the modification time of `FETCH_HEAD`). Read the document from the remote-tracking ref where that is newer (`git show origin/main:PATH`), and give the commit and its date with the answer. If the copy may be too old for the question, say so, and ask the user to fetch or offer to. Never fetch a repository that you only consult.
core: true
type: feedback
---

A local checkout is a snapshot of its upstream. Its working tree can be weeks or months behind, and nothing in a file read says so. An answer to "what does the specification say?" that comes from a stale copy is silently wrong, or right only by luck.

**The trigger is the citation, not the discovery.** The check applies to a checkout found just now, and equally to one that has been used for months. A project note that says "read the document there before citing it" is satisfied by reading a stale copy, so such a note does not replace the check.

## The check

1. **Read how old the copy is.** The date of `HEAD` is `git log -1 --format=%cs`, and the date of the newest upstream commit that the checkout knows is `git log -1 --format=%cs origin/main`. The time of the last fetch is the modification time of the file that `git rev-parse --git-path FETCH_HEAD` names (`stat -f %Sm` on macOS, `stat -c %y` on Linux). Each linked worktree has its own such file, which a fetch run from another worktree does not touch.
2. **Do not rely on `git status -sb`.** Its "behind N" is measured against the remote-tracking ref, which is as old as the last fetch. Before a fetch, it can report a months-old checkout as up to date.
3. **Read from the remote-tracking ref where the working tree is behind it** (`git show origin/main:PATH`, `git grep <pattern> origin/main`), and look at what changed in between (`git diff HEAD origin/main -- PATH`).
4. **Give the basis with the answer:** the ref or the commit, and its date.

## When the copy may be too old

Say so. Then:

- In a repository that you are working on in this task, offer to fetch. Ask first where the user keeps fetches for themselves. Ask also for a checkout that should not move, such as a mirror for unreleased security fixes, or a forensic or archival snapshot.
- In a repository that you only consult, do not fetch ([[feedback_git_safety]]). Ask the user to fetch it, or offer to read the file from upstream, which may use the user's credentials ([[feedback_ambient_credentials]]).

If only a few files matter, a checkout may not be needed at all: the files can be read from upstream, on the same terms.

In one case, an answer quoted a standard from a long-used checkout that was well over a hundred commits behind its upstream. The quoted text had not changed, but nothing in the answer showed that, and the user had to ask.
