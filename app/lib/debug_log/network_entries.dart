import 'dart:io';

import 'log_entry.dart';

/// The number that the system gives to [error], if it has one.
int? systemErrorOf(IOException error) => switch (error) {
  SocketException(:final osError?) => osError.errorCode,
  TlsException(:final osError?) => osError.errorCode,
  _ => null,
};

/// Why a request got no answer that the app could use.
enum RequestProblem {
  tookTooLong,

  /// The certificate or the encryption was not right.
  notSecure,
  noConnection,
  notNull9,
}

/// A request to the server that failed or took long. It leaves out which server, and any id.
class RequestEntry extends LogEntry {
  RequestEntry({
    required this.method,
    required String path,
    required this.took,
    this.status,
    this.number,
    this.problem,
    this.systemError,
  }) : path = SafeText.path(path);

  /// Whether a request with this answer is worth an entry.
  static bool isNews(int status, Duration took) =>
      status >= 400 || took >= const Duration(seconds: 2);

  final String method;
  final SafeText path;
  final Duration took;
  final int? status;

  /// What the server's own log calls this request.
  final String? number;
  final RequestProblem? problem;

  /// The number that the system gives to what went wrong.
  final int? systemError;

  @override
  String get kind => 'request';

  @override
  Map<String, Object?> get values => {
    'method': SafeText.method(method),
    'path': path,
    'status': status,
    'took': took,
    'problem': problem,
    'system_error': systemError,
    'number': SafeText.uuid(number),
  };
}

/// The connection for live updates works, after [took].
class LiveOpened extends LogEntry {
  const LiveOpened(this.took);
  final Duration took;

  @override
  String get kind => 'live connection opened';

  @override
  Map<String, Object?> get values => {'took': took};
}

/// The connection for live updates ended after it had worked, or could not be opened.
class LiveLost extends LogEntry {
  const LiveLost({
    required this.wasOpen,
    this.code,
    this.isUnreadable = false,
    this.retryIn,
  });

  final bool wasOpen;

  /// Why the server closed it, as `docs/server-api.md` lists. Null if it just broke.
  final int? code;

  /// The app closed it, because it could not read a message.
  final bool isUnreadable;

  /// Null if the app does not try again.
  final Duration? retryIn;

  @override
  String get kind => 'live connection lost';

  @override
  Map<String, Object?> get values => {
    'was_open': wasOpen,
    'code': code,
    'unreadable': isUnreadable ? true : null,
    'retry_in': retryIn,
  };
}

/// Why the connection for live updates could not be opened.
class LiveRefused extends LogEntry {
  const LiveRefused(this.problem, {this.status, this.systemError});

  final RequestProblem problem;
  final int? status;
  final int? systemError;

  @override
  String get kind => 'live connection refused';

  @override
  Map<String, Object?> get values => {
    'problem': problem,
    'status': status,
    'system_error': systemError,
  };
}
