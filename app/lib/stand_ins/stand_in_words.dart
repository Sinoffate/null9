import '../api/null9_api.dart';

String daysText(int days) => days == 1 ? '1 day' : '$days days';

/// For what happens when the last of [days] is over.
String inDays(int days) => days <= 1 ? 'within a day' : 'in $days days';

/// For what only the server can know, and for what it says in words that don't fit here.
String explainStandIn(ApiException error) => switch (error.problem) {
  ApiProblem.secondStepFirst => 'First turn on a second step.',
  ApiProblem.appTooOld =>
    'Null9 on this device has to tell the server first that you are there. '
        'Check your connection, then try again.',
  ApiProblem.notFound =>
    'This has ended in the meantime. Close this and look again.',
  _ => error.message,
};
