import 'package:flutter/widgets.dart';

import '../api/models.dart';

/// Lets everything below it open the timeline of what broke.
class IncidentsScope extends InheritedWidget {
  const IncidentsScope({super.key, required this.show, required super.child});

  /// Opens the timeline beside the text channel that it belongs to.
  final void Function(Channel channel) show;

  static void Function(Channel channel)? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<IncidentsScope>()?.show;

  @override
  bool updateShouldNotify(IncidentsScope old) => false;
}
