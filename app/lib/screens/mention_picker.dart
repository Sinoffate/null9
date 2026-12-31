import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../profiles/person_picture.dart';
import '../reactions/emoji.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'mentions.dart';

/// Something that can take the place of what someone is writing.
@immutable
class _Choice {
  const _Choice({
    required this.id,
    required this.text,
    required this.isComplete,
    required this.row,
  });

  _Choice.person(Member person, String typed)
    : this(
        id: person.id,
        text: '@${person.username}',
        isComplete: person.username == typed.toLowerCase(),
        row: _PersonRow(person),
      );

  _Choice.ownEmoji(ServerEmoji emoji, String serverName)
    : this(
        id: emoji.id,
        text: ':${emoji.name}:',
        isComplete: false,
        row: _EmojiRow(
          picture: EmojiPicture(emoji, size: 24),
          name: emoji.name,
          from: serverName,
        ),
      );

  _Choice.emoji(String emoji)
    : this(
        id: emoji,
        text: emoji,
        isComplete: false,
        row: _EmojiRow(
          picture: Text(emoji, style: const TextStyle(fontSize: 20)),
          name: emojiName(emoji)!,
        ),
      );

  final String id;

  /// What it writes.
  final String text;

  /// Whether it is written in full already, and needs no other Enter to be sent.
  final bool isComplete;
  final Widget row;
}

/// Offers names above a text field once someone types `@` in it, and emoji after `:` and two
/// letters.
class MentionPicker extends StatefulWidget {
  const MentionPicker({
    super.key,
    required this.session,
    required this.channelId,
    required this.controller,
    required this.child,
  });

  final Session session;

  /// Only people who can see this channel are offered. Nobody else would hear of it.
  final String channelId;

  /// Of the text field in [child].
  final TextEditingController controller;
  final Widget child;

  @override
  State<MentionPicker> createState() => _MentionPickerState();
}

class _MentionPickerState extends State<MentionPicker> {
  static const _most = 8;

  final _portal = OverlayPortalController();
  final _chosenRow = GlobalKey();
  bool _hasFocus = false;

  /// Where the `@` or `:` is that the list is for, and what follows it.
  BegunName? _begun;
  List<_Choice> _choices = const [];
  int _chosen = 0;

  /// Where the `@` or `:` is whose list the person closed.
  int? _closedAt;

