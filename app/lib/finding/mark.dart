import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show PermissionRow;
import '../screens/parts.dart' show LabelledField;
import '../theme/palette.dart';
import 'setting.dart';

/// Asks a page to bring [setting] into sight and to put a frame around it. Each one counts
/// once, so a second press on the same result marks it again.
class SettingMark {
  SettingMark(this.setting, this.onPage);

  final Setting setting;

  /// All that are on the same page. The frame never reaches the next one.
  final List<Setting> onPage;
}

/// A page of the settings, which shows where a [mark] is. The frame goes with the next press
/// or key.
///
/// It looks for the words of the setting on the page, so that a page needs nothing for this.
class MarkedPage extends StatefulWidget {
  const MarkedPage({super.key, required this.mark, required this.child});

  final SettingMark? mark;
  final Widget child;

  @override
  State<MarkedPage> createState() => MarkedPageState();
}

class MarkedPageState extends State<MarkedPage> {
  final _page = GlobalKey();
  final _moved = ValueNotifier(0);

  /// What the frame is around. Empty without one.
  List<RenderBox> _framed = const [];
  ScrollPosition? _scroll;
  Timer? _again;
  bool _isListening = false;

  /// The one that is being looked for.
  SettingMark? _wanted;

  /// Some pages load a part of what they show. After that, the page just stays open.
  static const _tries = 8;
  static const _pause = Duration(milliseconds: 250);

