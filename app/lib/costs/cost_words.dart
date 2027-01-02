import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart' show dayInWords;
import '../streamer_mode/streamer_mode.dart';
import 'cost.dart';

const costIcon = Icons.receipt_long_outlined;

/// The name of a list as it may be shown now.
String listNameOf(BuildContext context, String name) =>
    name.isEmpty ? 'Shared costs' : StreamerScope.safeText(context, name);

/// What a cost was for, as it may be shown now.
String whatOf(BuildContext context, CostEntry entry) => entry.what.isEmpty
    ? 'Its name is gone with an account'
    : StreamerScope.safeText(context, entry.what);

/// Such as "today" or "29 December".
String dayOfCost(DateTime day, DateTime now) => DateUtils.isSameDay(day, now)
    ? 'today'
    : dayInWords(day, withYear: day.year != now.year);

/// Such as "Mako, Tess and Orrin".
String namesInWords(List<String> names) => switch (names) {
  [] => '',
  [final only] => only,
  [...final first, final last] => '${first.join(', ')} and $last',
};

/// What to say when something about shared costs did not work out.
String costProblem(ApiException error) => switch (error.problem) {
  ApiProblem.offline => 'Null9 has lost the connection.',
  ApiProblem.notFound => 'You are no longer on this list, or this is gone.',
  _ => error.message,
};
