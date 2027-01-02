import 'package:flutter/widgets.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';

/// Whether this person may add counters in [channel], and count.
bool mayCount(Channel channel) => channel.may('send_messages');

/// Whether this person may type in a number or a name there, and remove a counter.
bool mayChangeCounters(Channel channel) => channel.may('manage_messages');

const mostCountersText =
    '${Counter.mostInChannel} counters is the most. Someone who may manage '
    'messages can remove one.';

/// What [counter] is called, as it may be on screen now. Anyone who may write can name one.
String counterName(BuildContext context, Counter counter) =>
    StreamerScope.safeText(context, counter.name);

/// Who changed a counter last, for the middle of a sentence.
String lastChangedBy(Session session, Counter counter) =>
    switch (counter.changedBy) {
      null => 'someone who left',
      final id when id == session.account.id => 'you',
      final id => counter.changedByName ?? session.nameInWords(id),
    };

/// What a screen reader says for a whole counter.
String counterInWords(BuildContext context, Session session, Counter counter) =>
    '${counterName(context, counter)}, ${counter.number}, last changed by '
    '${lastChangedBy(session, counter)}';

/// Why a counter stayed as it was. [what] did not happen, such as "Not counted".
String counterProblem(ApiException error, {required String what}) =>
    switch (error.problem) {
      ApiProblem.offline => '$what. Check your connection and try again.',
      ApiProblem.notFound => '$what. Someone removed this counter.',
      _ => error.message,
    };
