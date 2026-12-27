import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/known_devices.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_places.dart';
import 'parts.dart';

/// Everyone the person verified, and a way to take that back.
class VerifiedPage extends StatelessWidget {
  const VerifiedPage({super.key, required this.session});

  final Session session;

  KnownDevices get _known => session.knownDevices;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, _known, session.codeChecks]),
    builder: (context, _) {
      final people = <String, List<VerifiedDevice>>{};
      for (final device in _known.verified) {
        (people[device.userId] ??= []).add(device);
      }
      final sorted = people.values.toList()
        ..sort(
          (a, b) =>
              a.last.name.toLowerCase().compareTo(b.last.name.toLowerCase()),
        );
      final muted = TextStyle(
        fontSize: 16,
        height: 1.5,
        color: context.palette.muted,
      );
      final kept = _known.kept;
      final problem = _known.problem;
      return Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 916),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
            children: [
              if (problem != null) ...[
                Note(text: problem.message),
                const SizedBox(height: 16),
              ],
              Text(
                'People whose code you compared. The list stays on this device, '
                'and nobody else can see it.',
                style: muted,
              ),
              const SizedBox(height: 16),
              for (final devices in sorted) ...[
                _Person(session: session, devices: devices),
                const Divider(height: 1),
              ],
              if (sorted.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Someone with two entries was verified on two devices. Signing '
                  'out deletes this list.',
                  style: muted,
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: () => _removeEveryone(context),
                    child: const Text('Remove everyone'),
                  ),
                ),
              ] else if (!_known.isOpen)
                Text('Loading…', style: muted)
              else if (_known.isReadable)
                Text(
                  'Nobody yet. In a call, open the sign beside Encrypted and '
                  'press Verify.',
                  style: muted,
                ),
              if (kept.isNotEmpty) ...[
                const SizedBox(height: 32),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      kept.length == 1
                          ? '1 list from another account is kept on this device.'
                          : '${kept.length} lists from other accounts are kept on '
                                'this device.',
                      style: muted,
                    ),
                    OutlinedButton(
                      onPressed: () => _deleteKept(context, kept),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Future<void> _removeEveryone(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final isYes = await _confirm(
      context,
      title: 'Remove everyone?',
      action: 'Remove everyone',
      text: const [
        MixedText([
          'Nobody shows as verified any more, until you compare codes with them '
              'again.',
        ]),
        MixedText([
          'This also forgets which devices Null9 has seen and which ones you '
              'removed, so no warning comes for them.',
        ]),
      ],
    );
    if (!isYes || await _known.delete()) return;
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          "The list could not be erased from the system's key store.",
        ),
      ),
    );
  }

  Future<void> _deleteKept(BuildContext context, List<LeftBehind> kept) async {
    for (final list in kept) {
      if (!context.mounted) return;
      final isYes = await _confirm(
        context,
        title: 'Delete the list?',
        action: 'Delete the list',
        text: [
          MixedText([
            'The account ',
            Strong(list.username),
            ' on ',
            Strong(list.server),
            " left it here. This can't be undone, and people would have to be "
                'verified again.',
          ]),
        ],
      );
      if (isYes) await _known.deleteLeftBehind(list);
    }
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String action,
  required List<Widget> text,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title, style: windowTitle),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: text,
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// One person, with a line for each of their devices.
class _Person extends StatelessWidget {
  const _Person({required this.session, required this.devices});

  final Session session;
  final List<VerifiedDevice> devices;

