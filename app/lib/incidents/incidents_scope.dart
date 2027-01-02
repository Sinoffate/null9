import 'package:flutter/widgets.dart';

import '../api/models.dart';

/// Lets everything below it open the timeline of what broke.
class IncidentsScope extends InheritedWidget {
  const IncidentsScope({
    super.key,
    required this.show,
    required this.open,
    required super.child,
  });

  /// Opens the timeline beside the text channel that it belongs to.
  final void Function(Channel channel) show;

  /// Opens the text channel itself, in place of any other page.
  final void Function(Channel channel) open;

  static void Function(Channel channel)? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<IncidentsScope>()?.show;

  static void Function(Channel channel)? opener(BuildContext context) =>
      context.getInheritedWidgetOfExactType<IncidentsScope>()?.open;

  @override
  bool updateShouldNotify(IncidentsScope old) => false;
}
