import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../call/call_key_link.dart';
import 'shelf.dart';

/// What someone wrote into a section and has not saved. It never holds an address or a
/// password.
@immutable
class SectionDraft {
  const SectionDraft({
    required this.title,
    required this.text,
    this.revision,
    required this.at,
    this.readers,
    this.began,
  });

  SectionDraft._fromJson(Json json)
    : title = json['title'] as String,
      text = json['text'] as String,
      revision = json['revision'] as String?,
      at = DateTime.parse(json['at'] as String).toLocal(),
      readers = _rolesFrom(json['readers']),
      began = _rolesFrom(json['began']);

  static (List<String>?,)? _rolesFrom(Object? json) => switch (json) {
    {'role_ids': final List<Object?>? roleIds} => (
      roleIds?.cast<String>().toList(),
    ),
    _ => null,
  };

  final String title;
  final String text;

  /// Of the section that it builds on. Null for a new one.
  final String? revision;
  final DateTime at;

  /// Who can read it, if that was chosen here. The roles in it are as the server takes them.
  final (List<String>?,)? readers;

  /// Who could read the section when the person began to write, if it was there.
  final (List<String>?,)? began;

  Json _toJson() => {
    'title': title,
    'text': text,
    'revision': revision,
    'at': at.toUtc().toIso8601String(),
    if (readers case (final roleIds,)) 'readers': {'role_ids': roleIds},
    if (began case (final roleIds,)) 'began': {'role_ids': roleIds},
  };
}

/// The texts that one account began on this device. They are in the system's key store,
/// because a section can be for a few people only.
class SectionDrafts {
  SectionDrafts(this._store, this._whose);

  /// Null keeps them in memory only.
  final SecretStore? _store;

  /// The server and the account.
  final String _whose;

  /// The oldest ones go first.
  static const _most = 10;

  Map<String, SectionDraft>? _all;
  bool _isErased = false;

  /// One thing after the other, so that nothing is written after it was erased.
  Future<void> _last = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() action) {
    final next = _last.then((_) => action());
    _last = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  static String _key(ShelfGame game, String? sectionId) =>
      '${game.serverId} ${game.id} ${sectionId ?? 'new'}';

  Future<Map<String, SectionDraft>> _load() async {
    if (_all case final all?) return all;
    final store = _store;
    // Nobody has to open the key store only to look at a game.
    if (store == null || !store.wasSaved) return _all = {};
    final text = await store.load();
    if (text == null) return _all = {};
    try {
      final json = jsonDecode(text) as Json;
      return _all = {
        if (json['whose'] == _whose)
          for (final MapEntry(:key, :value) in (json['drafts'] as Json).entries)
            key: SectionDraft._fromJson(value as Json),
      };
    } on FormatException {
      return _all = {};
    } on TypeError {
      return _all = {};
    }
  }

  /// Null if there is none, or the key store can't be read.
  Future<SectionDraft?> find(ShelfGame game, String? sectionId) =>
      _inTurn(() async {
        try {
          return (await _load())[_key(game, sectionId)];
        } on SecretStoreException {
          return null;
        }
      });

  /// Keeps [draft], or forgets what was kept if it is null. Answers whether the key store has
  /// it now.
  Future<bool> keep(ShelfGame game, String? sectionId, SectionDraft? draft) =>
      _inTurn(() async {
        if (_isErased) return false;
        try {
          final all = await _load();
          final key = _key(game, sectionId);
          if (draft == null && !all.containsKey(key)) return true;
          all.remove(key);
          // The newest one is at the end.
          if (draft != null) all[key] = draft;
          while (all.length > _most) {
            all.remove(all.keys.first);
          }
          await _save(all);
          return _store != null;
        } on SecretStoreException {
          return false;
        }
      });

  /// Forgets those for a server whose shelf this person may not change any more. They can
  /// hold what only its editors may read.
  Future<void> drop(String serverId) => _dropWhere((id) => id == serverId);

  /// Forgets those for servers that this person is not on any more.
  Future<void> keepOnly(Set<String> serverIds) =>
      _dropWhere((serverId) => !serverIds.contains(serverId));

  Future<void> _dropWhere(bool Function(String serverId) isGone) =>
      _inTurn(() async {
        if (_isErased) return;
        try {
          final all = await _load();
          final before = all.length;
          all.removeWhere((key, _) => isGone(key.split(' ').first));
          if (all.length < before) await _save(all);
        } on SecretStoreException {
          // Tried again the next time that the shelf loads.
          _all = null;
        }
      });

  Future<void> _save(Map<String, SectionDraft> all) async {
    final store = _store;
    if (store == null) return;
    if (all.isEmpty) return store.clear();
    await store.save(
      jsonEncode({
        'whose': _whose,
        'drafts': {
          for (final MapEntry(:key, :value) in all.entries)
            key: value._toJson(),
        },
      }),
    );
  }

  /// Deletes all of them for good. Nothing is kept after this. Answers whether nothing is
  /// left.
  Future<bool> erase() {
    _isErased = true;
    return _inTurn(() async {
      _all = {};
      try {
        if (_store?.wasSaved ?? false) await _store!.clear();
        return true;
      } on SecretStoreException {
        return false;
      }
    });
  }
}
