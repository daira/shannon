---
name: Building with make — rebuild before testing, force the rebuild after git changes the sources, and leave one core free
description: "Rebuild before every test run in a compiled language, chained as `make … && ./test …`: a stale binary silently tests the old code. After any git operation that changes source files (`checkout`, `reset --hard`, `revert`, `rebase`, `cherry-pick`), `touch` the changed files or use `make -B` before `make`, every time and not by judging whether timestamps \"might be stale\": make can skip the rebuild and run a stale binary. Use one fewer job than `nproc` (`make -j$(($(nproc) - 1))`), to keep a core free for interactive use."
type: feedback
---

These three rules apply whenever a `make`-based build backs a test run. The first two guard against the same failure: a test that passes against a binary built from the old source.

## Rebuild before testing

After editing source files in a compiled language (such as C++ or Rust), rebuild before running the tests. Chain the two in one command: `make … && ./test …`. A test that passes without a rebuild says nothing about the edit.

## After git changes the sources, force the rebuild

After `git checkout`, `git reset --hard`, `git revert`, `git rebase`, or `git cherry-pick`, run `touch` on the changed source files, or use `make -B` (an unconditional rebuild), before `make`. For a targeted rebuild: `touch src/file.cpp && make -j$(($(nproc) - 1))`.

**Why:** make decides what to rebuild from modification times. Git sets a file's time to the time of the checkout, and only for the files that it writes. Checking out an older commit can therefore leave a source file older than its object file, and make skips it.

Apply this on every such git operation, without judging case by case whether the timestamps "might be stale". The touch costs almost nothing, and a skipped rebuild is expensive to debug.

## Leave one core free

Use `make -j$(($(nproc) - 1))`, not `make -j$(nproc)`: for example `-j11` when `nproc` is 12. The same holds for any parallel build command, such as a project's build wrapper script. A build on every core leaves the shell and the editor sluggish for its whole duration.
