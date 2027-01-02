import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../call/encryption_status.dart';
import '../guests/guest_mark.dart';
import '../state/code_checks.dart';
import '../theme/palette.dart';
import 'call_code.dart';
import 'call_places.dart';
import 'encryption_sign.dart';
import 'parts.dart';
import 'trust_sign.dart';
import 'trust_words.dart';
import 'verify_person.dart';

/// Shows every device in the call, and what the app knows about it.
Future<void> showWhoIsHere(BuildContext context) =>
    showCallWindow(context, const _WhoIsHere());

/// Explains the sign of [person], or starts comparing codes when there is nothing to
/// explain.
Future<void> lookAt(BuildContext context, CallPerson person) =>
    CallPlaces.of(context).session.codeChecks.trustOf(person).isWarning
    ? showCallWindow(context, _Closer(person: person))
    : showVerify(context, person);

/// Stands beside the sign for encryption while something is wrong with anyone here.
class WhoSign extends StatelessWidget {
  const WhoSign({super.key, required this.checks, this.onTap});

  final CodeChecks checks;

  /// Where this stands outside of the pages of the app.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) {
      if (checks.code == null || !checks.hasWarning) {
        return const SizedBox.shrink();
      }
      final colour = context.palette.listDanger;
      return SignButton(
        icon: Icon(Icons.warning_amber_rounded, size: 16, color: colour),
        text: 'Check who is here',
        colour: colour,
        onTap: onTap ?? () => showWhoIsHere(context),
      );
    },
  );
}

/// Says for a moment who joined or came back.
class ArrivalNews extends StatelessWidget {
  const ArrivalNews({super.key, required this.checks});

  final CodeChecks checks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) => switch (checks.news) {
      final news? => Semantics(
        liveRegion: true,
        child: Text(
          news,
          style: TextStyle(fontSize: 14, color: context.palette.listText),
        ),
      ),
      null => const SizedBox.shrink(),
    },
  );
}

/// The most serious message about someone in the call.
class TrustNote extends StatelessWidget {
  const TrustNote({super.key, required this.checks});

  final CodeChecks checks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) {
      final all = checks.warnings;
      if (checks.code == null || all.isEmpty) return const SizedBox.shrink();
      final palette = context.palette;
      final person = all.first;
      final trust = checks.trustOf(person);
      final colour = trustColour(palette, trust, SignPlace.window);
      final more = all.length - 1;
      final buttons = Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (more > 0)
            TextButton(
              onPressed: () => showWhoIsHere(context),
              child: Text('and $more more'),
            ),
          OutlinedButton(
            onPressed: () => lookAt(context, person),
            child: const Text('Look closer'),
          ),
          CloseButtonOf(onPressed: () => checks.dismissWarning(person)),
        ],
      );
      return Padding(
        padding: context.palette.notice,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.main,
            border: Border.all(color: colour),
            borderRadius: palette.corners,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final text = Semantics(
                container: true,
                liveRegion: true,
                child: Row(
                  spacing: 12,
                  children: [
                    TrustIcon(trust, place: SignPlace.window, size: 24),
                    Expanded(
                      child: MixedText(
                        trustWarning(
                          checks,
                          person,
                          name: checks.nameOf(person),
                        ),
                        style: TextStyle(fontSize: 16, color: palette.text),
                      ),
                    ),
                  ],
                ),
              );
              return box.maxWidth < 600 || LargeForm.of(context)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      spacing: 8,
                      children: [text, buttons],
                    )
                  : Row(
                      spacing: 12,
                      children: [
                        Expanded(child: text),
                        buttons,
                      ],
                    );
            },
          ),
        ),
      );
    },
  );
}

class _WhoIsHere extends StatelessWidget {
  const _WhoIsHere();

