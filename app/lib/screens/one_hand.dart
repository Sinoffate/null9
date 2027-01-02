import 'dart:math';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../interfaces/app_interface.dart' show chosenInterface;
import '../state/settings.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'more_below.dart';
import 'parts.dart';

/// Why the buttons of a call stand where they always do, although the person chose a thumb.
enum ThumbLimit { interface, tablet, sideways }

/// Null where the choice of a thumb holds.
ThumbLimit? thumbLimit(BuildContext context, Settings settings) {
  if (chosenInterface(settings) != null) return ThumbLimit.interface;
  final size = MediaQuery.sizeOf(context);
  if (size.shortestSide >= 600) return ThumbLimit.tablet;
  // Split screen can leave as little height.
  return size.width > size.height || size.height < 480
      ? ThumbLimit.sideways
      : null;
}

/// The thumb for which the buttons of a call stand now. Null for the usual place.
CallThumb? thumbIn(BuildContext context, Settings settings) =>
    defaultTargetPlatform == TargetPlatform.android &&
        thumbLimit(context, settings) == null
    ? settings.callThumb
    : null;

/// The panel of a call for one thumb: mute in the corner, then deafen, "More", a gap, and
/// leave. The buttons keep their place whatever stands above them.
class OneHandPanel extends StatelessWidget {
  const OneHandPanel({
    super.key,
    required this.thumb,
    required this.isTyping,
    required this.fixed,
    required this.news,
    required this.name,
    required this.signs,
    required this.gapSign,
    required this.talk,
    required this.buttons,
  });

  final CallThumb thumb;

  /// Whether the keyboard is open, which leaves little room.
  final bool isTyping;

  /// Stands at the top and never scrolls.
  final List<Widget> fixed;

  /// Scrolls if there is much of it.
  final List<Widget> news;

  /// The name of the channel. Null while there is no room for it.
  final Widget? name;

  /// Stands beside [name], or below it where both don't fit.
  final List<Widget> signs;

  /// A small sign in the gap before the button to leave.
  final Widget? gapSign;

  /// The button to talk, if there is one.
  final Widget? talk;

  /// Mute, deafen, "More" and leave, in this order. A guest has no "More", and no mute
  /// where they may not speak. Leave is always the last one and keeps its place.
  final List<Widget> buttons;

  static const buttonWidth = 64.0, edge = 10.0;
  static const _between = 8.0, _gap = 68.0;
  static const _talkWidth = 3 * buttonWidth + 2 * _between;

  /// As wide as the smallest phone has it, so that a thumb doesn't have to reach farther.
  static const _largeWidth = 340.0;

  /// Whether the buttons need two rows. With more space in large text too, nothing would be
  /// left above the keyboard, so there they are a row of icons.
  static bool hasRows(BuildContext context, {required bool isTyping}) =>
      hasLargeText(context) && !(isTyping && ReadingScope.isRoomy(context));

  @override
  Widget build(BuildContext context) {
    final isLarge = hasLargeText(context);
    final hasTwo = hasRows(context, isTyping: isTyping);
    final height = MediaQuery.sizeOf(context).height;
    final rowHeight = isTyping
        ? 48.0
        : isLarge
        ? 64.0
        : 56.0;
    final side = thumb == CallThumb.left
        ? Alignment.centerLeft
        : Alignment.centerRight;
    final below =
        (hasTwo ? 2 * rowHeight + 12 : rowHeight) +
        (talk == null ? 0 : 90) +
        (name == null ? 0 : 60);
    final most = isTyping ? height * 0.2 : max(80.0, height * 0.5 - below);
    return Padding(
      padding: const EdgeInsets.fromLTRB(edge, 4, edge, edge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...fixed,
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: most),
            child: MoreBelow(
              background: context.palette.bar,
              builder: (scroll) => SingleChildScrollView(
                controller: scroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: news,
                ),
              ),
            ),
          ),
          if (name case final name?)
            _NameAndSigns(
              children: [
                name,
                Wrap(
                  spacing: _RenderNameAndSigns._between,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: signs,
                ),
              ],
            )
          else
            ...signs,
          if (name == null) const SizedBox(height: 4),
          if (talk case final talk?)
            Padding(
              padding: EdgeInsets.only(bottom: isTyping ? 8 : 10),
              child: Align(
                alignment: side,
                child: SizedBox(
                  width: isLarge ? _largeWidth : _talkWidth,
                  child: talk,
                ),
              ),
            ),
          Align(
            alignment: side,
            // Left and right only mirror each other. A screen reader and a keyboard go the
            // same way in both.
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: hasTwo ? _twoRows(rowHeight) : _oneRow(rowHeight),
              ),
            ),
          ),
        ],
      ),
    );
  }

  TextDirection get _direction =>
      thumb == CallThumb.left ? TextDirection.ltr : TextDirection.rtl;

  /// How many buttons there are beside leave.
  int get _others => buttons.length - 1;

  Widget _button(int index) => Semantics(
    sortKey: OrdinalSortKey(index.toDouble()),
    child: FocusTraversalOrder(
      order: NumericFocusOrder(index.toDouble()),
      child: buttons[index],
    ),
  );

  Widget _gapOf(double width) => SizedBox(
    width: width,
    child: Center(child: gapSign),
  );

  Widget _oneRow(double height) => SizedBox(
    height: height,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      textDirection: _direction,
      children: [
        for (var at = 0; at < _others; at++) ...[
          if (at > 0) const SizedBox(width: _between),
          SizedBox(width: buttonWidth, child: _button(at)),
        ],
        _gapOf(_gap + (3 - _others) * (buttonWidth + _between)),
        SizedBox(width: buttonWidth, child: _button(_others)),
      ],
    ),
  );

  /// Words of such a size don't fit four in a row.
  Widget _twoRows(double height) {
    Widget row(int? first, int? second, Widget between) => SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        textDirection: _direction,
        children: [
          for (final (at, one) in [first, second].indexed) ...[
            if (at > 0) between,
            Expanded(
              child: one == null ? const SizedBox.shrink() : _button(one),
            ),
          ],
        ],
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _largeWidth),
      child: Column(
        spacing: 12,
        children: [
          row(_others > 2 ? 2 : null, _others, _gapOf(32)),
          row(0, _others > 1 ? 1 : null, const SizedBox(width: 12)),
        ],
      ),
    );
  }
}

