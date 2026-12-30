import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart' show openInBrowser;
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import 'steam.dart';
import 'steam_link.dart';

/// Connects Steam, and says what it gave.
class SteamSection extends StatefulWidget {
  const SteamSection({super.key, required this.steam, required this.onChanged});

  final SteamLink steam;

  /// The games may be others now.
  final VoidCallback onChanged;

  @override
  State<SteamSection> createState() => _SteamSectionState();
}

class _SteamSectionState extends State<SteamSection> {
  bool _isBusy = false;
  String? _problem;

  /// Whether the key store forgot the key, after the person disconnected.
  bool? _isKeyGone;

  SteamLink get _steam => widget.steam;

  @override
  void initState() {
    super.initState();
    if (_steam.isDue) unawaited(_sync(asksForKey: false));
  }

  Future<void> _sync({bool asksForKey = true}) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    var needsKey = false;
    try {
      await _steam.sync();
    } on SteamCancelled {
      // Nobody waits for it any more.
    } on SteamKeyNeeded {
      needsKey = true;
    } on SteamException catch (error) {
      needsKey = error == SteamException.wrongKey;
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    if (needsKey && asksForKey) {
      await _open(isConnected: true);
    } else {
      widget.onChanged();
    }
  }

  Future<void> _open({required bool isConnected}) async {
    final isKept = await showDialog<bool>(
      context: context,
      builder: (_) => _SteamDialog(steam: _steam, isConnected: isConnected),
    );
    if (!mounted || isKept == null) return;
    setState(() {
      _isKeyGone = null;
      _problem = isKept
          ? null
          : 'This system has no working key store, so Null9 did not keep the '
                'key and asks for it each time.';
    });
    widget.onChanged();
  }

  Future<void> _disconnect() async {
    final isGone = await _steam.disconnect();
    if (!mounted) return;
    setState(() {
      _isKeyGone = isGone;
      _problem = null;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final last = _steam.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (last != null) ...[
          Muted(
            '${last.games.length} games on your Steam account, read on '
            '${dayInWords(last.at)}. What you share stays shared if you '
            'disconnect.',
          ),
          const SizedBox(height: 12),
        ],
        if (_isKeyGone case final isGone?) ...[
          Note(
            text: isGone
                ? 'Null9 forgot the key. Steam accepts it until you cancel it '
                      'there.'
                : "The key could not be erased from the system's key store. "
                      'Cancel it on Steam, so that it no longer works.',
            isBelow: true,
            action: OutlinedButton(
              onPressed: () => unawaited(openInBrowser(steamKeyPage)),
              child: const Text('Cancel it on Steam'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_problem case final problem?) ...[
          Note(text: problem),
          const SizedBox(height: 12),
        ],
        if (last == null)
          OutlinedButton(
            onPressed: () => unawaited(_open(isConnected: false)),
            child: const Text('Connect Steam'),
          )
        else ...[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton(
                onPressed: _isBusy ? null : () => unawaited(_sync()),
                child: Text(_isBusy ? 'Asking Steam…' : 'Sync now'),
              ),
              OutlinedButton(
                onPressed: _isBusy ? null : () => unawaited(_disconnect()),
                child: const Text('Disconnect'),
              ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sync by itself'),
            subtitle: const Text(
              'At most once a day, when you open this window.',
            ),
            value: _steam.isDaily,
            onChanged: (isOn) => setState(() => _steam.isDaily = isOn),
          ),
        ],
      ],
    );
  }
}

/// Asks for the key, and for the profile unless Steam is connected already. Closes with
/// whether this device kept the key.
class _SteamDialog extends StatefulWidget {
  const _SteamDialog({required this.steam, required this.isConnected});

  final SteamLink steam;
  final bool isConnected;

  @override
  State<_SteamDialog> createState() => _SteamDialogState();
}

class _SteamDialogState extends State<_SteamDialog> {
  final _key = TextEditingController();
  final _profile = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _key.dispose();
    _profile.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    bool? isKept;
    try {
      if (widget.isConnected) {
        await widget.steam.sync(key: _key.text);
        isKept = true;
      } else {
        isKept = await widget.steam.connect(
          key: _key.text,
          profile: _profile.text,
        );
      }
    } on SteamCancelled {
      return;
    } on SteamException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    if (isKept != null) {
      _isBusy = false;
      return Navigator.pop(context, isKept);
    }
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // However it closes, and before it has faded away.
    onPopInvokedWithResult: (didPop, _) {
      if (didPop && _isBusy) widget.steam.cancel();
    },
    child: _window(),
  );

  Widget _window() => AlertDialog(
    title: Text(widget.isConnected ? 'Your Steam key' : 'Connect Steam'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          if (widget.isConnected)
            const Text(
              'Null9 needs your key again. Either this device could not keep it, '
              'or Steam does not accept it any more.',
              style: TextStyle(fontSize: 16),
            )
          else
            const Text(
              'This finds every game on your account, installed or not. Steam '
              'lets you read that list with a key of your own. Make one on '
              "Steam's page, which asks for a domain name and to agree to its "
              'terms, and paste it here.',
              style: TextStyle(fontSize: 16),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () => unawaited(openInBrowser(steamKeyPage)),
              child: const Text("Open Steam's page for keys"),
            ),
          ),
          LabelledField(
            label: 'Key',
            controller: _key,
            isSecret: true,
            help:
                "Guard it like a password. Null9 keeps it in this device's key "
                'store, sends it only to Steam, and never asks for it anywhere '
                'else.',
          ),
          if (!widget.isConnected)
            LabelledField(
              label: 'Address of your Steam profile',
              controller: _profile,
              hint: 'steamcommunity.com/id/…',
              onSubmitted: () => unawaited(_connect()),
            ),
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : () => unawaited(_connect()),
        child: Text(
          _isBusy
              ? 'Asking Steam…'
              : widget.isConnected
              ? 'Sync'
              : 'Connect',
        ),
      ),
    ],
  );
}
