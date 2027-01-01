import 'package:flutter/widgets.dart';

import '../quick_switcher/call_spots.dart';
import '../ui/phone_sheet.dart';

/// A call in a line at the bottom. [isTyping] is whether there is little room, as above the
/// keyboard of a phone.
typedef CallLine = Widget Function(
  BuildContext context, {
  required bool isTyping,
});

/// What the servers of this person and the page for guests show of each other's call, so that
/// its buttons and signs stay in view wherever they are.
class OtherCall extends InheritedWidget {
  const OtherCall({
    super.key,
    required this.home,
    required this.guest,
    required super.child,
  });

  final HomeCall home;

  /// The call of the guest, in a line below a window. Nothing while there is none.
  final CallLine guest;

  static OtherCall? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OtherCall>();

  @override
  bool updateShouldNotify(OtherCall old) => false;
}

/// Draws the call that this person is in with their own account. The home page sets [bar].
class HomeCall {
  CallLine? bar;

  /// What [bar] opens above itself on a phone.
  final sheet = PhoneSheet();

  /// Where the call is on screen, whoever's it is.
  final spots = CallSpots();
}