  @override
  Widget build(BuildContext context) {
    final VerifiedDevice(:userId, :name, :username) = devices.last;
    final now = session.currentNameOf(userId);
    final keys = {for (final device in devices) device.deviceKey};
    final isHere = session.codeChecks.others.any(
      (CallPerson person) =>
          person.userId == userId && keys.contains(person.deviceKey),
    );
    final who = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Avatar(id: userId, name: name),
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  [
                    'Username $username',
                    if (isHere) 'In this call',
                    if (now != null && now != name) 'Now called $now',
                  ].join('. '),
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    final lines = Column(
      spacing: 8,
      children: [
        for (final device in devices)
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Text(
                  'Verified on ${dayInWords(device.day, withYear: true)}',
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              OutlinedButton(
                onPressed: () => _remove(context, device),
                child: Text(
                  'Remove',
                  semanticsLabel:
                      "Remove $name's device, verified on "
                      '${dayInWords(device.day, withYear: true)}',
                ),
              ),
            ],
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 640
            ? Column(spacing: 8, children: [who, lines])
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Expanded(child: who),
                  Expanded(child: lines),
                ],
              ),
      ),
    );
  }

  Future<void> _remove(BuildContext context, VerifiedDevice device) async {
    final name = device.name;
    final others = devices.length - 1;
    final isYes = await _confirm(
      context,
      title: "Remove $name's device?",
      action: 'Remove',
      text: [
        MixedText([
          'The one you verified on ${dayInWords(device.day, withYear: true)}. In '
              'later calls it no longer shows as verified, and Null9 warns you if '
              'it comes back.',
        ]),
        MixedText([
          "Do this if $name lost the device or doesn't use it any more.",
          if (others == 1) " $name's other device stays verified.",
          if (others > 1) " $name's other devices stay verified.",
        ]),
      ],
    );
    if (isYes) await session.knownDevices.remove(device);
  }
}

/// Asks after signing in what to do with the lists that other accounts left on this device,
/// once nothing else is open.
class LeftBehindQuestion extends StatefulWidget {
  const LeftBehindQuestion({
    super.key,
    required this.session,
    required this.child,
  });

  final Session session;
  final Widget child;

  @override
  State<LeftBehindQuestion> createState() => _LeftBehindQuestionState();
}

class _LeftBehindQuestionState extends State<LeftBehindQuestion> {
  late final _changes = Listenable.merge([
    widget.session,
    widget.session.knownDevices,
    widget.session.calls.state,
  ]);
  bool _isAsking = false;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again once whatever was open is closed.
    if (ModalRoute.isCurrentOf(context) ?? true) _look();
  }

  @override
  void dispose() {
    _changes.removeListener(_look);
    super.dispose();
  }

  /// This can run while widgets are built, so it only asks afterwards.
  void _look() {
    if (_isAsking || !widget.session.asksAboutLists) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask()));
  }

  Future<void> _ask() async {
    final session = widget.session;
    final known = session.knownDevices;
    if (!mounted ||
        _isAsking ||
        !session.asksAboutLists ||
        !known.isOpen ||
        session.calls.state.value.phase == CallPhase.joining ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return;
    }
    _isAsking = true;
    // Closing the question means later, at the next sign-in.
    session.asksAboutLists = false;
    for (final list in known.leftBehind) {
      if (!mounted) return;
      final isKept = await showDialog<bool>(
        context: context,
        builder: (_) => _LeftBehindDialog(list),
      );
      if (isKept == null) continue;
      isKept
          ? await known.keepLeftBehind(list)
          : await known.deleteLeftBehind(list);
    }
    _isAsking = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _LeftBehindDialog extends StatelessWidget {
  const _LeftBehindDialog(this.list);

  final LeftBehind list;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final buttons = [
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.danger,
          side: BorderSide(color: palette.danger),
        ),
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Delete the list'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Ask me later'),
      ),
      FilledButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Keep the list'),
      ),
    ];
    return AlertDialog(
      scrollable: true,
      title: const Text(
        'Keep a list from another account?',
        style: windowTitle,
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            MixedText([
              'The account ',
              Strong(list.username),
              ' on ',
              Strong(list.server),
              ' was used on this device before. It left ',
              ...switch (list.verifiedCount) {
                0 => const ['a list of devices it met in calls.'],
                1 => const ['a list of ', Strong('1 device it had verified.')],
                final count => [
                  'a list of ',
                  Strong('$count devices it had verified.'),
                ],
              },
            ]),
            const MixedText([
              Strong('Keep it'),
              ' if someone may use that account here again. Their calls then know '
                  'these people at once.',
            ]),
            const MixedText([
              Strong('Delete it'),
              " if nobody will. This can't be undone, and people would have to be "
                  'verified again.',
            ]),
            Text(
              "You can't see who is on the list, and it is not used for your "
              'account. If someone else uses this device, ask them first.',
              style: TextStyle(fontSize: 14, height: 1.5, color: palette.muted),
            ),
          ],
        ),
      ),
      actions: isNarrow
          ? [
              SizedBox(
                width: double.maxFinite,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [...buttons.reversed],
                ),
              ),
            ]
          : buttons,
    );
  }
}
