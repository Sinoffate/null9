import 'package:flutter/widgets.dart';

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
  final WidgetBuilder guest;

  static OtherCall? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OtherCall>();

  @override
  bool updateShouldNotify(OtherCall old) => false;
}

/// Draws the call that this person is in with their own account. The home page sets it.
class HomeCall {
  /// `isTyping` is whether the keyboard of a phone leaves little room.
  Widget Function(BuildContext context, {required bool isTyping})? bar;
}
