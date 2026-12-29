import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'mentions.dart';

/// Offers names above a text field once someone types `@` in it.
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

  /// Where the `@` is that the names are for, and what follows it.
  ({int start, String name})? _begun;
  List<Member> _people = const [];
  int _chosen = 0;

  /// Where the `@` is whose names the person closed.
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
    final begun = _hasFocus && value.selection.isCollapsed
        ? mentionBefore(value.text, value.selection.baseOffset)
        : null;
    if (begun?.start != _closedAt) _closedAt = null;
    if (begun == null || _closedAt != null) {
      _show(null);
      if (_people.isEmpty) return;
      return _set(null, const []);
    }
    _show(widget.channelId);
    final viewers = widget.session.channelPeople.of(widget.channelId);
    _set(
      begun,
      peopleCalled(begun.name, [
        for (final person in widget.session.members)
          if (person.id != widget.session.account.id &&
              (viewers?.contains(person.id) ?? true))
            person,
      ]).take(_most).toList(),
    );
  }

  void _set(({int start, String name})? begun, List<Member> people) {
    // The same person stays chosen while others come and go around them.
    final id = begun == _begun ? _people.elementAtOrNull(_chosen)?.id : null;
    setState(() {
      _begun = begun;
      _people = people;
      _chosen = max(0, people.indexWhere((person) => person.id == id));
    });
    people.isEmpty ? _portal.hide() : _portal.show();
  }

  void _move(int by) {
    setState(() => _chosen = (_chosen + by) % _people.length);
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

  void _pick(Member person) {
    final text = widget.controller.text;
    final (:start, :name) = _begun!;
    final before = '${text.substring(0, start)}@${person.username} ';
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
    if (_people.isEmpty ||
        defaultTargetPlatform != TargetPlatform.android &&
            widget.controller.value.isComposingRangeValid) {
      return KeyEventResult.ignored;
    }
    bool isFor(SingleActivator key) =>
        key.accepts(event, HardwareKeyboard.instance);
    final person = _people[_chosen];
    if (isFor(_up)) {
      _move(-1);
    } else if (isFor(_down)) {
      _move(1);
    } else if (isFor(_escape)) {
      _close();
    } else if (isFor(_tab) ||
        // A name that is written in full needs no other Enter to be sent.
        isFor(_enter) && person.username != _begun!.name.toLowerCase()) {
      _pick(person);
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
              label: 'People to mention',
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, person) in _people.indexed)
                      _Row(
                        key: index == _chosen ? _chosenRow : null,
                        person: person,
                        isChosen: index == _chosen,
                        onTap: () => _pick(person),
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
    required this.person,
    required this.isChosen,
    required this.onTap,
  });

  final Member person;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isChosen,
        // Says who is chosen while the keyboard stays in the text field.
        liveRegion: isChosen,
        child: InkWell(
          canRequestFocus: false,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: isTouch ? 48 : 0),
            color: isChosen ? palette.line : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              spacing: 10,
              children: [
                PersonPicture(
                  id: person.id,
                  name: person.displayName,
                  size: 26,
                ),
                Flexible(
                  child: Text(
                    person.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: palette.text),
                  ),
                ),
                // Someone could take the name of another person, but not their username.
                Flexible(
                  child: Text(
                    '@${person.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: isChosen ? palette.text : palette.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
