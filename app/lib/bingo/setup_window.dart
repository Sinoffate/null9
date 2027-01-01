import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../saved_lists/saved_lists.dart';
import '../saved_lists/saved_lists_menu.dart';
import '../screens/parts.dart';
import '../state/settings.dart';
import '../tournaments/tournament_parts.dart' show Choices;
import 'things.dart';

/// Who bingo can be for, where it starts.
enum BingoFor {
  call,

  /// This person is in a call and streams, and chooses whether the viewers play too.
  callOrStream,

  /// This person streams without a call.
  stream,
}

/// What the server needs to deal the cards.
class NewBingo {
  const NewBingo({
    required this.title,
    required this.size,
    required this.things,
    required this.isForStream,
  });

  /// Empty for a list without one.
  final String title;
  final CardSize size;
  final List<String> things;

  /// Whether the viewers of this person's stream can play. Whoever sends it knows the stream.
  final bool isForStream;

  Map<String, Object?> toJson() => {
    'title': title,
    'size': size.fields,
    'things': things,
  };
}

/// Asks for the list and the size of the cards, and has [start] deal them. That answers with
/// what went wrong, if anything did. True once the cards are dealt.
Future<bool> setUpBingo(
  BuildContext context, {
  required Settings settings,
  required Future<String?> Function(NewBingo plan) start,
  BingoFor place = BingoFor.call,
}) async =>
    await showDialog<bool>(
      context: context,
      // A click beside it must not throw the list away.
      barrierDismissible: false,
      builder: (_) =>
          _SetupWindow(settings: settings, start: start, place: place),
    ) ??
    false;

/// As on the server.
const _longestTitle = 40;
const _titleHint = 'Bad horror films';

class _SetupWindow extends StatefulWidget {
  const _SetupWindow({
    required this.settings,
    required this.start,
    required this.place,
  });

  final Settings settings;
  final Future<String?> Function(NewBingo plan) start;
  final BingoFor place;

  @override
  State<_SetupWindow> createState() => _SetupWindowState();
}

class _SetupWindowState extends State<_SetupWindow> {
  final _text = TextEditingController();
  late final _lists = SavedLists(widget.settings, 'bingo');
  List<String> _things = const [];

  /// The id of the saved list that is open.
  String? _listId;
  CardSize _size = CardSize.four;
  late bool _isForStream = widget.place == BingoFor.stream;
  bool _isSaved = false;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    if (_lists.last case final list?) _open(list);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _isSaved = false;
    _problem = null;
  });

  void _open(SavedList? list) {
    _listId = list?.id;
    _things = list?.lines ?? const [];
    _text.text = _things.join('\n');
  }

  SavedList? get _titled => switch (_lists.withId(_listId)) {
    final list? when list.hasTitle => list,
    _ => null,
  };

  Future<void> _save() async {
    final title =
        _titled?.title ??
        await askListTitle(context, longest: _longestTitle, hint: _titleHint);
    if (title == null || !mounted) return;
    setState(() {
      _listId = _lists.saveAs(title, _things);
      _isSaved = true;
    });
  }

  Future<void> _deal() async {
    _change(() => _isBusy = true);
    _lists.use(_listId, _things);
    final problem = await widget.start(
      NewBingo(
        title: _titled?.title ?? '',
        size: _size,
        things: _things,
        isForStream: _isForStream,
      ),
    );
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context, true);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow =
        MediaQuery.sizeOf(context).width < 860 || hasLargeText(context);
    final canDeal =
        !_isBusy &&
        problemWithThings(_things) == null &&
        _size.missing(_things.length) == null;
    final parts = [_listField(), _choices()];
    final window = AlertDialog(
      title: const Text('Bingo'),
      content: SizedBox(
        width: isNarrow ? 460 : 750,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (isNarrow)
                ...parts.reversed
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 26,
                  children: [
                    Expanded(flex: 6, child: parts[0]),
                    Expanded(flex: 5, child: parts[1]),
                  ],
                ),
              const Muted(
                'Each person gets their own shuffled card. Everyone who plays, '
                'and whoever runs this server, can read the list. It is saved '
                'on this device only.',
              ),
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actionsOverflowButtonSpacing: 8,
      actions: [
        OutlinedButton.icon(
          onPressed: _things.isEmpty || _isSaved
              ? null
              : () => unawaited(_save()),
          icon: Icon(_isSaved ? Icons.check : Icons.save_outlined, size: 18),
          label: Text(_isSaved ? 'Saved' : 'Save the list'),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: _isBusy ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: canDeal ? () => unawaited(_deal()) : null,
              child: const Text('Deal the cards'),
            ),
          ],
        ),
      ],
    );
    // What is on its way to the server can't change any more.
    return PopScope(
      canPop: !_isBusy,
      child: IgnorePointer(
        ignoring: _isBusy,
        child: ExcludeFocus(excluding: _isBusy, child: window),
      ),
    );
  }

  Widget _listField() {
    const label = 'What is bound to happen, one on each line';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          spacing: 8,
          children: [
            const Expanded(child: ExcludeSemantics(child: Text(label))),
            Muted('${_things.length} of $mostThings'),
          ],
        ),
        Semantics(
          label: label,
          child: TextField(
            controller: _text,
            minLines: 9,
            maxLines: 11,
            onChanged: (text) => _change(() => _things = linesIn(text)),
          ),
        ),
        if (problemWithThings(_things) case final problem?) Problem(problem),
      ],
    );
  }

  Widget _choices() {
    final missing = _size.missing(_things.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SavedListsMenu(
          lists: _lists,
          openId: _listId,
          lines: _things,
          longestTitle: _longestTitle,
          titleHint: _titleHint,
          onOpen: (list) => _change(() => _open(list)),
          // What is in the field stays, so this alone loses nothing.
          onChanged: (id) {
            if (mounted) _change(() => _listId = id);
          },
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Choices<CardSize>(
              label: 'Size of the cards',
              all: {for (final size in CardSize.values) size: size.title},
              chosen: _size,
              onChosen: (size) => _change(() => _size = size),
            ),
            // Nobody did anything wrong before the first line.
            if (missing != null && _things.isNotEmpty)
              Problem(missing)
            else
              Muted(
                '${_size.title} needs ${_size.needs} lines. With more, the '
                'cards differ more.',
              ),
          ],
        ),
        if (widget.place == BingoFor.callOrStream)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Also for my stream'),
            subtitle: const Text('Everyone who watches can get a card'),
            value: _isForStream,
            onChanged: (isFor) => _change(() => _isForStream = isFor),
          ),
      ],
    );
  }
}
