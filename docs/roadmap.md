# Roadmap

Voice comes before features because it is the riskiest part and everything else
depends on it. Work from a later step may start early when it does not depend on
the voice results. A step is finished only when its "done when" line is met.

## 1. Set up the project (done)

Repo, automated checks, documentation and agent roles.

**Done when:** a small test change goes from planner to engineer to reviewer to
merge.

## 2. Prove the voice and screen sharing (current)

A bare client and one server that hold an encrypted call between Windows, Linux
and Android, with screen sharing from desktop.

- Test Linux screen sharing first, because it could change the app framework.
- Agree on targets for delay, audio quality and server load before building.
- Test Opus 1.6 features only after plain Opus works.
- Follow the [step 2 plan](plans/step-2-voice-proof.md) for targets and tasks.

**Done when:** the group holds a one-hour call and the measurements meet the
agreed targets.

## 3. Build the version nullHybrid uses daily

Accounts, servers, channels, roles, text chat with threads and search, file
sharing, and the real interface. The service behind accounts, channels and chat
starts alongside step 2.

- **Permissions:** settings for channel groups and single people, timeouts, voice
  moderation and a log ([#44](https://github.com/Sinoffate/null9/issues/44)).
- **Screen sharing:** recommended settings when someone starts a share
  ([#29](https://github.com/Sinoffate/null9/issues/29)).
- **Voice:** shorter gaps when a network loses packets in bursts
  ([#72](https://github.com/Sinoffate/null9/issues/72)).
- **Hosting:** an optional way to reach the server over Tailscale, with no router ports
  open ([#69](https://github.com/Sinoffate/null9/issues/69)).

**Done when:** the group uses it as its main voice app for two weeks.

## 4. Prepare for the public

Simple server installer, updates, backups, any moderation tools still
missing, developer integrations, load tests and an outside security review. Check the Null9 name
for trademarks, domains and app stores.

**Done when:** someone outside the group sets up a server using only the
documentation.
