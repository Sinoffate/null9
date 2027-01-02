import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'home_place.dart';
import 'home_setting.dart';
import 'home_words.dart';

/// Where the host says how people reach the server without internet.
class HomePart extends StatefulWidget {
  const HomePart({super.key, required this.session});

  final Session session;

  @override
  State<HomePart> createState() => _HomePartState();
}

class _HomePartState extends State<HomePart> {
  /// Null from an older server, and until it has answered.
  HomeSetting? _setting;
  String _problem = '';
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ask(widget.session.api.homeNetwork));
  }

  Future<void> _ask(Future<HomeSetting?> Function() what) async {
    setState(() => _isBusy = true);
    try {
      _setting = await what();
      _problem = '';
    } on ApiException catch (error) {
      _problem = problemText(widget.session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _turnOn() async {
    final setting = await showDialog<HomeSetting>(
      context: context,
      builder: (_) => _TurnOn(session: widget.session),
    );
    if (setting != null && mounted) setState(() => _setting = setting);
  }

  @override
  Widget build(BuildContext context) {
    final setting = _setting;
    if (setting == null && _problem.isEmpty) return const SizedBox.shrink();
    final place = setting?.place;
    final hasSpare = setting?.hasSpare ?? false;
    final ends = widget.session.atHome?.certificateEnds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const SectionTitle('How people reach it'),
        if (setting != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Works in the home network'),
            subtitle: Text(
              hasSpare
                  ? 'Not together with a spare server. Without internet, the '
                        'spare would take over for people outside while this '
                        'machine goes on at home, and messages would end up on '
                        'two machines.'
                  : 'If the internet is gone, people in the same network still '
                        'reach this server. So far this works with Null9 on '
                        'Windows and Linux.',
            ),
            value: place != null,
            onChanged: _isBusy || hasSpare && place == null
                ? null
                : (on) => on
                      ? _turnOn()
                      : _ask(() => widget.session.api.setHomeNetwork(null)),
          ),
        if (place != null)
          Muted(
            [
              '$place.',
              if (ends != null)
                'Works until ${dayText(context, ends)} without internet. To '
                    'renew its certificate, the machine needs the internet.'
              else
                'Works without internet as long as its certificate lasts.',
            ].join(' '),
          ),
        if (_problem.isNotEmpty) Problem(_problem),
      ],
    );
  }
}

class _TurnOn extends StatefulWidget {
  const _TurnOn({required this.session});

  final Session session;

  @override
  State<_TurnOn> createState() => _TurnOnState();
}

class _TurnOnState extends State<_TurnOn> {
  final _address = TextEditingController();
  final _port = TextEditingController(text: '443');
  String _problem = '';
  bool _isBusy = false;

  @override
  void dispose() {
    _address.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _act() async {
    setState(() {
      _isBusy = true;
      _problem = '';
    });
    try {
      final setting = await widget.session.api.setHomeNetwork(
        HomePlace.parse(_address.text, port: _port.text),
      );
      if (mounted) Navigator.pop(context, setting);
      return;
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      _problem = problemText(widget.session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Let it work without internet?'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          const Text(
            'The apps of all members then remember the address of this machine '
            'in your home network:',
            style: TextStyle(fontSize: 16),
          ),
          LabelledField(
            label: 'Address',
            controller: _address,
            hint: '192.168.1.20',
            autofocus: true,
          ),
          LabelledField(
            label: 'Port',
            controller: _port,
            keyboardType: TextInputType.number,
            help:
                'Where the web proxy answers in your network. Behind your own '
                'web proxy it can be another one than 443.',
          ),
          const Muted(
            'It says little, and leads nowhere from outside. They learn it, so '
            'you decide.',
          ),
          const Muted(
            'Give this machine a fixed address in your router. Otherwise it may '
            'move.',
          ),
          if (_problem.isNotEmpty) Problem(_problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _act,
        child: const Text('Turn it on'),
      ),
    ],
  );
}
