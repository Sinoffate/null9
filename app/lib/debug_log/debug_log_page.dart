import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../files/file_saver.dart';
import '../screens/call_places.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'debug_log.dart';

/// Leads to the debug log.
class DebugLogLink extends StatelessWidget {
  const DebugLogLink({super.key, this.settings});

  /// Null before someone signs in.
  final Settings? settings;

  void _open(BuildContext context) {
    final window = _DebugLogWindow(settings: settings);
    CallPlaces.maybeOf(context) == null
        ? showDialog<void>(context: context, builder: (_) => window)
        : showCallWindow<void>(context, window);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Semantics(
        header: true,
        child: Text(
          'When something goes wrong',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      const Text(
        'Null9 keeps a log on this device that helps to find out why. You can '
        'read it, save it, or turn it off.',
      ),
      OutlinedButton(
        onPressed: () => _open(context),
        child: const Text('Open the debug log'),
      ),
    ],
  );
}

/// Fills the window with the log, above the call's buttons if someone is signed in.
class _DebugLogWindow extends StatelessWidget {
  const _DebugLogWindow({required this.settings});

  final Settings? settings;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final palette = context.palette;
    return Dialog.fullscreen(
      backgroundColor: palette.main,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              // So that messages from below show in front of it, and not over the call.
              child: ScaffoldMessenger(
                child: Scaffold(
                  backgroundColor: palette.main,
                  appBar: AppBar(
                    leading: const BackButton(),
                    title: const Text('Debug log'),
                  ),
                  body: DebugLogPage(settings: settings),
                ),
              ),
            ),
            if (CallPlaces.maybeOf(context) != null)
              CallBarBelow(isLow: size.height < 480),
          ],
        ),
      ),
    );
  }
}

/// Shows all of the debug log, and lets the person copy, save or delete it.
class DebugLogPage extends StatefulWidget {
  const DebugLogPage({
    super.key,
    this.settings,
    this.log,
    this.saver = const SystemFileSaver(),
  });

  /// Null before someone signs in. Then there is no switch.
  final Settings? settings;

  /// The one of the app if it is null.
  final DebugLog? log;
  final FileSaver saver;

  @override
  State<DebugLogPage> createState() => _DebugLogPageState();
}

class _DebugLogPageState extends State<DebugLogPage> {
  DebugLog get _log => widget.log ?? debugLog;

  /// What the person sees, copies and saves. New entries wait until they ask, so that these
  /// are always the same.
  String? _text;
  List<String> _lines = const [];
  String? _news;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load([String? news]) async {
    final text = await _log.read();
    if (!mounted) return;
    setState(() {
      _text = text;
      _lines = const LineSplitter().convert(text);
      _news = news;
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text!));
    if (mounted) setState(() => _news = 'Copied.');
  }

  Future<void> _save() async {
    final text = _text!;
    String? news;
    try {
      final isSaved = await widget.saver.save(
        'null9-debug-log.txt',
        (file) => file.writeAsString(text),
      );
      if (isSaved) news = 'Saved.';
    } on FileSystemException {
      news = 'Could not save it there.';
    }
    if (mounted) setState(() => _news = news);
  }

  Future<void> _delete() async {
    await _log.clear();
    await _load('Deleted.');
  }

  Future<void> _turn(Settings settings, bool isOn) async {
    DebugLog.setOnIn(settings, isOn);
    if (!isOn) await _delete();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final hasText = _lines.isNotEmpty;
    final top = [
      const Text(
        'Null9 writes down how it is doing, such as lost connections, calls that '
        'could not start, and errors. That helps to find out what went wrong.',
        style: TextStyle(fontSize: 16),
      ),
      const SizedBox(height: 8),
      Text(
        'It never holds messages, names, passwords, keys, addresses or sound. It does say when '
        'this device was in a call. It stays on this device for up to 7 days, and Null9 '
        'sends it nowhere. Read it before you give it to someone. Times are in UTC.',
        style: muted,
      ),
      if (widget.settings case final settings?)
        ListenableBuilder(
          listenable: settings,
          builder: (context, _) => SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Keep a debug log',
              style: TextStyle(fontSize: 16),
            ),
            subtitle: Text(
              'This is on unless you turn it off, and turning it off deletes it.',
              style: muted,
            ),
            value: DebugLog.isOnIn(settings),
            onChanged: (isOn) => _turn(settings, isOn),
          ),
        ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            onPressed: hasText ? _save : null,
            child: const Text('Save to a file'),
          ),
          OutlinedButton(
            onPressed: hasText ? _copy : null,
            child: const Text('Copy'),
          ),
          OutlinedButton(onPressed: _load, child: const Text('Refresh')),
          OutlinedButton(
            onPressed: hasText ? _delete : null,
            child: const Text('Delete'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Semantics(liveRegion: true, child: Text(_news ?? '', style: muted)),
      const SizedBox(height: 8),
      if (_text != null && !hasText) const Text('The log is empty.'),
    ];
    return Material(
      type: MaterialType.transparency,
      child: SelectionArea(
        // Only the lines on screen are drawn, because there can be thousands.
        child: ListView.builder(
          padding: palette.page(top: 12),
          itemCount: top.length + _lines.length,
          itemBuilder: (context, n) => n < top.length
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: top[n],
                )
              : Text(
                  _lines[n - top.length],
                  style: const TextStyle(
                    fontFamily: Palette.codeFont,
                    fontSize: 13,
                  ),
                ),
        ),
      ),
    );
  }
}