  /// Where the frame is, from the top left of the page. Null without one.
  @visibleForTesting
  Rect? get frame => _frame();

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(MarkedPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.mark != oldWidget.mark) _start();
  }

  @override
  void dispose() {
    _stop();
    _moved.dispose();
    super.dispose();
  }

  void _start() {
    _stop();
    final mark = _wanted = widget.mark;
    if (mark == null) return;
    _isListening = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    unawaited(_seek(mark, _tries));
  }

  void _stop() {
    _wanted = null;
    _again?.cancel();
    _scroll?.removeListener(_follow);
    _scroll = null;
    _framed = const [];
    if (!_isListening) return;
    _isListening = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
  }

  void _clear() {
    _stop();
    _follow();
  }

  void _onPointer(PointerEvent event) {
    // The wheel and the hand of a phone may still look around.
    if (event is PointerDownEvent) _clear();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) _clear();
    return false;
  }

  void _follow() => _moved.value++;

  Future<void> _frameDrawn() {
    SchedulerBinding.instance.scheduleFrame();
    return SchedulerBinding.instance.endOfFrame;
  }

  Future<void> _seek(SettingMark mark, int tries) async {
    bool isOver() => !mounted || _wanted != mark;
    await _frameDrawn();
    if (isOver()) return;
    var target = _find(mark, mark.setting.isAt);
    // A long list only builds what is in sight.
    final scroll = _pageScroll();
    if (target == null && scroll != null) {
      final start = scroll.pixels;
      double? under;
      for (var at = 0.0; ; at += scroll.viewportDimension * 0.8) {
        scroll.jumpTo(at.clamp(0, scroll.maxScrollExtent));
        await _frameDrawn();
        if (isOver()) return;
        target = _find(mark, mark.setting.isAt);
        if (_find(mark, mark.setting.isUnder) != null) under ??= scroll.pixels;
        if (target != null || at >= scroll.maxScrollExtent) break;
      }
      if (target == null) {
        scroll.jumpTo(under ?? start);
        await _frameDrawn();
        if (isOver()) return;
      }
    }
    target ??= _find(mark, mark.setting.isUnder);
    if (target != null) {
      await _show(mark, target);
    } else if (tries > 1) {
      _again = Timer(_pause, () => unawaited(_seek(mark, tries - 1)));
    }
  }

  Future<void> _show(SettingMark mark, _Target target) async {
    final first = target.first;
    await Scrollable.ensureVisible(first, alignment: 0.2);
    if (!mounted || _wanted != mark || !first.mounted) return;
    _scroll = Scrollable.maybeOf(first)?.position?..addListener(_follow);
    _framed = [
      for (final element in [first, ?target.last])
        if (element.renderObject case final RenderBox box) box,
    ];
    _follow();
    _focus(target);
  }

  /// Puts the keyboard and the screen reader on the setting.
  void _focus(_Target target) {
    final control = target.last ?? target.first;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    FocusNode? node;
    void look(Element element) {
      if (node != null) return;
      // A field would open the keyboard of a phone.
      if (isTouch && element.widget is EditableText) return;
      if (element.widget is Focus) {
        final found = Focus.maybeOf(
          _firstChildOf(element) ?? element,
          createDependency: false,
        );
        if (found != null && found.canRequestFocus && !found.skipTraversal) {
          node = found;
          return;
        }
      }
      element.visitChildren(look);
    }

    look(control);
    node?.requestFocus();
    control.renderObject?.sendSemanticsEvent(const FocusSemanticEvent());
  }

  static Element? _firstChildOf(Element element) {
    Element? first;
    element.visitChildren((child) => first ??= child);
    return first;
  }

  /// What scrolls the whole page. Null on a short one that doesn't.
  ScrollPosition? _pageScroll() {
    ScrollPosition? found;
    void look(Element element) {
      if (found != null) return;
      if (element case StatefulElement(state: ScrollableState(:final position))
          when position.axis == Axis.vertical &&
              position.hasContentDimensions) {
        found = position;
        return;
      }
      element.visitChildren(look);
    }

    _page.currentContext?.visitChildElements(look);
    return found;
  }

  /// The words that [isIt] knows, with what stands around them or belongs to them.
  _Target? _find(SettingMark mark, bool Function(String text) isIt) {
    Element? words, whole, control;
    var isPast = false;
    bool isOther(String text) =>
        mark.onPage.any((other) => other != mark.setting && other.isAt(text));
    void look(Element element, Element? around) {
      if (isPast || control != null) return;
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) return;
      if (_isWhole(widget)) around ??= element;
      if (widget is Text && _hasSize(element)) {
        final text = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        if (words == null && isIt(text)) {
          words = element;
          whole = around;
          if (whole != null) isPast = true;
          return;
        }
        if (words != null && isOther(text)) {
          isPast = true;
          return;
        }
      }
      if (words != null && _isControl(widget)) {
        // Something between the two can hold the words of another setting.
        if (!_holds(element, isOther)) control = element;
        isPast = true;
        return;
      }
      element.visitChildren((child) => look(child, around));
    }

    _page.currentContext?.visitChildElements((child) => look(child, null));
    return switch ((whole, words)) {
      (final whole?, _) => (first: whole, last: null),
      (_, final words?) => (first: words, last: control),
      _ => null,
    };
  }

  static bool _hasSize(Element element) => switch (element.renderObject) {
    final RenderBox box => box.hasSize && !box.size.isEmpty,
    _ => false,
  };

  static bool _holds(Element element, bool Function(String text) test) {
    var holds = false;
    void look(Element child) {
      if (holds) return;
      if (child.widget case Text(:final data?)) holds = test(data);
      child.visitChildren(look);
    }

    look(element);
    return holds;
  }

  /// Whether the name of a setting is a part of this.
  static bool _isWhole(Widget widget) =>
      widget is ListTile ||
      widget is LabelledField ||
      widget is PermissionRow ||
      widget is InputDecorator ||
      widget is TextField ||
      widget is DropdownMenu ||
      widget is ButtonStyleButton;

  /// Whether the name of a setting can stand above this.
  static bool _isControl(Widget widget) =>
      _isWhole(widget) ||
      widget is Slider ||
      widget is RadioGroup ||
      widget is SegmentedButton ||
      widget is Switch;

  Rect? _frame() {
    final page = _page.currentContext?.findRenderObject();
    Rect? all;
    for (final box in _framed) {
      if (page == null || !box.attached || !box.hasSize) return null;
      final rect = box.localToGlobal(Offset.zero, ancestor: page) & box.size;
      all = all?.expandToInclude(rect) ?? rect;
    }
    return all;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _Frame(
      _frame,
      color: context.palette.onMain(context.palette.accent),
      corners: context.palette.corners,
      repaint: _moved,
    ),
    child: KeyedSubtree(key: _page, child: widget.child),
  );
}

/// The words of a setting or all of it, and the control that stands below the words.
typedef _Target = ({Element first, Element? last});

class _Frame extends CustomPainter {
  _Frame(
    this.place, {
    required this.color,
    required this.corners,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final Rect? Function() place;
  final Color color;
  final BorderRadius corners;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = place()?.inflate(8);
    if (rect == null) return;
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawRRect(
        corners.toRRect(rect),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_Frame old) =>
      color != old.color || corners != old.corners;
}
