---
name: Git safety — don't lose the user's work, stage files by name, and rewrite history with the right tool
description: Before `reset --hard`, `stash -u`, `stash drop`, `rm`, or `checkout <ref> -- <file>`, check what would be lost; run `git clean -f`/`-x`/`-X` only after showing the dry run and getting the user's confirmation. Name every file in `git add`, never `.`, `-A`, a directory, or a glob, and check each file's own diff first. Issue a commit in a tool call of its own, after reading the result of the edit and the build it depends on: a commit sent in the same response as a failed edit, or chained after it with `;`, still runs. To edit past commits, make fixup commits and fold them in with `GIT_SEQUENCE_EDITOR=true GIT_EDITOR=true git rebase -i --autosquash <parent>`; never detach, amend, and `rebase --onto`. To change only a message, use `git revise <id> -m <message>`. When one patch of a `git am` series fails, `git am --abort` rewinds the whole series, so use `--skip` or `--quit` to keep the patches already applied. At a conflict stop, resolve and `--continue`, never `--amend`; regenerate a conflicted generated file rather than merging it by hand; never script a loop over stops. Check the branch and a clean tree first, and the commit count afterwards. Run background git work in a separate clone, and never delete a live lock file. In a repository that you only consult rather than work on, change nothing, not even with `git fetch`. After merging or rebasing a branch whose base predates a change that renamed or closed the block its hunks extend (an unreleased changelog section released since), read the merged file around those hunks: git places a hunk by its context lines, so it can apply cleanly into the wrong block, invisibly to review.
core: true
type: feedback
---

## Commands that lose work

- `git rm PATH` deletes the file from the working tree too. It refuses a file with uncommitted changes, so what it deletes can be restored with `git checkout HEAD -- PATH`. `git rm -f` deletes such changes beyond recovery: never use it unasked. `git rm --cached PATH` stops tracking the file and keeps it.
- `git stash -u` removes untracked files from the working tree, so warn the user before using it. They survive in the stash as `stash@{N}^3`: `git checkout 'stash@{N}^3' -- <path>` restores one.
- `git clean` with `-f`, `-x`, or `-X` deletes untracked or ignored files beyond recovery, including ignored ones such as `.env` files and local notes. Never run it without showing the user the dry run (`git clean -n …`) and getting their confirmation.
- `git reset --hard` discards uncommitted changes, and commits that become unreachable. First check `git status`, `git log <upstream>..HEAD`, and `git rev-list --left-right --count HEAD...<upstream>`. To follow a force-pushed remote, prefer `git pull --rebase` or `git merge --ff-only`, which refuse rather than discard. After a mistake, the reflog still has the old commit, but only in that clone and for about 90 days.
- `git stash drop stash@{N}` renumbers the later stashes, so dropping several by index can hit the wrong one. Check each by its ID first (`git rev-parse stash@{N}`); a dropped stash can be restored with `git stash store -m <message> <id>`.
- `git checkout <ref> -- <file>` overwrites the file's uncommitted changes, so make sure of the branch first (see below).
- `git branch -d` and `-D`, and a remote branch deletion, are never cleanup, and never a way to free a name, even for a branch that you created ([[feedback_destructive_deletions]]). Report the branch's tip, and let the user delete it.

## Stage files by name

Write `git add path/to/a path/to/b`, never `git add .`, `-A`, a directory, or a glob. Working trees hold untracked files that are not ignored, such as logs, editor backups, notes, and local experiments, and a wide add commits them. Read `git status --short` first. Many files are no reason for a wide add: list them all, or split the commit. When proposing a commit, show the exact `git add`.

Check each file's own diff (`git diff <file>`) before adding it whole: an earlier edit that was interrupted, still unstaged in the same file, would ride along into an unrelated commit. To undo a wrong add, unstage with `git reset HEAD -- <path>`; never fix it by committing.

In a jj checkout there is no staging: every file that is not ignored is snapshotted into the open change, so read `jj st` before each `jj commit`, and run `patch` with `--no-backup-if-mismatch`, since its `.orig` backups otherwise land in the commit. A stray that was committed is removed by deleting it in the working copy and `jj squash --into <change> -- <path>` ([[feedback_jj_workflow]]).

## Commit only after reading the result of what it commits

Issue a `git commit` (or an amend) in a tool call of its own, after the result of the edit and of
the build or check that it depends on has come back and been read. Two ways of skipping that
produced commits whose content did not match their message:

- **The commit sent in the same response as the edit.** Tool calls sent together all run; one that
  fails does not stop the others. A scripted edit failed an assertion, and the commit sent beside
  it went through with the old text.
- **The commit chained after the edit with `;`**, or after a pipeline whose status is a filter's.
  The edit's script raised, the build after it still passed on the unedited tree, and the commit
  ran.

A scripted edit that asserts its own match count is the right safeguard only if something waits
for it. If such a commit has happened, say so, apply the edit, and amend, before anything is
pushed.

## Rewriting history

