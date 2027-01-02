import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart' show CallWindow, showCallWindow;
import '../screens/parts.dart';
import '../times/moment.dart' show monthNames;
import 'celebration.dart';
import 'own_days_book.dart';

/// Has the person add a day to [book].
Future<void> addDay(BuildContext context, OwnDaysBook book) async {
  final isAdded = await showCallWindow<bool>(
    context,
    AddDayWindow(book: book),
    // That would lose what was typed.
    closesBeside: false,
  );
  if (isAdded ?? false) await book.load();
}

/// Asks for a day and a month, never for a year, and doesn't suggest what the day could be.
class AddDayWindow extends StatefulWidget {
  const AddDayWindow({super.key, required this.book});

  final OwnDaysBook book;

  @override
  State<AddDayWindow> createState() => _AddDayWindowState();
}

class _AddDayWindowState extends State<AddDayWindow> {
  /// As on the server.
  static const _longest = 60;

  final _words = TextEditingController();
  int? _day;
  int? _month;
  late String _serverId;
  bool _isBusy = false;
  String? _problem;

  OwnDaysBook get _book => widget.book;

  @override
  void initState() {
    super.initState();
    final onScreen = _book.session.serverId;
    final servers = _book.withRoom;
    _serverId = servers
        .firstWhere((one) => one.id == onScreen, orElse: () => servers.first)
        .id;
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
  });

  void _pickMonth(int? month) => _change(() {
    _month = month;
    if (month != null && (_day ?? 0) > daysIn(month)) _day = null;
  });

  Future<void> _add() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    try {
      await _book.session.api.celebrations.addDay(
        _serverId,
        month: _month!,
        day: _day!,
        words: _words.text.trim(),
      );
    } on ApiException catch (error) {
      problem = error.problem == ApiProblem.offline
          ? 'Not saved. No connection to the server.'
          : 'Not saved. ${error.message}';
    }
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  /// Why nobody will read the words, as far as this person can know. Null if they will.
  String? _whyHidden(String server, String? channelName) {
    final own = _book.of(_serverId);
    if (!own.isOn) {
      return '$server has not picked a channel for this yet, so nothing shows '
          'until it does.';
    }
    final channel = _book.session.loadedChannel(own.channelId ?? '');
    if (channel == null) {
      return "You can't see the channel that $server picked for this, so your "
          "day won't show there.";
    }
    if (!channel.may('send_messages')) {
      return "You can't write in $channelName, so your day won't show there.";
    }
    if (channel.isFormOnly) {
      return "$channelName only takes filled in forms, so your day won't show "
          'there.';
    }
    return null;
  }

  Widget _picker<T>(
    String label,
    T? value,
    List<(T, String)> choices,
    ValueChanged<T?> onPicked,
    // Or a screen reader would find a button without a name while nothing is picked.
  ) => MergeSemantics(
    child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      isEmpty: value == null,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          isDense: true,
          items: [
            for (final (choice, text) in choices)
              DropdownMenuItem(
                value: choice,
                child: Text(text, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _isBusy ? null : onPicked,
        ),
      ),
    ),
  );

  List<Widget> _fields(BuildContext context) {
    final servers = _book.withRoom;
    final server = servers.where((one) => one.id == _serverId).firstOrNull;
    final serverName = server?.name ?? '';
    final channelName = _book.session
        .loadedChannel(_book.of(_serverId).channelId ?? '')
        ?.name;
    final day = _picker('Day', _day, [
      for (var day = 1; day <= daysIn(_month ?? 1); day++) (day, '$day'),
    ], (day) => _change(() => _day = day));
    final month = _picker('Month', _month, [
      for (final (i, name) in monthNames.indexed) (i + 1, name),
    ], _pickMonth);
    return [
      if (hasLargeText(context)) ...[
        day,
        month,
      ] else
        Row(
          spacing: 12,
          children: [
            Expanded(child: day),
            Expanded(flex: 2, child: month),
          ],
        ),
      if (_day == 29 && _month == 2)
        const Muted(
          'In years without a 29 February, it is on the 28th.',
          size: 15,
        ),
      LabelledField(
        label: 'What it is, in your words',
        controller: _words,
        isEnabled: !_isBusy,
        longest: _longest,
        onChanged: (_) => _change(() {}),
      ),
      _picker('Celebrate it in', server?.id, [
        for (final server in servers) (server.id, server.name),
      ], (id) => _change(() => _serverId = id!)),
      if (_whyHidden(serverName, channelName) case final why?)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Icon(Icons.info_outline, size: 20),
            Expanded(child: Text(why, style: const TextStyle(fontSize: 15))),
          ],
        )
      else
        Muted(
          'Everyone who can see $channelName reads your name and these words on '
          'that day, every year until you remove it. Null9 never asks for a '
          'year.',
          size: 15,
        ),
      if (_problem case final problem?) Problem(problem),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_book, _book.session]),
    builder: (context, _) {
      final mayAdd =
          !_isBusy &&
          _day != null &&
          _month != null &&
          _words.text.trim().isNotEmpty &&
          _book.withRoom.any((one) => one.id == _serverId);
      const title = 'Add a day';
      final fields = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: _fields(context),
      );
      final add = FilledButton(
        onPressed: mayAdd ? () => unawaited(_add()) : null,
        child: Text(_problem == null ? 'Add it' : 'Try again'),
      );
      if (MediaQuery.sizeOf(context).width < phoneWidth) {
        return CallWindow(title: title, actions: [add], children: [fields]);
      }
      return AlertDialog(
        title: const Text(title),
        scrollable: true,
        content: SizedBox(width: 450, child: fields),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          add,
        ],
      );
    },
  );
}
