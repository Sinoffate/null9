import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../api/models.dart' show SharedFile;
import '../api/null9_api.dart';
import '../files/outgoing_file.dart';
import '../state/session.dart';
import 'audience.dart';
import 'shelf.dart';

/// An address or a password while someone writes it.
class WorkField {
  WorkField(this.kind, String value)
    : text = TextEditingController(text: value);

  final ShelfFieldKind kind;
  final TextEditingController text;
  final focus = FocusNode();

  /// Whether it shows although streamer mode is on.
  bool isShownAnyway = false;

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// A file of the section: one that it has, or one from this device.
typedef WorkFile = ({SharedFile? here, OutgoingFile? added});

/// A section while someone writes it. It outlives the page, so that a look at a channel, another
/// server or a search result loses nothing. It is in memory only.
class SectionWork extends ChangeNotifier {
  SectionWork._(this._session, this.game, this.sectionId, this.base)
    : revision = base?.revision,
      began = base?.roleIds,
      title = TextEditingController(text: base?.title),
      text = TextEditingController(text: base?.text),
      fields = [
        for (final field in base?.fields ?? const <ShelfField>[])
          WorkField(field.kind, field.value),
      ],
      files = [
        for (final file in base?.files ?? const <SharedFile>[])
          if (!file.isGone) (here: file, added: null),
      ],
      audience = Audience(_session, game.serverId, base?.roleIds, game: game) {
    audience.addListener(_onAudience);
  }

  final Session _session;
  final ShelfGame game;

  /// What the text builds on. Null for a new section.
  ShelfSection? base;

  /// Of the section at the start. It can be deleted meanwhile.
  final String? sectionId;

  /// Differs from that of [base] if the text was kept from before someone else's change.
  String? revision;

  /// Who could read the section when the person began to write: these roles, or everyone for
  /// null. The text may be meant for no one else.
  List<String>? began;

  final TextEditingController title;
  final TextEditingController text;
  final List<WorkField> fields;
  List<WorkFile> files;
  final Audience audience;

  /// What the person said that everyone may read.
  final Set<ShelfFieldKind> leftOpen = {};

  /// When the text was written, if it was kept from before.
  DateTime? foundFrom;
  bool isSaving = false;
  String? problem;

  /// Saving did not reach the server.
  bool isUnsent = false;

  /// Whether the text is on this device then.
  bool isKept = false;
  List<String> fileProblems = const [];

  /// Whether it was saved or given up. Nothing of it is kept from then on.
  bool get isDone => _isDone;
  bool _isDone = false;
  int _pages = 0;

  void _onAudience() {
    // Opening it later is another choice.
    if (audience.kind != AudienceKind.everyone) leftOpen.clear();
  }

  void update(VoidCallback change) {
    change();
    if (!_isDone) notifyListeners();
  }

  List<ShelfField> get values => [
    for (final field in fields)
      if (field.text.text.trim().isNotEmpty)
        ShelfField(field.kind, field.text.text.trim()),
  ];

  bool get hasText =>
      title.text != (base?.title ?? '') || text.text != (base?.text ?? '');

  bool get hasChanged =>
      hasText ||
      !listEquals(values, base?.fields ?? const []) ||
      !listEquals(
        [for (final file in files) file.here?.id],
        [
          for (final file in base?.files ?? const <SharedFile>[])
            if (!file.isGone) file.id,
        ],
      ) ||
      audience.isPicked;

  /// The server drops it after a day if this fails.
  void giveBack(OutgoingFile? file) {
    final id = file?.id;
    if (id == null) return;
    file!.id = null;
    unawaited(_session.api.cancelFile(id).onError<ApiException>((_, _) {}));
  }

  @override
  void dispose() {
    title.dispose();
    text.dispose();
    for (final field in fields) {
      field.dispose();
    }
    audience.dispose();
    super.dispose();
  }
}

/// The sections that someone writes, until they are saved or given up.
class SectionWorks {
  final _all = <(String, String?), SectionWork>{};

  /// The one for a section of [game], or for a new one if [sectionId] is null. The page that
  /// asks calls [leave] when it closes.
  SectionWork enter(Session session, ShelfGame game, String? sectionId) {
    final work = _all[(game.id, sectionId)] ??= SectionWork._(
      session,
      game,
      sectionId,
      game.section(sectionId),
    );
    work._pages += 1;
    // Other roles may see the game by now.
    work.audience.game = game;
    return work;
  }

  /// Whether the page that [enter]s it finds something that was begun before.
  bool has(ShelfGame game, String? sectionId) =>
      _all.containsKey((game.id, sectionId));

  void leave(SectionWork work) {
    work._pages -= 1;
    if (work.isDone) {
      _tidy(work);
    } else if (!work.isSaving && !work.hasChanged) {
      end(work);
    }
  }

  /// Forgets [work], with its addresses and passwords. Files that were sent for it are given
  /// back, unless they are [isSaved] with it.
  void end(SectionWork work, {bool isSaved = false}) {
    if (work.isDone) return;
    _all.remove((work.game.id, work.sectionId));
    work._isDone = true;
    if (!isSaved) {
      for (final file in work.files) {
        work.giveBack(file.added);
      }
    }
    _tidy(work);
  }

  /// A page that still shows it needs what is in it until it closes.
  void _tidy(SectionWork work) {
    if (work._pages == 0) work.dispose();
  }

  /// Ends those for a server whose shelf this person may not change any more.
  void drop(String serverId) {
    for (final work in [..._all.values]) {
      if (work.game.serverId == serverId) end(work);
    }
  }

  void dispose() {
    for (final work in _all.values) {
      work._isDone = true;
      _tidy(work);
    }
    _all.clear();
  }
}