Before a branch-sensitive operation (a rebase, an amend, a cherry-pick, `reset --hard`, `clean`, or `checkout <ref> -- <file>`), check the current branch with `git branch --show-current`, or put the `git checkout <branch>` at the head of the same command. The branch persists between commands, and `git rebase --onto A B branch` leaves you on `branch`. Check that the working tree is clean too, and stash first if it is not. Afterwards, check the commit count, and compare trees where the change should have left them alone.

Do not edit a past commit by detaching, amending, and `git rebase --onto`: if the old commit is still an ancestor, the rebase silently drops commits. Where detaching is unavoidable, as to change a commit's author, save the branch's commit ID first, so that `git reset --hard <id>` can recover it.

Instead, make a fixup commit (`git commit --fixup=<id>`), and fold it in with `GIT_SEQUENCE_EDITOR=true GIT_EDITOR=true git rebase -i --autosquash <parent>`. Set both variables: otherwise `rebase -i` opens an editor, which fails or hangs in a non-interactive shell. The base must be the parent of the earliest commit that a fixup targets; a fixup left unsquashed at the tip means that the base was too late. Avoid `--root` if the history has merges. Prefer this to `git revise --autosquash`: on a conflict, `git revise` asks questions on standard input, which the editor variables do not affect, so that in an agent's shell it fails or hangs. Also it may not be installed on some systems.

To change only a commit's message, use `git revise <id> -m <message>` where it is installed, with one `-m` per paragraph. Since no content changes, the replay cannot conflict, so `git revise` has nothing to ask. Otherwise, and to change a message along with the content, write the new message to a file, preceded by the line `amend! <subject of the target>` and a blank line. Commit it with `git commit -F <file>`, adding `--allow-empty` when only the message changes, and fold it in as above. `--fixup=amend:<id>` and `--fixup=reword:<id>` make the same commits, but they refuse `-m` and take the message from the editor, so with `GIT_EDITOR=true` they silently keep the old one.

Run the rebase bare, never piped into `tail` or `grep`, and never inside an `&&` chain that goes on to amend or commit: a pipe reports the filter's status, so a rebase that refused to start (a dirty tree) looked successful, and the chain's `git commit --amend` then folded an unrelated edit into the fixup commit at the tip. Check `git status` after the rebase, before anything else.

A rebase has two kinds of stop, which need opposite commands. At a conflict stop (`git status --porcelain` shows `UU`), the commit does not exist yet: resolve, `git add`, and `git rebase --continue`. A `git commit --amend` there would fold the changes into the previous commit. If the conflicted file is generated from other files, such as an index or a lock file, regenerate it at the stop with the project's own command, rather than merging its hunks by hand. At an edit stop, the commit exists: `git commit --amend`, then `git rebase --continue`. So handle one stop per command and check its kind; never script a loop over stops. Where a scripted edit precedes the amend, chain them with `&&`, so that a failed edit stops the sequence. Key such a script on content, such as declaration names, rather than on line numbers, which differ at an earlier commit.

`git am` applies a series as one session. When a later patch fails, `git am --abort` restores the branch to where it was before the session began, which also removes the earlier patches that applied cleanly. To keep those, use `git am --skip` to drop only the failing patch, or `git am --quit` to end the session and leave the branch and index as they are. Check `git log` after any of the three. A patch exported from a tree that holds regenerated files does not apply to a fresh checkout whose copies were never regenerated: export it from a tree built by applying the series itself.

A rewritten commit that was never built can carry a defect that git does not see. Test each rewritten commit; where building each is too expensive, at least check each one's version of the touched files cheaply, for example by parsing them.

## A merge can land a hunk in the wrong block

A three-way merge places a hunk by its context lines, not by meaning. When a branch adds an entry to a block that the base has since renamed or closed, such as a changelog's unreleased section that was released in the meantime, the hunk can apply cleanly into the wrong block: the entry lands under a released version. The diff looks right in review, and only the merged file shows the misplacement. It is rare, but after merging or rebasing a branch whose base predates such a change, read the merged file around each hunk whose context is generic (a list head, a block opener), or rebase and re-read before merging.

## Repositories you are not working on

Change a repository's state only if you are actively working on it in the current task. That covers `git fetch`, which updates the remote-tracking refs, as well as `pull`, `merge`, `checkout`, and `switch`. A repository that you only consult does not count. Examples include one whose CI configuration you read to match a tool's version, or one that the user mentions only as the user of a package you are installing. Read such a repository as it is, with `git log`, `git show`, `git grep`, and file reads, or read upstream with `gh api` without touching the checkout. If it looks stale, say so, and let the user decide whether to update it.

## Concurrency, locks, and diagnosis

Never run git operations in the background in a repository, or a worktree of it, while working in it: they contend for its locks. Use a separate clone. Never delete a lock file to get past an error, since the process holding it may still be running. Wait for that process, and remove the lock only once it is provably stale; then run `git fsck --full` before further changes. While diagnosing a failing git command, run it bare and show its exit status: piping it through `tail -1` can hide the message that explains the failure.
