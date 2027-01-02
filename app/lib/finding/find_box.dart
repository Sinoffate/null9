import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/channel_list.dart' show SectionHeading;
import '../theme/palette.dart';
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
    required this.title,
    required this.finding,
    required this.all,
    required this.onClose,
    required this.pages,
  });

  final String title;
  final Finding finding;

  /// Everything that can be found. Only asked for when it is needed.
  final List<Found> Function() all;
  final VoidCallback onClose;
  final List<Widget> pages;

  @override
  State<FindList> createState() => _FindListState();
}

class _FindListState extends State<FindList> {
  final _box = FocusNode();
  final _first = FocusNode();
  Timer? _pause;

  TextEditingController get _text => widget.finding.text;
  String get _query => _text.text.trim();

  List<(String, List<Found>)> get _found => findUnder(_query, widget.all());

  @override
  void initState() {
    super.initState();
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
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 10),
              child: Text(
                widget.title,
                style: palette.heading(20, colour: palette.listText),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: CallbackShortcuts(
              bindings: {
                if (_query.isNotEmpty)
                  const SingleActivator(LogicalKeyboardKey.arrowDown):
                      _first.requestFocus,
              },
              child: _field(palette),
            ),
          ),
          Expanded(
            child: ListView(
              // The results start at their top.
              key: ValueKey(_query),
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
              children: _query.isEmpty ? widget.pages : _results(palette),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(Palette palette) => TextField(
    controller: _text,
    focusNode: _box,
    autocorrect: false,
    textInputAction: TextInputAction.search,
    // It stays in the box, or goes where the result leads.
    onEditingComplete: () {},
    onSubmitted: (_) => _openFirst(),
    decoration: InputDecoration(
      isDense: true,
      hintText: 'Find a setting',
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
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: Text(
            'Nothing found for "$_query"',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: palette.listText,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'Try another word.',
            style: TextStyle(fontSize: 15, color: palette.listMuted),
          ),
        ),
      ];
    }
    final first = found.first.$2.first;
    final chosen = widget.finding.chosen;
    return [
      for (final (heading, some) in found) ...[
        SectionHeading(heading, isClosed: false, onTap: null),
        for (final one in some)
          _Result(
            one,
            focusNode: one == first ? _first : null,
            isSelected: chosen == null
                ? one == first
                // They are made anew each time.
                : one.name == chosen.name && one.place == chosen.place,
            onTap: one.open == null ? null : () => _open(one),
          ),
      ],
    ];
  }
}

class _Result extends StatefulWidget {
  const _Result(
    this.found, {
    required this.isSelected,
    required this.onTap,
    this.focusNode,
  });

  final Found found;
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
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: isTouch ? 52 : 0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              found.name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: widget.isSelected ? FontWeight.bold : null,
                color: found.open == null
                    ? palette.listMuted
                    : palette.listText,
              ),
            ),
            Text(
              detail,
              style: TextStyle(fontSize: 14, color: palette.listMuted),
            ),
          ],
        ),
      ),
    );
    final label = '${found.name}, $detail';
    final onTap = widget.onTap;
    final body = onTap == null
        ? Focus(
            focusNode: widget.focusNode,
            onFocusChange: (has) => setState(() => _hasFocus = has),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: palette.corners,
                border: _hasFocus
                    ? Border.all(color: palette.listAccent, width: 2)
                    : null,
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
        color: widget.isSelected ? palette.selection : Colors.transparent,
        borderRadius: palette.corners,
        child: body,
      ),
    );
  }
}