/// A name and what stands beside it. The name is cut first. Where too little of it would be
/// left, the signs go below it.
class _NameAndSigns extends MultiChildRenderObjectWidget {
  const _NameAndSigns({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNameAndSigns();
}

class _Place extends ContainerBoxParentData<RenderBox> {}

class _RenderNameAndSigns extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Place>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Place> {
  static const _between = 14.0, _leastName = 56.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Place) child.parentData = _Place();
  }

  @override
  void performLayout() {
    final name = firstChild!, signs = lastChild!;
    final width = constraints.maxWidth;
    signs.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
    // How wide all of them are in one line. A [Wrap] leaves out the room between them.
    final gaps = signs is RenderWrap ? signs.childCount - 1 : 0;
    final inLine =
        signs.getMaxIntrinsicWidth(double.infinity) + gaps * _between;
    final left = width - max(inLine, signs.size.width) - _between;
    final isBeside =
        left >= min(_leastName, name.getMaxIntrinsicWidth(double.infinity));
    name.layout(
      BoxConstraints(maxWidth: isBeside ? left : width),
      parentUsesSize: true,
    );
    final nameHeight = name.size.height, signsHeight = signs.size.height;
    final nameAt = name.parentData! as _Place;
    final signsAt = signs.parentData! as _Place;
    if (isBeside) {
      final height = max(nameHeight, signsHeight);
      nameAt.offset = Offset(0, (height - nameHeight) / 2);
      signsAt.offset = Offset(
        name.size.width + _between,
        (height - signsHeight) / 2,
      );
      size = constraints.constrain(Size(width, height));
    } else {
      nameAt.offset = Offset.zero;
      signsAt.offset = Offset(0, nameHeight);
      size = constraints.constrain(Size(width, nameHeight + signsHeight));
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Something to do in a call that is not a button of its own.
class MoreEntry {
  const MoreEntry({
    required this.icon,
    required this.text,
    required this.onTap,
    this.trailing,
    this.isOn,
  });

  final IconData icon;
  final String text;
  final String? trailing;

  /// Null for what can't be turned on and off.
  final bool? isOn;

  /// Null while it can't be used.
  final VoidCallback? onTap;
}

/// What "More" opens for one thumb.
class MoreSheet extends StatelessWidget {
  const MoreSheet({
    super.key,
    required this.changes,
    required this.entries,
    required this.onClose,
  });

  /// Tells when [entries] can be others.
  final Listenable changes;

  /// What there is to do now.
  final List<MoreEntry> Function() entries;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changes,
    builder: (context, _) {
      final entries = this.entries();
      if (entries.isEmpty) {
        // The call is over.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) onClose();
        });
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [for (final entry in entries) _row(context, entry)],
        ),
      );
    },
  );

  Widget _row(BuildContext context, MoreEntry entry) {
    final palette = context.palette;
    final onTap = entry.onTap;
    final colour = onTap == null ? palette.muted : palette.text;
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        toggled: entry.isOn,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  onClose();
                  onTap();
                },
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Row(
              spacing: 12,
              children: [
                Icon(entry.icon, size: 20, color: colour),
                Expanded(
                  child: Text(
                    entry.text,
                    style: TextStyle(fontSize: 16, color: colour),
                  ),
                ),
                if (entry.trailing case final trailing?)
                  Text(trailing, style: TextStyle(color: palette.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
