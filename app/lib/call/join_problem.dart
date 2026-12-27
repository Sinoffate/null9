import 'dart:async' as async;
import 'dart:io';

import 'package:livekit_client/livekit_client.dart';

/// Why connecting to the media server failed, and what the person can do. The answers are
/// for the user, and never have anything from [error], which can hold the token.
String joinProblem(Object error) => switch (error) {
  MediaConnectException() =>
    'Could not get a sound connection to the server. A firewall may be blocking it. '
        'Try another network, or tell whoever runs the server.',
  // The kit gives this reason for every answer that is not a yes, also from a web proxy
  // whose media server is down.
  ConnectException(
    reason: ConnectionErrorReason.NotAllowed,
    statusCode: 401 || 403,
  ) =>
    'The server did not let you into the call. Try again. If it happens again, tell '
        'whoever runs the server.',
  ConnectException(
    reason: ConnectionErrorReason.NotAllowed,
    statusCode: 404 || >= 500,
  ) =>
    'Calls are not running on this server. Chat still works. Tell whoever runs the server.',
  ConnectException(reason: ConnectionErrorReason.Timeout) ||
  // The kit's own errors. With any other status, something did answer.
  ConnectException(
    reason: ConnectionErrorReason.InternalError,
    statusCode: 0 || 503,
  ) ||
  SocketException() ||
  async.TimeoutException() => "Could not reach the server's calls. Check your internet connection and try again.",
  _ =>
    'Could not join the call. Try again. If it happens again, tell whoever runs the '
        'server.',
};
