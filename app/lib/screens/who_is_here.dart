import 'package:material_ui/material_ui.dart';

import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../state/code_checks.dart';
import '../theme/palette.dart';
import 'call_code.dart';
import 'call_places.dart';
import 'parts.dart';
import 'trust_sign.dart';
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

/// One sign for everyone in the call. This says nothing about encryption, which has a
/// sign of its own.
class WhoSign extends StatelessWidget {
  const WhoSign({super.key, required this.checks});

  final CodeChecks checks;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) {
      final others = checks.others;
      if (checks.code == null || others.isEmpty) return const SizedBox.shrink();
      final verified = checks.verifiedCount;
      final (trust, icon, text) = switch (null) {
        _ when others.any((person) => checks.trustOf(person).isWarning) => (
          DeviceTrust.wrongPerson,
          null,
          'Check who is here',
        ),
        _ when checks.isAllVerified => (
          DeviceTrust.verified,
          null,
          'Everyone verified',
        ),
        _
            when others.every(
              (person) =>
                  checks.trustOf(person) == DeviceTrust.verified ||
                  checks.isCompared(person),
            ) =>
          (DeviceTrust.verified, Icons.check, 'Code compared'),
        _ => (
          DeviceTrust.notVerified,
          null,
          '${verified == 0 ? 'None' : verified} of ${others.length} verified',
        ),
      };
      final palette = context.palette;
      final colour = trust == DeviceTrust.notVerified
          ? palette.listText
          : trustColour(palette, trust, SignPlace.list);
      final isTouch = Theme.of(context).platform == TargetPlatform.android;
      return Semantics(
        button: true,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: () => showWhoIsHere(context),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: isTouch ? 48 : 28),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (icon != null)
                  Icon(icon, size: 16, color: colour)
                else
                  TrustIcon(trust, place: SignPlace.list, size: 16),
                Flexible(
                  child: Text(
                    text,
                    style: TextStyle(fontSize: 14, color: colour),
                  ),
                ),
              ],
            ),
          ),
        ),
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

  List<Object> _words(CallPerson person) {
    final name = checks.nameOf(person);
    final before = checks.verifiedInstead(person)?.name ?? 'someone else';
    return switch (checks.trustOf(person)) {
      DeviceTrust.wrongPerson => [
        Strong('$name is using a device that you verified as $before.'),
        " Don't trust either name until you have asked $before. $name can't be "
            'verified on it.',
      ],
      DeviceTrust.removed => [
        Strong('$name is using a device that you removed.'),
        ' You took it off your verified people. Verify it again only if you are '
            'sure who has it now.',
      ],
      DeviceTrust.otherDevice => [
        Strong("This is not the device of $name's that you verified."),
        ' $name may have signed in again, or someone else may be using the name.',
      ],
      DeviceTrust.sameName => [
        Strong('This may not be $before.'),
        ' The name $name looks like $before, whom you verified, but it is a '
            'different account.',
      ],
      _ => [
        Strong('$name is on a new device.'),
        ' Verify it to be sure that it is $name.',
      ],
    };
  }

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
            onPressed: trust.isWarning || checks.checkOf(person) != null
                ? () => lookAt(context, person)
                : null,
            child: Text(trust.isWarning ? 'Look closer' : 'Verify'),
          ),
          IconButton(
            tooltip: 'Close this message',
            onPressed: () => checks.dismissWarning(person),
            icon: const Icon(Icons.close),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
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
                        _words(person),
                        style: TextStyle(fontSize: 16, color: palette.text),
                      ),
                    ),
                  ],
                ),
              );
              return box.maxWidth < 600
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

  @override
  Widget build(BuildContext context) {
    final checks = CallPlaces.of(context).session.codeChecks;
    return ListenableBuilder(
      listenable: checks,
      builder: (context, _) {
        final palette = context.palette;
        final muted = TextStyle(fontSize: 14, color: palette.muted);
        final isNarrow =
            MediaQuery.sizeOf(context).width < phoneWidth ||
            hasLargeText(context);
        final hint = Text(
          'In a hurry? One code shows that you are all in the same call. It '
          'counts for this call only.',
          style: muted,
        );
        final code = OutlinedButton(
          onPressed: checks.code == null
              ? null
              : () => showCallCode(context, checks),
          child: const Text('Compare the call code'),
        );
        return CallWindow(
          title: 'Who is in this call',
          width: 520,
          children: [
            Text(
              checks.others.isEmpty
                  ? 'Nobody else is here.'
                  : 'Verify someone once, and Null9 knows this device of theirs '
                        'in every later call.',
              style: muted,
            ),
            Column(
              children: [
                for (final person in checks.sorted) ...[
                  _Row(
                    key: ValueKey((person.id, person.deviceKey)),
                    checks: checks,
                    person: person,
                  ),
                  const Divider(height: 1),
                ],
              ],
            ),
            if (checks.others.isNotEmpty)
              if (isNarrow) ...[
                hint,
                code,
              ] else
                Row(
                  spacing: 16,
                  children: [
                    Expanded(child: hint),
                    code,
                  ],
                ),
          ],
        );
      },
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
    final about = Row(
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
                TrustLine(checks: checks, person: person),
                if (!person.isConnected)
                  Text('Can listen, but is not connected', style: muted),
                if (!canCompare &&
                    !trust.isWarning &&
                    trust != DeviceTrust.verified)
                  Text('Not possible right now', style: muted),
              ],
            ),
          ),
        ),
      ],
    );
    final button = switch (trust) {
      DeviceTrust.verified => null,
      _ when trust.isWarning => OutlinedButton(
        onPressed: () => lookAt(context, person),
        child: Text('Look closer', semanticsLabel: 'Look closer at $name'),
      ),
      _ => OutlinedButton(
        onPressed: canCompare ? () => lookAt(context, person) : null,
        child: Text('Verify', semanticsLabel: 'Verify $name'),
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: hasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [about, ?button],
            )
          : Row(
              spacing: 12,
              children: [
                Expanded(child: about),
                ?button,
              ],
            ),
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
    return ListenableBuilder(
      listenable: checks,
      builder: (context, _) {
        final now = checks.others
            .where(
              (one) => one.id == person.id && one.deviceKey == person.deviceKey,
            )
            .firstOrNull;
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
            if (trust != DeviceTrust.wrongPerson &&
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
