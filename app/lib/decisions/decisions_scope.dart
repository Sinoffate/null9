import 'package:material_ui/material_ui.dart';

import '../api/models.dart';

const decisionIcon = Icons.mark_chat_read_outlined;

/// Shows what was decided in a channel, at one decision if there is an [id].
typedef ShowDecisions = void Function(Channel channel, {String? id});

/// Lets everything below it show decisions, and open the list of them. While [show] is null,
/// nobody may notice that messages can be marked.
class DecisionsScope extends InheritedWidget {
  const DecisionsScope({super.key, required this.show, required super.child});

  final ShowDecisions? show;

  /// Null where nothing of decisions is shown.
  static ShowDecisions? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DecisionsScope>()?.show;

  @override
  bool updateShouldNotify(DecisionsScope old) =>
      (old.show == null) != (show == null);
}