  static String _whySoundIsMissing(CodeChecks checks, CallState state) {
    final silent = [
      for (final person in state.people)
        if (!person.isMuted && !person.isEncrypted) person,
    ];
    // Someone can be here on several devices.
    final names = {
      for (final person in silent)
        if (!person.isMe) person.userId: checks.personName(person),
    }.values;
    return [
      if (names.isNotEmpty)
        'No sound has come yet from '
            '${names.length == 1 ? names.single : '${names.length} people'}, so '
            "Null9 can't check it. It does so as soon as they talk.",
      if (silent.any((person) => person.isMe))
        'Your microphone gives no sound, so there is nothing to check yet.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final session = CallPlaces.of(context).session;
    final checks = session.codeChecks;
    return ListenableBuilder(
      listenable: Listenable.merge([checks, session.calls.state]),
      builder: (context, _) {
        final state = session.calls.state.value;
        if (state.phase == CallPhase.idle) {
          return const CallWindow(
            title: 'The call is over',
            close: 'Close',
            children: [
              MixedText(['You are not in a call.']),
            ],
          );
        }
        final palette = context.palette;
        final status = EncryptionStatus.of(state);
        final hasKeys = state.phase == CallPhase.inCall && state.isPrivate;
        final isMineClosed =
            state.people.any(
              (person) => person.isMe && !person.isMuted && !person.isEncrypted,
            ) ||
            state.shares.any((share) => share.isMine && !share.isEncrypted);
        final connecting = [
          for (final person in state.people)
            if (!person.isMe && person.deviceKey == null) person,
        ];
        return CallWindow(
          title: status.step == EncryptionStep.encrypted
              ? 'This call is encrypted'
              : status.words,
          width: 520,
          children: [
            if (status.step == EncryptionStep.waiting)
              MixedText([_whySoundIsMissing(checks, state)]),
            const MixedText([
              'Null9 checks this by itself, for as long as you are in the call:',
            ]),
            Column(
              spacing: 8,
              children: [
                _Check(
                  'Sound and screens are encrypted before they leave this '
                  'device.',
                  passes: hasKeys && !isMineClosed,
                ),
                _Check(
                  "Only this device and the ones listed here hold the call's keys.",
                  passes: hasKeys,
                ),
                _Check("The server isn't given the keys.", passes: hasKeys),
              ],
            ),
            Text(
              'This is about sound and pictures. The server can read what you '
              'write in channels, the chat of a stream and its title.',
              style: TextStyle(fontSize: 14, height: 1.5, color: palette.muted),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final person in checks.sorted) ...[
                  _Row(
                    key: ValueKey((person.id, person.deviceKey)),
                    checks: checks,
                    person: person,
                  ),
                  const Divider(height: 1),
                ],
                for (final person in connecting) ...[
                  _Person(
                    person: person,
                    name: checks.personName(person),
                    about: [
                      Text(
                        'Connecting',
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                    ],
                  ),
                  const Divider(height: 1),
                ],
                if (checks.others.isEmpty && connecting.isEmpty)
                  Text(
                    'Nobody else is here.',
                    style: TextStyle(fontSize: 14, color: palette.muted),
                  ),
              ],
            ),
            if (checks.others.isNotEmpty) ...[
              MixedText(
                const [
                  Strong('Optional:'),
                  " Null9 can't check by itself that the server shows you the "
                      'right person behind a name. Comparing a code with them '
                      'does. Once is enough for each device.',
                ],
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: palette.muted,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: checks.code == null
                      ? null
                      : () => showCallCode(context, checks),
                  child: const Text('Compare one code for the whole call'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Something that the app checks by itself.
class _Check extends StatelessWidget {
  const _Check(this.text, {required this.passes});

  final String text;
  final bool passes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(
            passes ? Icons.check : Icons.remove,
            size: 20,
            color: passes ? palette.accent : palette.muted,
            semanticLabel: passes ? 'Passes' : 'Not checked now',
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 16,
                color: passes ? palette.text : palette.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Someone in the call, with [about] below their name.
class _Person extends StatelessWidget {
  const _Person({
    required this.person,
    required this.name,
    required this.about,
    this.button,
  });

  final CallPerson person;
  final String name;
  final List<Widget> about;
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final words = Row(
      spacing: 12,
      children: [
        Avatar(id: person.userId, name: person.name),
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (CallPlaces.of(context).session.guestSignOf(person.userId)
                    case final guest?)
                  GuestMark(guest),
                ...about,
              ],
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: hasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [words, ?button],
            )
          : Row(
              spacing: 12,
              children: [
                Expanded(child: words),
                ?button,
              ],
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({super.key, required this.checks, required this.person});

  final CodeChecks checks;
  final CallPerson person;

  @override
  Widget build(BuildContext context) {
    final trust = checks.trustOf(person);
    final name = checks.nameOf(person);
    final canCompare = checks.checkOf(person) != null;
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final button = switch (trust) {
      DeviceTrust.verified => null,
      _ when trust.isWarning => OutlinedButton(
        onPressed: () => lookAt(context, person),
        child: Text('Look closer', semanticsLabel: 'Look closer at $name'),
      ),
      _ => OutlinedButton(
        onPressed: canCompare ? () => lookAt(context, person) : null,
        child: Text(
          'Compare codes',
          semanticsLabel: 'Compare codes with $name',
        ),
      ),
    };
    return _Person(
      person: person,
      name: name,
      about: [
        TrustLine(checks: checks, person: person),
        if (!person.isConnected)
          Text('Can listen, but is not connected', style: muted),
        if (!canCompare && !trust.isWarning && trust != DeviceTrust.verified)
          Text('Not possible right now', style: muted),
      ],
      button: button,
    );
  }
}

/// Explains one warning.
class _Closer extends StatelessWidget {
  const _Closer({required this.person});

  /// As they were when this opened.
  final CallPerson person;

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final checks = places.session.codeChecks;
    final watching = places.session.calls.watching.state;
    return ListenableBuilder(
      listenable: Listenable.merge([checks, watching]),
      builder: (context, _) {
        final inCall = checks.others
            .where(
              (one) => one.id == person.id && one.deviceKey == person.deviceKey,
            )
            .firstOrNull;
        // Someone who watches a share, or asks to, may not be in the call.
        final own = watching.value.own;
        final isWatching = [...?own?.viewers, ...?own?.questions].any(
          (one) =>
              one.identity == person.id && one.deviceKey == person.deviceKey,
        );
        final now = inCall ?? (isWatching ? person : null);
        if (now == null) {
          return CallWindow(
            title: 'Is this ${person.name}?',
            close: 'Close',
            children: [Text('${person.name} left the call.')],
          );
        }
        final trust = checks.trustOf(now);
        final before = checks.verifiedInstead(now);
        final name = now.name;
        final username = checks.usernameOf(now.userId);
        return CallWindow(
          title: 'Is this $name?',
          close: 'Close',
          before: trust == DeviceTrust.otherDevice
              ? OutlinedButton(
                  onPressed: places.openVerified,
                  child: const Text('Open verified people'),
                )
              : null,
          actions: [
            if (inCall != null &&
                trust != DeviceTrust.wrongPerson &&
                trust != DeviceTrust.verified)
              FilledButton(
                onPressed: checks.checkOf(now) == null
                    ? null
                    : () => showVerify(context, now, replaces: true),
                child: const Text('Compare codes'),
              ),
          ],
          children: [
            Row(
              spacing: 12,
              children: [
                Avatar(id: now.userId, name: name),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        checks.nameOf(now),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (checks.guestSignOf(now.userId) case final guest?)
                        GuestMark(guest),
                      TrustLine(checks: checks, person: now),
                    ],
                  ),
                ),
              ],
            ),
            ...switch (trust) {
              DeviceTrust.otherDevice => [
                MixedText([
                  'You verified $name on ${dayInWords(before!.day)}, on another '
                      'device. This one has a different key.',
                ]),
                MixedText([
                  const Strong('There can be a harmless reason:'),
                  ' $name signed out and in again, has a new device, or uses more '
                      'than one. Only comparing codes with $name tells you.',
                ]),
                MixedText([
                  Strong('If $name lost the old device,'),
                  ' remove it from your verified people.',
                ]),
              ],
              DeviceTrust.sameName => [
                MixedText([
                  'You verified a ${before!.name} with the username '
                      '${before.username}. This is ${username ?? name}, another '
                      'account.',
                ]),
              ],
              DeviceTrust.removed => const [
                MixedText([
                  'You removed this device from your verified people.',
                ]),
              ],
              DeviceTrust.wrongPerson => [
                MixedText([
                  'You verified this device as ${before!.name}. Only one of the '
                      'two can be right. Ask ${before.name} some other way.',
                ]),
              ],
              _ => const <Widget>[],
            },
          ],
        );
      },
    );
  }
}
