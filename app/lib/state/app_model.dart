import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../voice_input/voice_input.dart';
import 'session.dart';
import 'session_store.dart';

/// Whether someone is signed in, and to which server.
class AppModel extends ChangeNotifier {
  AppModel({
    required this.store,
    required this.voice,
    required this.makeApi,
    required this.connectLive,
  });

  final SessionStore store;

  /// Every call goes through this, so that the microphone starts closed.
  final VoiceInput voice;
  final Null9Api Function(ServerAddress address) makeApi;
  final Future<LiveSocket> Function(ServerAddress address, String token)
  connectLive;

  bool isStarting = true;

  /// Whether the key store holds a session.
  bool _isSaved = false;
  Session? session;

  /// Something to tell the person, such as why they were signed out.
  String? notice;

  /// Opens the session from last time, if there is one.
  Future<void> start() async {
    try {
      final saved = await store.load();
      if (saved != null) {
        _isSaved = true;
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
      _isSaved = true;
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
      voice: voice,
      onSignedOut: () =>
          unawaited(_close('You were signed out. Sign in to go on.')),
    );
    opened.start();
  }

  Future<void> signOut() async {
    final api = session?.api;
    // This device forgets the session whatever the answer is.
    api?.onSignedOut = null;
    var hasEnded = true;
    try {
      await api?.signOut();
    } on ApiException catch (error) {
      hasEnded = error.problem == ApiProblem.signedOut;
    }
    final isErased = await _close(null);
    if (!hasEnded && !isErased) {
      notice =
          'The server could not be reached, and the session could not be erased '
          "from this device's key store. Unlock the key store, then sign in and "
          'out again.';
      notifyListeners();
    }
  }

  /// Answers whether no session is left on this device.
  Future<bool> _close(String? reason) async {
    final closing = session;
    if (closing == null) return true;
    session = null;
    notice = reason;
    notifyListeners();
    closing.dispose();
    try {
      await store.clear();
      _isSaved = false;
    } on SessionStoreException {
      // Nothing to erase if it was never saved.
    }
    return !_isSaved;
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
