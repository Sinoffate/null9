# 0032: Take compiled Rust from a cache only in pull requests

**Status:** Proposed, 2027-01-02.

## Context

On GitHub, checking the app on Windows takes about 45 minutes, and about 30 of them go into compiling Rust that few pull requests change. GitHub can keep compiled files between runs. But whoever changes a file in such a cache changes what is built from it, and nobody would see that in the source.

## Decision

- **What people install is always compiled from its source.** Test versions and releases start from a push or a tag, and take nothing compiled from a cache.
- **Only pull requests take compiled Rust from the cache.** What they build is for their own checks. Nothing signs or publishes it, and it is gone after a day.
- **Only a push to main puts it there,** from the run that makes the test version.
- **It has to be made of the very same files.** The name of an entry covers the system, the Rust version, every source, `Cargo.toml` and `Cargo.lock`, the flags, the build hooks and the workflow. There is no second choice: if anything differs, the pull request compiles all of it.
- **`scripts/check_caches.py` holds every workflow to this,** in the check that is called "docs".

## Other ways we looked at

- **Only jobs that test may read it, also on main.** The Windows build of a pull request would still compile everything, so the wait would hardly get shorter.
- **Compiling the parts side by side.** We tried it: 2 minutes less, because they all need the processor.
- **A cache for each single source file, in a store of our own.** One pull request could then leave something there for another. GitHub keeps what each pull request stores apart.

## What follows

- A pull request that changes Rust takes as long as before, and so do others until main has made the next test version.
- A pull request could pass with a library that differs from a fresh one. The test version would show it before it is published, because it runs the same tests.
- Anything new that decides how the Rust is compiled has to go into the name of the entry.
