# 0005: Notify Android phones over the app's own connection

**Status:** Proposed, 2026-12-26. The battery and delivery tests in
[issue 77](https://github.com/Sinoffate/null9/issues/77) confirm or replace it.

## Context

People must get mentions on a locked phone within a minute, with the app closed. Null9
can't require a cloud provider, so Google's push service can't be the only way.
Whatever we choose must not hand message text, names or server addresses to anyone
else.

## Options

| | The app keeps its own connection | UnifiedPush |
| --- | --- | --- |
| How it works | A small background service stays connected to the Null9 server | A second app, the distributor, holds one connection for every app. The Null9 server sends to that app's push server |
| What people must do | Allow it to run in the background | The same for the distributor, plus install and choose it |
| Who else is involved | Nobody | The push server's operator, unless the group hosts its own |
| What outsiders learn | No outside service takes part. A network the phone uses can already see which server the app connects to, and now also when notifications arrive. The server's owner sees when the phone is online and its IP address | The push server sees the Null9 server's and the phone's IP addresses, and when and how often each phone is notified. The content is encrypted |
| Work for the server | Sends down a connection that it already has | Encrypts each notification, and sends web requests to addresses that phones supply. Those must never reach the owner's private network |
| Battery | One connection for each server. Not measured yet | One connection shared by all apps. Little extra if the person already uses it |
| Without internet access | Works on a private network or a VPN | Needs a push server that both sides can reach |

A third option, checking for messages every so often, is ruled out. Android runs
repeating background work at most every 15 minutes, and a sleeping phone delays it more.

### What is known about battery use

We found no measurement good enough to choose by:

- ntfy, a UnifiedPush distributor that works in the same way, says its connection used
  0 to 1% of the battery in 17 hours on its author's phone.
- Some people report far more on mobile data: one saw under 1% on Wi-Fi and about 50% on
  mobile data with the same app. Nobody in that discussion confirmed the cause.

So the cost depends on the network, and on how often the connection is used. We measure
it ourselves on both Wi-Fi and mobile data.

## Decision

The app keeps its own connection to the Null9 server. It is the only option that
involves nobody else and needs no second app.

- **Only when wanted.** The connection runs in the background only after the person
  turns on phone notifications. The app says why Android then shows a lasting
  notification, and opens the system's battery settings to allow it.
- **A quiet connection.** In the background, the server sends only what should notify
  this person, and which notifications to clear. It does not send every message, since
  each one would wake the phone.
- **Android's rules.** The service uses the `specialUse` type. `dataSync` can't start
  when the phone starts and is limited to 6 hours a day. `remoteMessaging` is meant for moving
  messages between one person's devices.
- **Lost connections.** The app connects again when the network changes, and asks for
  what it missed.
- **Battery goal.** At most 3% of a full battery in 24 hours on Wi-Fi, and 5% on mobile
  data, on a phone left idle. These are our proposal, not a standard.

UnifiedPush is not built now. If the goal is missed, or people ask for it, it can be
added as a choice without changing how the server decides whom to notify. Then every
notification must be encrypted for the phone (RFC 8291), the server must refuse private
addresses, and this record must be replaced.

## What follows

- The live connection needs a background mode with its own, slower check that both sides
  are still there. Today the server checks every 30 seconds, which may keep a phone
  awake. The battery test sets the pace.
- That pace has a ceiling. nginx closes a connection that is quiet for 60 seconds unless
  told otherwise, so the self-hosting guide gives the setting to change.
- A person can still stop the service from Android's list of running apps, and some
  phone makers stop background apps by themselves. The app shows when notifications are
  not working, instead of failing silently.
- Google's guidelines limit which apps in its store may ask to skip battery saving, and
  exclude messaging apps that could use Google's service. We open the settings page
  instead of asking directly. Check this again before publishing there.
- The phone holds one connection for each Null9 server the person uses.

## Not checked yet

- Google's documentation does not promise that such a service keeps its network
  connection while the phone sleeps deeply. The exemption from battery saving does allow
  network use. The test must include a phone left still and unplugged for hours.
- Nothing has run on a real phone yet. On an emulator with Android 15 and no Google
  services, mentions arrived within 4 seconds, also in deep sleep and without the exemption
  from battery saving. An emulator says nothing about battery use, or about what phone
  makers change.

## Sources

- Android: [service types](https://developer.android.com/develop/background-work/services/fgs/service-types),
  [limits when the phone starts](https://developer.android.com/about/versions/15/changes/foreground-service-types),
  [time limits](https://developer.android.com/develop/background-work/services/fgs/timeout),
  [shortest repeat of background work](https://developer.android.com/develop/background-work/background-tasks/persistent/getting-started/define-work),
  [sleep and battery saving](https://developer.android.com/training/monitoring-device-state/doze-standby),
  [stopping an app](https://developer.android.com/about/versions/13/changes/fgs-manager)
- UnifiedPush: [Android specification](https://unifiedpush.org/developers/spec/android/),
  [distributors](https://unifiedpush.org/users/distributors/)
- Battery: [ntfy's own figure](https://docs.ntfy.sh/faq/),
  [reports of high use](https://discuss.grapheneos.org/d/16042-ntfy-high-battery-usage-on-cellular-but-not-wifi-pixel-8)
- [nginx and WebSockets](https://nginx.org/en/docs/http/websocket.html)
