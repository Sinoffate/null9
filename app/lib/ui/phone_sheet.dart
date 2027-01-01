import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart' show CallThumb;
import '../theme/palette.dart';
import '../theme/reading.dart';

/// A sheet at the bottom of a phone's page that ends above the call panel. One of the system's
/// kind would cover mute, deafen and leave.
class PhoneSheet extends ChangeNotifier {
  Widget? _shown;
  Completer<void>? _closed;
  Object? _name;
  CallThumb? _side;
  int _places = 0;
  var _isDisposed = false;

  /// Whether a [PhoneSheetPlace] is on screen. A tablet has none.
  bool get hasPlace => _places > 0;
  bool get isOpen => _shown != null;

  /// Whether the sheet that was opened with [name] is open.
  bool isShowing(Object name) => isOpen && _name == name;

  /// Opens [sheet] in place of the one that is open. Completes when it closes. With a [side]
  /// it only takes the width that a list needs, at that side.
  Future<void> show(Widget sheet, {Object? name, CallThumb? side}) {
    close();
    _name = name;
    _side = side;
    _shown = KeyedSubtree(key: UniqueKey(), child: sheet);
    final closed = _closed = Completer();
    notifyListeners();
    return closed.future;
  }

  void close() {
    if (_shown == null) return;
    _shown = null;
    _closed?.complete();
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    close();
    super.dispose();
  }
}

/// The page that a [PhoneSheet] covers. It leaves out what must stay in reach.
class PhoneSheetPlace extends StatefulWidget {
  const PhoneSheetPlace({super.key, required this.sheet, required this.child});

  final PhoneSheet sheet;
  final Widget child;

  @override
  State<PhoneSheetPlace> createState() => _PhoneSheetPlaceState();
}

class _PhoneSheetPlaceState extends State<PhoneSheetPlace> {
  late final PhoneSheet _sheet = widget.sheet;

  @override
  void initState() {
    super.initState();
    _sheet._places++;
  }

  @override
  void dispose() {
    _sheet._places--;
    // Not while the tree is being built.
    scheduleMicrotask(() {
      if (!_sheet.hasPlace) _sheet.close();
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sheet,
    builder: (context, _) {
      final palette = context.palette;
      return Stack(
        fit: StackFit.expand,
        children: [
          BehindPhoneSheet(sheet: _sheet, child: widget.child),
          if (_sheet._shown case final shown?)
            // Room to press beside it, however much it holds.
            Container(
              padding: const EdgeInsets.only(top: 40),
              alignment: switch (_sheet._side) {
                null => Alignment.bottomCenter,
                CallThumb.left => Alignment.bottomLeft,
                CallThumb.right => Alignment.bottomRight,
              },
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  // Large words need more of it.
                  maxWidth: _sheet._side == null
                      ? double.infinity
                      : ReadingScope.room(context, 296),
                ),
                child: Material(
                  color: palette.panel,
                  clipBehavior: Clip.antiAlias,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(20),
                  ),
                  child: FocusScope(autofocus: true, child: shown),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Darkens [child] while the sheet is open. A press there closes it.
class BehindPhoneSheet extends StatelessWidget {
  const BehindPhoneSheet({super.key, required this.sheet, required this.child});

  final PhoneSheet sheet;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sheet,
    builder: (context, _) => Stack(
      children: [
        ExcludeSemantics(
          excluding: sheet.isOpen,
          child: ExcludeFocus(excluding: sheet.isOpen, child: child),
        ),
        if (sheet.isOpen)
          Positioned.fill(
            child: Semantics(
              button: true,
              label: 'Close',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: sheet.close,
                child: const ColoredBox(color: Colors.black54),
              ),
            ),
          ),
      ],
    ),
  );
}