  /// The channel whose people are kept up to date for this.
  String? _shown;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
    widget.session.addListener(_update);
    widget.session.channelPeople.addListener(_update);
  }

  @override
  void didUpdateWidget(MentionPicker old) {
    super.didUpdateWidget(old);
    assert(
      old.controller == widget.controller && old.session == widget.session,
    );
    if (old.channelId != widget.channelId) _show(null);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    widget.session.removeListener(_update);
    widget.session.channelPeople.removeListener(_update);
    _show(null);
    super.dispose();
  }

  void _show(String? channelId) {
    if (channelId == _shown) return;
    final people = widget.session.channelPeople;
    if (_shown case final old?) people.hide(old);
    _shown = channelId;
    if (channelId != null) people.show(channelId);
  }

  void _update() {
    final value = widget.controller.value;
    final canBegin = _hasFocus && value.selection.isCollapsed;
    final cursor = value.selection.baseOffset;
    final mention = canBegin ? mentionBefore(value.text, cursor) : null;
    final session = widget.session;
    final own = canBegin ? session.emojiIn(widget.channelId) : null;
    final begun =
        mention ?? (own == null ? null : emojiBefore(value.text, cursor));
    if (begun?.start != _closedAt) _closedAt = null;
    if (begun == null || _closedAt != null) {
      _show(null);
      if (_choices.isEmpty) return;
      return _set(null, const []);
    }
    if (mention == null) {
      _show(null);
      final serverName = session.server?.name ?? '';
      return _set(
        begun,
        [
          for (final emoji in ownEmojiCalled(begun.name, own!))
            _Choice.ownEmoji(emoji, serverName),
          for (final emoji in emojiCalled(begun.name)) _Choice.emoji(emoji),
        ].take(_most).toList(),
      );
    }
    _show(widget.channelId);
    final viewers = session.channelPeople.of(widget.channelId);
    _set(begun, [
      for (final person in peopleCalled(begun.name, [
        for (final person in session.members)
          if (person.id != session.account.id &&
              (viewers?.contains(person.id) ?? true))
            person,
      ]).take(_most))
        _Choice.person(person, begun.name),
    ]);
  }

  void _set(BegunName? begun, List<_Choice> choices) {
    // The same one stays chosen while others come and go around it.
    final id = begun == _begun ? _choices.elementAtOrNull(_chosen)?.id : null;
    setState(() {
      _begun = begun;
      _choices = choices;
      _chosen = max(0, choices.indexWhere((choice) => choice.id == id));
    });
    choices.isEmpty ? _portal.hide() : _portal.show();
  }

  void _move(int by) {
    setState(() => _chosen = (_chosen + by) % _choices.length);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chosenRow.currentContext case final row?) {
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
          alignment: 0.5,
        );
      }
    });
  }

  void _close() {
    _closedAt = _begun?.start;
    _update();
  }

  void _pick(_Choice choice) {
    final text = widget.controller.text;
    final (:start, :name) = _begun!;
    final before = '${text.substring(0, start)}${choice.text} ';
    final after = text.substring(start + 1 + name.length);
    widget.controller.value = TextEditingValue(
      text: before + (after.startsWith(' ') ? after.substring(1) : after),
      selection: TextSelection.collapsed(offset: before.length),
    );
  }

  static const _up = SingleActivator(LogicalKeyboardKey.arrowUp);
  static const _down = SingleActivator(LogicalKeyboardKey.arrowDown);
  static const _escape = SingleActivator(LogicalKeyboardKey.escape);
  static const _tab = SingleActivator(LogicalKeyboardKey.tab);
  static const _enter = SingleActivator(LogicalKeyboardKey.enter);

  /// Looks at the names as they are now, because keys can come faster than frames.
  KeyEventResult _onKey(KeyEvent event) {
    // These keys belong to the list of an input method while it is open.
    if (_choices.isEmpty ||
        defaultTargetPlatform != TargetPlatform.android &&
            widget.controller.value.isComposingRangeValid) {
      return KeyEventResult.ignored;
    }
    bool isFor(SingleActivator key) =>
        key.accepts(event, HardwareKeyboard.instance);
    final choice = _choices[_chosen];
    if (isFor(_up)) {
      _move(-1);
    } else if (isFor(_down)) {
      _move(1);
    } else if (isFor(_escape)) {
      _close();
    } else if (isFor(_tab) || isFor(_enter) && !choice.isComplete) {
      _pick(choice);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _list(BuildContext context, OverlayChildLayoutInfo field) {
    final palette = context.palette;
    final corner = MatrixUtils.transformPoint(
      field.childPaintTransform,
      Offset.zero,
    );
    return Positioned(
      left: corner.dx,
      bottom: field.overlaySize.height - corner.dy + 6,
      width: min(field.childSize.width, 420),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (corner.dy - 12).clamp(0, 360).toDouble(),
        ),
        // A press on a name is not one outside the text field.
        child: TextFieldTapRegion(
          child: Material(
            color: palette.panel,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: palette.corners,
              side: BorderSide(color: palette.line),
            ),
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: widget.controller.text.startsWith('@', _begun!.start)
                  ? 'People to mention'
                  : 'Emoji to choose',
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, choice) in _choices.indexed)
                      _Row(
                        key: index == _chosen ? _chosenRow : null,
                        isChosen: index == _chosen,
                        onTap: () => _pick(choice),
                        child: choice.row,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) => _onKey(event),
    skipTraversal: true,
    onFocusChange: (hasFocus) {
      _hasFocus = hasFocus;
      _update();
    },
    child: OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: _list,
      child: widget.child,
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.isChosen,
    required this.onTap,
    required this.child,
  });

  final bool isChosen;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isChosen,
        // Says what is chosen while the keyboard stays in the text field.
        liveRegion: isChosen,
        child: InkWell(
          canRequestFocus: false,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: isTouch ? 48 : 0),
            color: isChosen ? palette.line : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: 13,
                color: isChosen ? palette.text : palette.muted,
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow(this.person);

  final Member person;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      PersonPicture(id: person.id, name: person.displayName, size: 26),
      Flexible(child: _Name(person.displayName)),
      // Someone could take the name of another person, but not their username.
      Flexible(
        child: Text(
          '@${person.username}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class _EmojiRow extends StatelessWidget {
  const _EmojiRow({required this.picture, required this.name, this.from});

  final Widget picture;
  final String name;

  /// The server that has it. Null for the ones that everyone has.
  final String? from;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      SizedBox(
        width: 28,
        child: ExcludeSemantics(child: Center(child: picture)),
      ),
      Expanded(child: _Name(name)),
      if (from case final from?)
        Flexible(
          child: Text(from, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
    ],
  );
}

class _Name extends StatelessWidget {
  const _Name(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Text(
    name,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 15, color: context.palette.text),
  );
}
