# 0032: Take compiled Rust from a cache only in pull requests

**Status:** Proposed, 2027-01-02.

## Context

On GitHub, checking the app on Windows takes about 45 minutes, and about 30 of them go into compiling Rust that few pull requests change. GitHub can keep compiled files between runs. But whoever changes a file in such a cache changes what is built from it, and nobody would see that in the source.

## Decision

- **What people install is always compiled from its source.** Test versions and releases start from a push or a tag, and take nothing compiled from a cache.
- **Only pull requests take compiled Rust from the cache.** What they build is for their own checks. Nothing signs or publishes it, and it is gone after a day.
- **Only a push to main puts it there,** from the run that makes the test version.
- **It has to be made of the very same files.** The name of an entry covers the system, every source with its `Cargo.toml` and `Cargo.lock`, the files that name the Rust version and the flags, and the build hooks. There is no second choice: if anything differs, the pull request compiles all of it.
- **There are two entries,** one for the share part with the C++ that it builds in, and one for the rest. So a change of one leaves the other in use.
- **The workflow isn't part of the name.** It changes often, and nearly always for other reasons. Cargo compares the flags, the features, the Rust version and the C++ compiler with those of its last build, and compiles again if one differs. For what it can't see, such as a library of the system, the names have a number to raise.
- **Android has an entry of its own** and no share part. The name also has Flutter's version, because that chooses the Android compiler, which Cargo doesn't compare.
- **`scripts/check_caches.py` holds every workflow to this,** in the check that is called "docs".

## Other ways we looked at

- **Only jobs that test may read it, also on main.** The Windows build of a pull request would still compile everything, so the wait would hardly get shorter.
- **Compiling the parts side by side.** We tried it: 2 minutes less, because they all need the processor.
- **A cache for each single source file, in a store of our own.** One pull request could then leave something there for another. GitHub keeps what each pull request stores apart.

## What follows

- A pull request that changes Rust takes as long as before, and so do others until main has made the next test version.
- A pull request could pass with a library that differs from a fresh one. The test version would show it before it is published, because it runs the same tests.
- Anything new that decides how the Rust is compiled has to go into the name of the entry.
