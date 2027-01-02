import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'at_home.dart';
import 'home_place.dart';
import 'home_words.dart';

/// Says that the app reaches the server at home only, and once that this is over.
class AtHomeNote extends StatelessWidget {
  const AtHomeNote({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final atHome = session.atHome;
    if (atHome == null || !session.triesLater) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: atHome,
      builder: (context, _) {
        final note = switch (atHome.step) {
          HomeStep.home when !atHome.isSeen => Note(
            icon: Icons.home_outlined,
            title: 'Without internet, within your network.',
            text: [
              "Calls and messages work. People outside can't reach this "
                  'server now.',
              if (atHome.certificateEnds case final ends?
                  when session.account.isAdmin)
                'It works until ${dayText(context, ends)}. To renew its '
                    'certificate, the machine needs the internet.',
            ].join(' '),
            isBelow: true,
            action: _Buttons([
              TextButton(
                onPressed: () => showWhatNeedsInternet(context),
                child: const Text("What doesn't work"),
              ),
              OutlinedButton(
                onPressed: atHome.dismiss,
                child: const Text('Got it'),
              ),
            ]),
          ),
          HomeStep.back => Note(
            icon: Icons.public,
            title: 'The internet is back.',
            text: 'Everyone can reach ${serverNameOf(session)} again.',
            action: OutlinedButton(
              onPressed: atHome.dismiss,
              child: const Text('Got it'),
            ),
          ),
          _ => null,
        };
        return note == null
            ? const SizedBox.shrink()
            : Padding(padding: context.palette.notice, child: note);
      },
    );
  }
}

/// Without an address, because others may see the screen.
String serverNameOf(Session session) => session.server?.name ?? 'the server';

/// Stands where the app says that the server doesn't answer, and lets the person look for it in
/// this network. Shows only [otherwise] where that can't be.
class LookAtHome extends StatelessWidget {
  const LookAtHome({
    super.key,
    required this.session,
    required this.otherwise,
    this.isAway = true,
  });

  final Session session;

  /// Whether the server gave no answer at all.
  final bool isAway;
  final Widget otherwise;

  @override
  Widget build(BuildContext context) {
    final atHome = session.atHome;
    if (atHome == null || !isAway || !session.triesLater) return otherwise;
    return ListenableBuilder(
      listenable: atHome,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [otherwise, ?_note(context, atHome)],
      ),
    );
  }

  Widget? _note(BuildContext context, AtHome atHome) {
    final name = serverNameOf(session);
    final title = '${name[0].toUpperCase()}${name.substring(1)}';
    final type = TextButton(
      onPressed: () => showDialog<bool>(
        context: context,
        builder: (_) => _TypeAddress(session: session, atHome: atHome),
      ),
      child: const Text('Type its address'),
    );
    final again = OutlinedButton(
      onPressed: atHome.look,
      child: const Text('Look again'),
    );
    return switch (atHome.step) {
      HomeStep.none || HomeStep.back => Note(
        icon: Icons.home_outlined,
        title: "$title doesn't answer.",
        text: 'Is its machine in this network?',
        isBelow: true,
        action: _Buttons([
          if (atHome.known != null)
            OutlinedButton(
              onPressed: atHome.look,
              child: const Text("I'm at home"),
            ),
          type,
        ]),
      ),
      HomeStep.looking => Note(
        icon: Icons.home_outlined,
        text: 'Looking for $name in this network.',
      ),
      // The connection takes a moment more.
      HomeStep.home => null,
      HomeStep.nobody => Note(
        title: '$title is not in this network.',
        text: defaultTargetPlatform == TargetPlatform.android
            ? 'Check that its machine is on, and that this device is connected '
                  'to the same Wi-Fi.'
            : 'Check that its machine is on and in the same network.',
        isBelow: true,
        action: _Buttons([again, type]),
      ),
      HomeStep.other => Note(
        isError: true,
        title: 'That was not $name.',
        text:
            "Something in this network answers in its place, and can't prove "
            'that it is the server. Nothing was sent to it.',
        isBelow: true,
        action: _Buttons([again, type]),
      ),
      HomeStep.ended => Note(
        title: '$title needs the internet once.',
        text: [
          if (atHome.certificateEnds case final ends?)
            'Its certificate ended on ${dayText(context, ends)}.',
          "Without a valid one, Null9 doesn't connect.",
        ].join(' '),
        isBelow: true,
        action: _Buttons([again]),
      ),
    };
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons(this.buttons);

  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.end,
    spacing: 8,
    runSpacing: 8,
    children: buttons,
  );
}

class _TypeAddress extends StatefulWidget {
  const _TypeAddress({required this.session, required this.atHome});

  final Session session;
  final AtHome atHome;

  @override
  State<_TypeAddress> createState() => _TypeAddressState();
}

class _TypeAddressState extends State<_TypeAddress> {
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'Where is it in this network?',
    action: 'Look there',
    onAction: () async {
      final place = HomePlace.parse(_address.text);
      // The note says what comes of it.
      widget.atHome.look(place).ignore();
    },
    children: [
      const Text(
        'Whoever runs the server can tell you its address here. Null9 only '
        'connects if the machine there proves that it is the server.',
        style: TextStyle(fontSize: 16),
      ),
      LabelledField(
        label: 'Address, and port if it has another one than 443',
        controller: _address,
        hint: '192.168.1.20 or 192.168.1.20:8443',
        autofocus: true,
      ),
    ],
  );
}
