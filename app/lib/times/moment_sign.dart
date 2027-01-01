import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../theme/palette.dart';
import 'moment.dart';

/// Tells its listeners when a new minute begins. It rests while there are none.
class _Minutes extends ChangeNotifier {
  Timer? _next;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_next == null) _wait();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _next?.cancel();
    _next = null;
  }

  void _wait() {
    final now = DateTime.now();
    final passed = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );
    _next = Timer(const Duration(minutes: 1) - passed, () {
      _wait();
      notifyListeners();
    });
  }
}

final _minutes = _Minutes();

/// A moment in the time zone of whoever reads it, and how far it is from now.
class MomentSign extends StatefulWidget {
  const MomentSign(this.moment, {super.key}) : onChange = null;

  /// In the box where a message is written. A press lets the person choose another one.
  const MomentSign.inBox(this.moment, {super.key, required this.onChange});

  final DateTime moment;
  final VoidCallback? onChange;

  @override
  State<MomentSign> createState() => _MomentSignState();
}

class _MomentSignState extends State<MomentSign> {
  final _tooltip = GlobalKey<TooltipState>();
  bool _isFocused = false;

  void _onFocus(bool isFocused) {
    setState(() => _isFocused = isFocused);
    if (isFocused) {
      _tooltip.currentState?.ensureTooltipVisible();
    } else {
      Tooltip.dismissAllToolTips();
    }
  }

  /// Above the buttons of a call, where a phone has them at the bottom.
  Future<void> _showDate() {
    final sheet = CallPlaces.maybeOf(context)?.sheet;
    if (sheet != null && sheet.hasPlace) {
      return sheet.show(
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Builder(builder: _dateSheet),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: _dateSheet,
    );
  }

  Widget _dateSheet(BuildContext context) {
    final distance = distanceTo(widget.moment, now: DateTime.now());
    return SafeArea(
      top: false,
      child: SizedBox(
        width: double.infinity,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(_date(context), style: context.palette.heading(20)),
              Text(
                '${distance[0].toUpperCase()}${distance.substring(1)}. '
                'In your time zone.',
                style: TextStyle(fontSize: 15, color: context.palette.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _date(BuildContext context, {bool withYear = true}) => longMoment(
    widget.moment,
    has24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
    withYear: withYear,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _minutes,
    builder: (context, _) => _sign(context),
  );

  Widget _sign(BuildContext context) {
    final palette = context.palette;
    final now = DateTime.now();
    final distance = distanceTo(widget.moment, now: now);
    final sign = Semantics(
      label: '${_date(context, withYear: false)}, $distance',
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 1),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(
            color: _isFocused ? palette.warning : palette.line,
          ),
          borderRadius: palette.corners * 0.6,
        ),
        // On a narrow screen, the distance goes under the time.
        child: Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                const Icon(Icons.schedule, size: 15),
                Flexible(
                  child: Text(
                    shortMoment(
                      widget.moment,
                      now: now,
                      has24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
                    ),
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: palette.text,
                    ),
                  ),
                ),
              ],
            ),
            // It is only true now, so nobody copies it.
            SelectionContainer.disabled(
              child: Text(
                distance,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
            ),
          ],
        ),
      ),
    );
    if (widget.onChange case final change?) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: change, child: sign),
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      return GestureDetector(
        onTap: () => unawaited(_showDate()),
        onLongPress: () => unawaited(_showDate()),
        child: sign,
      );
    }
    return Tooltip(
      key: _tooltip,
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      richMessage: TextSpan(
        text: _date(context),
        style: const TextStyle(fontWeight: FontWeight.bold),
        children: const [
          TextSpan(
            text: '\nIn your time zone',
            style: TextStyle(fontWeight: FontWeight.normal),
          ),
        ],
      ),
      child: FocusableActionDetector(
        onShowFocusHighlight: _onFocus,
        child: sign,
      ),
    );
  }
}
