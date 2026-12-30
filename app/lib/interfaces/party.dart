import 'package:flutter/foundation.dart';

import '../screens/person_in_call.dart';
import 'interface_host.dart';

/// Everyone in this person's own call, or nobody while they are in none.
List<PersonInCall> partyOf(InterfaceHost host) {
  final session = host.session;
  final channel = session.callChannel;
  final state = session.calls.state.value;
  if (channel == null) return const [];
  return [
    for (final person in state.people)
      PersonInCall(
        session: session,
        channel: channel,
        person: person,
        state: state,
        priority: host.priority,
        recordings: host.recordings,
      ),
  ];
}

/// What changes [partyOf].
Listenable partyNews(InterfaceHost host) => Listenable.merge([
  host.session.calls.state,
  host.session.codeChecks,
  host.priority,
  host.recordings,
]);
