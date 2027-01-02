import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/channel_list.dart' show SectionHeading;
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'found.dart';

/// What someone types into the search of the settings. It is forgotten when they close, and
/// nothing sends it or writes it down.
class Finding {
  final text = TextEditingController();

  /// The result that was pressed last.
  Found? chosen;

  void clear() {
    text.clear();
    chosen = null;
  }

  void dispose() => text.dispose();
}

/// A list of settings with a box to search them at the top. While something is typed, the
/// results take the place of [pages].
class FindList extends StatefulWidget {
  const FindList({
    super.key,
    this.title,
    this.hint = 'Find a setting or help',
    required this.finding,
    required this.all,
    required this.onClose,
    required this.pages,
    required this.below,
    required this.whereNothing,
    this.isOnMain = false,
  });

  /// Null where something else says it.
  final String? title;

  /// What the empty box says.
  final String hint;
  final Finding finding;

  /// Everything that can be found. Only asked for when it is needed.
  final List<Found> Function() all;
  final VoidCallback onClose;
  final List<Widget> pages;

  /// What stays in view below them.
  final Widget below;

  /// The buttons for when nothing fits.
  final List<Widget> whereNothing;

  /// Whether it has the colors of a page, in place of those of a list.
  final bool isOnMain;

  @override
  State<FindList> createState() => _FindListState();
}

class _FindListState extends State<FindList> {
  final _box = FocusNode();
  final _fieldKey = GlobalKey();
  final _first = FocusNode();
  Timer? _pause;

  TextEditingController get _text => widget.finding.text;
  String get _query => _text.text.trim();

  List<(String, List<Found>)> get _found => findUnder(_query, widget.all());

  @override
  void initState() {
    super.initState();
    _last = _query;
    _text.addListener(_onText);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void didUpdateWidget(FindList old) {
    super.didUpdateWidget(old);
    if (old.finding == widget.finding) return;
    old.finding.text.removeListener(_onText);
    _text.addListener(_onText);
  }

  @override
  void dispose() {
    _text.removeListener(_onText);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _pause?.cancel();
    _box.dispose();
    _first.dispose();
    super.dispose();
  }

  /// What the results on screen are for.
  String _last = '';

  void _onText() {
    // It also speaks when only the cursor moves.
    if (_query == _last) return;
    _last = _query;
    setState(() => widget.finding.chosen = null);
    _pause?.cancel();
    if (_query.isEmpty) return;
    _pause = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      final count = _found.fold(0, (sum, group) => sum + group.$2.length);
      unawaited(
        SemanticsService.sendAnnouncement(View.of(context), switch (count) {
          0 => 'Nothing found',
          1 => '1 result',
          _ => '$count results',
        }, Directionality.of(context)),
      );
    });
  }

  /// Ctrl+F goes to the box from anywhere in the settings.
  bool _onKey(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyF ||
        !keys.isControlPressed ||
        keys.isShiftPressed ||
        keys.isAltPressed ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    _box.requestFocus();
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
    return true;
  }

  void _escape() {
    if (_text.text.isEmpty) return widget.onClose();
    widget.finding.clear();
    _box.requestFocus();
  }

  void _open(Found one) {
    setState(() => widget.finding.chosen = one);
    one.open?.call();
  }

  void _openFirst() {
    final found = _query.isEmpty ? const [] : _found;
    if (found.isEmpty) return _box.requestFocus();
    _open(found.first.$2.first);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final top = [
      if (widget.title case final title?)
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 10),
            child: Text(
              title,
              style: palette.heading(20, colour: palette.listText),
            ),
          ),
        ),
      Padding(
        padding: widget.isOnMain
            ? EdgeInsets.fromLTRB(palette.inset, 8, palette.inset, 6)
            : const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: CallbackShortcuts(
          bindings: {
            if (_query.isNotEmpty)
              const SingleActivator(LogicalKeyboardKey.arrowDown):
                  _first.requestFocus,
          },
          child: _field(palette),
        ),
      ),
    ];
    // The results have room around their words.
    final side = !widget.isOnMain
        ? 10.0
        : palette.inset - (_query.isEmpty ? 0 : 12);
    final rows = _query.isEmpty ? widget.pages : _results(palette);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: LayoutBuilder(
        builder: (context, box) {
          // Over the buttons of a call on a small phone, all of it has to move.
          if (box.maxHeight < ReadingScope.room(context, 300)) {
            return ListView(
              children: [
                ...top,
                for (final row in rows)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    child: row,
                  ),
                widget.below,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...top,
              Expanded(
                child: ListView(
                  // The results start at their top.
                  key: ValueKey(_query),
                  padding: EdgeInsets.fromLTRB(side, 0, side, 16),
                  children: rows,
                ),
              ),
              widget.below,
            ],
          );
        },
      ),
    );
  }

  Widget _field(Palette palette) => TextField(
    // Someone goes on typing when the keyboard of a phone takes the room.
    key: _fieldKey,
    controller: _text,
    focusNode: _box,
    autocorrect: false,
    textInputAction: TextInputAction.search,
    // It stays in the box, or goes where the result leads.
    onEditingComplete: () {},
    onSubmitted: (_) => _openFirst(),
    decoration: InputDecoration(
      isDense: true,
      hintText: widget.hint,
      prefixIcon: const Icon(Icons.search, size: 20),
      suffixIcon: _text.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Show all pages',
              onPressed: _escape,
              icon: const Icon(Icons.close, size: 20),
            ),
    ),
  );

  List<Widget> _results(Palette palette) {
    final found = _found;
    if (found.isEmpty) {
      final (text, muted) = widget.isOnMain
          ? (palette.text, palette.muted)
          : (palette.listText, palette.listMuted);
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: Text(
            'Nothing found for "$_query"',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: text,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'Try another word, or look through the help.',
            style: TextStyle(fontSize: 15, color: muted),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 8, runSpacing: 8, children: widget.whereNothing),
        ),
      ];
    }
    final first = found.first.$2.first;
    final chosen = widget.finding.chosen;
    return [
      for (final (heading, some) in found) ...[
        if (widget.isOnMain)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Semantics(
              header: true,
              child: Text(
                heading,
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ),
          )
        else
          SectionHeading(heading, isClosed: false, onTap: null),
        for (final one in some)
          _Result(
            one,
            isOnMain: widget.isOnMain,
            focusNode: one == first ? _first : null,
            isSelected: chosen == null
                ? one == first
                // They are made anew each time.
                : one.name == chosen.name &&
                      one.place == chosen.place &&
                      one.isAnswer == chosen.isAnswer,
            onTap: one.open == null ? null : () => _open(one),
          ),
      ],
    ];
  }
}

