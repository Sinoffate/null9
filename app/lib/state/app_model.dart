import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/call_service.dart';
import 'session.dart';
import 'session_store.dart';

/// Whether someone is signed in, and to which server.
class AppModel extends ChangeNotifier {
  AppModel({
    required this.store,
    required this.calls,
    required this.makeApi,
    required this.connectLive,
  });

  final SessionStore store;
  final CallService calls;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  bool isStarting = true;
  Session? session;

  /// Something to tell the person, such as why they were signed out.
  String? notice;

  /// Opens the session from last time, if there is one.
  Future<void> start() async {
    try {
      final saved = await store.load();
      if (saved != null) {
        final api = makeApi(saved.address)..token = saved.token;
        _open(saved.address, api, saved.account);
      }
    } on SessionStoreException {
      // Signing in explains what is missing.
    }
    isStarting = false;
    notifyListeners();
  }

  Future<void> signIn(
    ServerAddress address, {
    required String username,
    required String password,
  }) => _enter(
    address,
    (api) => api.signIn(username: username, password: password),
  );

  Future<void> register(
    Invitation invite, {
    required String username,
    required String password,
    String? displayName,
  }) => _enter(
    invite.address,
    (api) => api.register(
      invite: invite.code,
      username: username,
      password: password,
      displayName: displayName,
    ),
  );

  Future<void> _enter(
    ServerAddress address,
    Future<SignedIn> Function(Null9Api api) ask,
  ) async {
    final api = makeApi(address);
    final SignedIn(:account, :token) = await () async {
      try {
        return await ask(api);
      } on ApiException {
        api.close();
        rethrow;
      }
    }();
    api.token = token;
    notice = null;
    try {
      await store.save(SavedSession(address, token, account));
    } on SessionStoreException {
      notice =
          'This system has no working key store, so you will have to sign in '
          'again next time.';
    }
    _open(address, api, account);
    notifyListeners();
  }

  void _open(ServerAddress address, Null9Api api, Account account) {
    final token = api.token!;
    final opened = session = Session(
      address: address,
      api: api,
      account: account,
      connectLive: () => connectLive(address, token),
      calls: calls,
      onSignedOut: () =>
          unawaited(_close('You were signed out. Sign in to go on.')),
    );
    opened.start();
  }

  Future<void> signOut() async {
    final api = session?.api;
    // The answer no longer matters: this device forgets the session either way.
    api?.onSignedOut = null;
    try {
      await api?.signOut();
    } on ApiException {
      // The server ends an unused session by itself.
    }
    await _close(null);
  }

  Future<void> _close(String? reason) async {
    final closing = session;
    if (closing == null) return;
    session = null;
    notice = reason;
    notifyListeners();
    closing.dispose();
    try {
      await store.clear();
    } on SessionStoreException {
      // Then nothing was saved either.
    }
  }

  void dismissNotice() {
    notice = null;
    notifyListeners();
  }

  @override
  void dispose() {
    session?.dispose();
    super.dispose();
  }
}
