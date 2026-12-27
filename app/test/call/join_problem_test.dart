import 'dart:async' as async;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/join_problem.dart';

void main() {
  ConnectException answered(int status) => ConnectException(
    '',
    reason: ConnectionErrorReason.NotAllowed,
    statusCode: status,
  );

  test('says when nothing runs the calls', () {
    // What a web proxy answers when the media server behind it is down or missing.
    for (final status in [404, 500, 502, 503, 504]) {
      expect(joinProblem(answered(status)), contains('not running'));
    }
  });

  test('says when the server refuses', () {
    for (final status in [401, 403]) {
      expect(joinProblem(answered(status)), contains('did not let you'));
    }
  });

  test('says when only the sound finds no way', () {
    expect(joinProblem(MediaConnectException()), contains('firewall'));
  });

  test('says when nothing answers', () {
    final late = ConnectException('', reason: ConnectionErrorReason.Timeout);
    // The kit's own word for a computer without a network, not an answer.
    final offline = ConnectException(
      '',
      reason: ConnectionErrorReason.InternalError,
      statusCode: 503,
    );
    const gone = SocketException('No such host');
    for (final error in [late, offline, gone, async.TimeoutException('')]) {
      expect(joinProblem(error), contains('Could not reach'));
    }
  });

  test('names no cause that it does not know, and nothing from the error', () {
    // The kit's word for a web proxy that sends some other page.
    final odd = ConnectException(
      '',
      reason: ConnectionErrorReason.InternalError,
      statusCode: 302,
    );
    final token = Exception('wss://a?access_token=b');
    for (final error in [answered(400), odd, token]) {
      expect(
        joinProblem(error),
        startsWith('Could not join the call. Try again.'),
      );
      expect(joinProblem(error), isNot(contains('token')));
    }
  });
}