class _Result extends StatefulWidget {
  const _Result(
    this.found, {
    required this.isOnMain,
    required this.isSelected,
    required this.onTap,
    this.focusNode,
  });

  final Found found;
  final bool isOnMain;
  final bool isSelected;

  /// Null for what can only be read.
  final VoidCallback? onTap;
  final FocusNode? focusNode;

  @override
  State<_Result> createState() => _ResultState();
}

class _ResultState extends State<_Result> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final found = widget.found;
    final detail = found.whyNot ?? (found.isPage ? 'Page' : found.place);
    final (text, muted, accent) = widget.isOnMain
        ? (palette.text, palette.muted, palette.onMain(palette.accent))
        : (palette.listText, palette.listMuted, palette.listAccent);
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: isTouch ? 52 : 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            if (found.isAnswer)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Icon(Icons.help_outline, size: 18, color: muted),
              ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    found.name,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: widget.isSelected ? FontWeight.bold : null,
                      color: found.open == null ? muted : text,
                    ),
                  ),
                  Text(detail, style: TextStyle(fontSize: 14, color: muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final label = [if (found.isAnswer) 'Help', found.name, detail].join(', ');
    final onTap = widget.onTap;
    final body = onTap == null
        ? Focus(
            focusNode: widget.focusNode,
            onFocusChange: (has) => setState(() => _hasFocus = has),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: palette.corners,
                border: _hasFocus ? Border.all(color: accent, width: 2) : null,
              ),
              child: row,
            ),
          )
        : InkWell(
            focusNode: widget.focusNode,
            borderRadius: palette.corners,
            onTap: onTap,
            child: row,
          );
    return Semantics(
      label: label,
      button: onTap != null,
      selected: widget.isSelected,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: !widget.isSelected
            ? Colors.transparent
            : widget.isOnMain
            ? palette.panel
            : palette.selection,
        borderRadius: palette.corners,
        child: body,
      ),
    );
  }
}
