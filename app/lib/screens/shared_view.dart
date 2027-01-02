import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart';
import '../files/file_settings.dart';
import '../files/shared_filter.dart';
import '../files/shared_picture.dart';
import '../message_body/markup.dart';
import '../message_body/message_body.dart';
import '../message_body/spoilers.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../voice_messages/voice_file.dart';
import '../voice_messages/voice_message_scope.dart';
import 'menu_parts.dart';
import 'message_tile.dart';
import 'parts.dart';

/// One row of the list: a file or a link, and the message that it came with.
sealed class _Item {
  const _Item(this.message, {required this.isHidden});
  final Message message;

  /// Whether it is a spoiler. Then nothing here tells what it is, and it opens in the chat.
  final bool isHidden;
}

class _FileItem extends _Item {
  const _FileItem(super.message, this.file, {required super.isHidden});
  final SharedFile file;
}

class _LinkItem extends _Item {
  const _LinkItem(
    super.message,
    this.at,
    this.link,
    this.text, {
    required super.isHidden,
  });

  /// Its place among the links of the message, where the same one can stand twice.
  final int at;
  final MessageLink link;

  /// Its words in the message, or its address.
  final String text;
}

/// The files and links of a channel, the newest first.
class SharedView extends StatefulWidget {
  const SharedView({
    super.key,
    required this.session,
    required this.channel,
    required this.onOpen,
    this.openLink = openInBrowser,
  });

  final Session session;
  final Channel channel;

  /// Leads to a message.
  final void Function(Message message) onOpen;

  final OpenLink openLink;

  @override
  State<SharedView> createState() => _SharedViewState();
}

class _SharedViewState extends State<SharedView> {
  final _name = TextEditingController();
  final _scroll = ScrollController();
  Timer? _typing;

  SharedFilter _filter = const SharedFilter();
  List<SharedBy> _people = const [];

  /// Null until the first page is here.
  List<SharedEntry>? _entries;

  /// Where the next page begins. Null at the end.
  String? _next;
  bool _isLoading = false;
  String? _problem;

  /// New ones that came while the person was further down.
  final List<SharedEntry> _waiting = [];

  /// Counts what was asked for, so that a slow answer can't replace a newer one.
  int _asked = 0;

  /// What changed while a page was on its way, which may be older.
  final List<Message> _missed = [];
  late final StreamSubscription<Message?> _changes;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _changes = _session.messageChanges.listen(_onChange);
    unawaited(_load());
    unawaited(_loadPeople());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    _typing?.cancel();
    _name.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadPeople() async {
    try {
      final people = await _session.api.sharedBy(widget.channel.id);
      if (mounted) setState(() => _people = people);
    } on ApiException {
      // The list works without this choice.
    }
  }

  void _look(SharedFilter filter) {
    _typing?.cancel();
    _filter = filter;
    _entries = null;
    _next = null;
    unawaited(_load());
  }

  void _onName(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), () {
      final name = text.trim();
      if (name == _filter.name) return;
      _look(
        SharedFilter(
          kind: _filter.kind,
          authorId: _filter.authorId,
          name: name,
        ),
      );
    });
  }

  void _showEverything() {
    _name.clear();
    _look(const SharedFilter());
  }

  /// Loads the first page, or the one after those that are here.
  Future<void> _load() async {
    final asked = ++_asked;
    final isFirst = _entries == null;
    setState(() {
      _isLoading = true;
      _problem = null;
    });
    if (isFirst) {
      _missed.clear();
      _waiting.clear();
    }
    try {
      final page = await _session.api.sharedIn(
        widget.channel.id,
        kind: _filter.kind,
        authorId: _filter.authorId,
        name: _filter.name,
        before: _next,
      );
      if (!mounted || asked != _asked) return;
      _entries = [...?_entries, ...page.entries];
      _next = page.next;
    } on ApiException catch (error) {
      if (!mounted || asked != _asked) return;
      _problem = error.message;
    }
    setState(() => _isLoading = false);
    final missed = [..._missed];
    _missed.clear();
    if (_entries != null) missed.forEach(_onChange);
  }

  void _onChange(Message? message) {
    // Something was missed, and nobody knows what.
    if (message == null) {
      _entries = null;
      _next = null;
      unawaited(_load());
      return;
    }
    if (message.channelId != widget.channel.id) return;
    if (_isLoading) return _missed.add(message);
    final entries = _entries;
    // The next try gets everything.
    if (entries == null) return;
    final now = _filter.entryOf(message);
    bool isIt(SharedEntry entry) => entry.message.id == message.id;
    if (_waiting.indexWhere(isIt) case final at when at >= 0) {
      setState(() {
        if (now == null) {
          _waiting.removeAt(at);
        } else {
          _waiting[at] = now;
        }
      });
      return;
    }
    if (entries.indexWhere(isIt) case final at when at >= 0) {
      setState(() {
        _entries = [...entries.take(at), ?now, ...entries.skip(at + 1)];
      });
      return;
    }
    if (now == null) return;
    // It comes with its page.
    if (_next != null &&
        entries.isNotEmpty &&
        message.seq < entries.last.message.seq) {
      return;
    }
    final isNewest = entries.isEmpty || message.seq > entries.first.message.seq;
    if (isNewest && _scroll.hasClients && _scroll.offset > 8) {
      setState(() => _waiting.insert(0, now));
      return;
    }
    final at = entries.indexWhere((entry) => entry.message.seq < message.seq);
    setState(() {
      _entries = at < 0
          ? [...entries, now]
          : [...entries.take(at), now, ...entries.skip(at)];
      if (_people.every((person) => person.id != message.authorId)) {
        _people = [
          ..._people,
          SharedBy(id: message.authorId, name: message.authorName),
        ];
      }
    });
  }

  void _showWaiting() {
    setState(() {
      _entries = [..._waiting, ...?_entries];
      _waiting.clear();
    });
    _scroll.jumpTo(0);
  }

  List<_Item> _itemsOf(SharedEntry entry) {
    final message = entry.message;
    return [
      for (final file in message.files)
        if (entry.fileIds.contains(file.id))
          _FileItem(
            message,
            file,
            isHidden: spoilerShape(context, file) != null,
          ),
      if (entry.hasLinks)
        for (final (at, (:link, :text, :isHidden)) in linksIn(
          parseMessage(
            StreamerScope.safeText(context, message.body),
            hasSpoilers: _session.triesLater,
          ),
        ).indexed)
          if (_filter.fitsLink(text, link.uri))
            _LinkItem(message, at, link, text, isHidden: isHidden),
    ];
  }

  /// The heading above everything that was sent on [at] or in its month.
  static String _periodOf(DateTime at, DateTime now) {
    if (DateUtils.isSameDay(at, now)) return 'Today';
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    if (DateUtils.isSameDay(at, yesterday)) return 'Yesterday';
    final month = dayInWords(at).split(' ').last;
    return at.year == now.year ? month : '$month ${at.year}';
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final isWide = constraints.maxWidth >= 640;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.palette.threadInset,
              vertical: 10,
            ),
            child: _filters(isWide: isWide),
          ),
          Expanded(
            child: _list(isWide: isWide, width: constraints.maxWidth),
          ),
        ],
      );
    },
  );

  static const _kinds = {
    SharedKind.pictures: 'Pictures',
    SharedKind.voiceMessages: 'Voice messages',
    SharedKind.links: 'Links',
    SharedKind.files: 'Other files',
  };

  Widget _filters({required bool isWide}) {
    void pickKind(SharedKind? kind) => _look(
      SharedFilter(
        kind: kind,
        authorId: _filter.authorId,
        // What was typed a moment ago counts too.
        name: _name.text.trim(),
      ),
    );
    final from = _choice<String>(
      label: 'From',
      none: 'Anyone',
      value: _filter.authorId,
      choices: {
        for (final SharedBy(:id, :name) in _people)
          id: id == _session.account.id ? 'You' : name,
      },
      onPicked: (id) => _look(
        SharedFilter(kind: _filter.kind, authorId: id, name: _name.text.trim()),
      ),
    );
    final name = TextField(
      controller: _name,
      onChanged: _onName,
      decoration: const InputDecoration(
        labelText: 'Name of a file or link',
        prefixIcon: Icon(Icons.search),
      ),
    );
    if (isWide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            spacing: 10,
            children: [
              Expanded(child: name),
              SizedBox(width: 200, child: from),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (kind, label) in [
                (null, 'All'),
                for (final MapEntry(:key, :value) in _kinds.entries)
                  (key, value),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _filter.kind == kind,
                  onSelected: (_) => pickKind(kind),
                ),
            ],
          ),
        ],
      );
    }
    final kind = _choice<SharedKind>(
      label: 'Kind',
      none: 'All',
      value: _filter.kind,
      choices: _kinds,
      onPicked: pickKind,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        name,
        if (hasLargeText(context)) ...[
          kind,
          from,
        ] else
          Row(
            spacing: 8,
            children: [
              Expanded(child: kind),
              Expanded(child: from),
            ],
          ),
      ],
    );
  }

  Widget _choice<T>({
    required String label,
    required String none,
    required T? value,
    required Map<T, String> choices,
    required ValueChanged<T?> onPicked,
  }) => DropdownButtonFormField<T?>(
    // The field keeps its own value, and "Show everything" changes it from outside.
    key: ValueKey((label, value)),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      DropdownMenuItem(value: null, child: Text(none)),
      for (final MapEntry(:key, :value) in choices.entries)
        DropdownMenuItem(
          value: key,
          child: Text(value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: onPicked,
  );

  Widget _list({required bool isWide, required double width}) {
    final palette = context.palette;
    final entries = _entries;
    if (entries == null && _problem == null) {
      return const Center(child: Text('Loading files…'));
    }
    final now = DateTime.now();
    final inset = palette.threadInset;
    final isGrid = _filter.kind == SharedKind.pictures;
    const gap = 10.0;
    final columns = ((width - 2 * inset + gap) / (128 + gap)).floor().clamp(
      1,
      8,
    );

    // Only what is on screen gets built, because each picture loads whole.
    final rows = <Widget Function()>[];
    String? period;
    var tiles = <_FileItem>[];
    void endGrid() {
      for (var at = 0; at < tiles.length; at += columns) {
        final some = tiles.skip(at).take(columns).toList();
        rows.add(() => _pictureRow(some, columns: columns, gap: gap));
      }
      tiles = [];
    }

    for (final entry in entries ?? const <SharedEntry>[]) {
      for (final item in _itemsOf(entry)) {
        final of = _periodOf(item.message.createdAt, now);
        if (of != period) {
          endGrid();
          period = of;
          rows.add(() => _heading(of));
        }
        if (isGrid && item is _FileItem) {
          tiles.add(item);
        } else {
          rows.add(() => _row(item, isWide: isWide));
        }
      }
    }
    endGrid();

    if (rows.isEmpty && _next == null && _problem == null) return _empty();
    final hasMore = _next != null || _problem != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_waiting.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
            child: Semantics(
              liveRegion: true,
              child: OutlinedButton(
                onPressed: _showWaiting,
                child: Text('${_waiting.length} new'),
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
            itemCount: rows.length + (hasMore ? 1 : 0),
            itemBuilder: (_, index) =>
                index < rows.length ? rows[index]() : _end(),
          ),
        ),
      ],
    );
  }

  /// Loads the next page as soon as it comes on screen.
  Widget _end() {
    if (_problem case final problem?) {
      return Note(
        title: 'The files could not be loaded.',
        text: problem,
        action: OutlinedButton(
          onPressed: _load,
          child: const Text('Try again'),
        ),
        isBelow: true,
      );
    }
    if (!_isLoading) {
      final asked = _asked;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && asked == _asked && _next != null) unawaited(_load());
      });
    }
    return const Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: Text('Loading more…')),
    );
  }

  Widget _empty() {
    final palette = context.palette;
    final isFiltered = !_filter.isEmpty;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(palette.threadInset),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Text(
                !isFiltered
                    ? 'No files or links yet'
                    : _filter.name.isNotEmpty
                    ? 'Nothing with this name'
                    : 'Nothing of this kind',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
              if (!isFiltered)
                Text(
                  'What people send in ${widget.channel.name} shows here',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: palette.muted),
                )
              else
                OutlinedButton(
                  onPressed: _showEverything,
                  child: const Text('Show everything'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ),
  );

  Widget _row(_Item item, {required bool isWide}) => _SharedRow(
    key: ValueKey(switch (item) {
      _FileItem(:final file) => file.id,
      _LinkItem(:final message, :final at) => (message.id, at),
    }),
    session: _session,
    item: item,
    isWide: isWide,
    onOpen: () => widget.onOpen(item.message),
    openLink: widget.openLink,
  );

  Widget _pictureRow(
    List<_FileItem> items, {
    required int columns,
    required double gap,
  }) => Padding(
    padding: EdgeInsets.only(bottom: gap),
    child: Row(
      spacing: gap,
      children: [
        for (var at = 0; at < columns; at++)
          Expanded(
            child: at < items.length
                ? AspectRatio(
                    aspectRatio: 128 / 88,
                    child: _PictureTile(
                      key: ValueKey(items[at].file.id),
                      session: _session,
                      item: items[at],
                      onOpen: () => widget.onOpen(items[at].message),
                    ),
                  )
                : const SizedBox(),
          ),
      ],
    ),
  );
}

/// Whoever sent it, as the person sees them.
String _senderOf(Session session, Message message) =>
    message.authorId == session.account.id ? 'You' : message.authorName;

/// What can be done with a file or link.
List<Widget> _menuOf(
  BuildContext context,
  Session session,
  _Item item, {
  required VoidCallback onOpen,
}) => menuGroups([
  [
    MenuRow(
      icon: Icons.chat_bubble_outline,
      text: 'Show in chat',
      onPressed: onOpen,
    ),
  ],
  if (!item.isHidden)
    [
      switch (item) {
        _FileItem(:final file) => MenuRow(
          icon: Icons.download_outlined,
          text: 'Save',
          onPressed: () => unawaited(saveFile(context, session.api, file)),
        ),
        _LinkItem(:final link) => MenuRow(
          icon: Icons.copy_outlined,
          text: 'Copy address',
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: '${link.uri}')),
        ),
      },
    ],
]);

class _SharedRow extends StatefulWidget {
  const _SharedRow({
    super.key,
    required this.session,
    required this.item,
    required this.isWide,
    required this.onOpen,
    required this.openLink,
  });

  final Session session;
  final _Item item;
  final bool isWide;
  final VoidCallback onOpen;
  final OpenLink openLink;

  @override
  State<_SharedRow> createState() => _SharedRowState();
}

class _SharedRowState extends State<_SharedRow> {
  static const _side = 44.0;

  /// Whether the controls of a voice message are out.
  bool _isPlaying = false;

  String _when(BuildContext context) {
    final at = widget.item.message.createdAt;
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    // The heading above says which day.
    return DateUtils.isSameDay(at, now) || DateUtils.isSameDay(at, yesterday)
        ? timeOf(context, at)
        : dayInWords(at);
  }

  Widget _sign(BuildContext context, IconData icon) => Container(
    width: _side,
    height: _side,
    decoration: BoxDecoration(
      color: context.palette.panel,
      borderRadius: context.palette.corners,
    ),
    child: Icon(icon, size: 20, color: context.palette.muted),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = widget.session;
    final item = widget.item;
    final api = session.api;
    final by = '${_senderOf(session, item.message)}, ${_when(context)}';

    final Widget sign;
    final String title, detail;
    final VoidCallback? onTap;
    Widget? below;
    switch (item) {
      case _ when item.isHidden:
        sign = _sign(context, Icons.visibility_off_outlined);
        title = hiddenSpoiler;
        detail = switch (item) {
          _FileItem(:final file) => 'Picture, ${sizeText(file.size)}. $by',
          _LinkItem() => 'Link. $by',
        };
        onTap = widget.onOpen;
      case _LinkItem(:final link, :final text):
        sign = _sign(context, Icons.link);
        title = text;
        detail = '${link.uri.authority}. $by';
        onTap = () =>
            unawaited(openMessageLink(context, link, widget.openLink));
      case _FileItem(:final file):
        final voice = VoiceMessageScope.of(context) == null
            ? null
            : claimedLength(file);
        if (voice != null) {
          sign = _sign(context, Icons.mic_none);
          title = 'Voice message, ${clock(voice)}';
          detail = by;
          onTap = () => setState(() => _isPlaying = !_isPlaying);
          if (_isPlaying) {
            below = FileList(
              api: api,
              files: [file],
              author: item.message.authorName,
            );
          }
        } else if (mayBePicture(file)) {
          sign = _Thumbnail(
            api: api,
            file: file,
            side: _side,
            instead: _sign(context, Icons.image_outlined),
          );
          title = file.name;
          detail = 'Picture, ${sizeText(file.size)}. $by';
          onTap = () => unawaited(showLargePicture(context, api, file));
        } else {
          sign = _sign(context, Icons.insert_drive_file_outlined);
          title = file.name;
          detail = 'File, ${sizeText(file.size)}. $by';
          onTap = () => unawaited(saveFile(context, api, file));
        }
    }
    final menu = _menuOf(context, session, item, onOpen: widget.onOpen);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                child: InkWell(
                  borderRadius: palette.corners,
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      spacing: 12,
                      children: [
                        ExcludeSemantics(child: sign),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                withoutHiddenControls(title),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                detail,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (widget.isWide)
              TextButton(
                onPressed: widget.onOpen,
                child: const Text('Show in chat'),
              ),
            MenuAnchor(
              menuChildren: menu,
              builder: (context, menu, _) => IconButton(
                tooltip: 'Options for $title',
                color: palette.muted,
                icon: const Icon(Icons.more_horiz),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
          ],
        ),
        if (below case final below?)
          Padding(padding: const EdgeInsets.only(bottom: 7), child: below),
      ],
    );
  }
}

/// A small version of a picture, cut to a square, or [instead] where there is none.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.api,
    required this.file,
    required this.side,
    required this.instead,
  });

  final Null9Api api;
  final SharedFile file;
  final double side;
  final Widget instead;

  @override
  Widget build(BuildContext context) {
    if (!FileSettings.loadsPictures(context)) return instead;
    return ClipRRect(
      borderRadius: context.palette.corners,
      child: Image(
        width: side,
        height: side,
        fit: BoxFit.cover,
        image: SharedPicture(
          api,
          file.id,
          maxSide: (2 * side * MediaQuery.devicePixelRatioOf(context)).round(),
        ),
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => instead,
        frameBuilder: (_, image, frame, _) => frame == null ? instead : image,
      ),
    );
  }
}

/// A picture in the grid.
class _PictureTile extends StatelessWidget {
  const _PictureTile({
    super.key,
    required this.session,
    required this.item,
    required this.onOpen,
  });

  final Session session;
  final _FileItem item;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final file = item.file;
    final fileName = item.isHidden ? hiddenSpoiler : file.name;
    final sender = _senderOf(session, item.message);
    void open() => item.isHidden
        ? onOpen()
        : unawaited(showLargePicture(context, session.api, file));
    final name = Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          fileName,
          maxLines: 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: palette.muted),
        ),
      ),
    );
    return Material(
      color: palette.panel,
      borderRadius: palette.corners,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            label: item.isHidden
                ? 'Hidden picture from $sender. Show in chat'
                : 'Picture ${file.name} from $sender. Open larger',
            button: true,
            excludeSemantics: true,
            onTap: open,
            child: InkWell(
              onTap: open,
              child: Padding(
                // Leaves room to see that it has the focus.
                padding: const EdgeInsets.all(3),
                child:
                    item.isHidden ||
                        !mayBePicture(file) ||
                        !FileSettings.loadsPictures(context)
                    ? name
                    : Image(
                        fit: BoxFit.cover,
                        image: SharedPicture(
                          session.api,
                          file.id,
                          maxSide:
                              (240 * MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                        ),
                        errorBuilder: (_, _, _) => name,
                        frameBuilder: (_, image, frame, _) =>
                            frame == null ? const SizedBox() : image,
                      ),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.topEnd,
            child: MenuAnchor(
              menuChildren: _menuOf(context, session, item, onOpen: onOpen),
              builder: (context, menu, _) => Padding(
                padding: const EdgeInsets.all(4),
                child: IconButton(
                  tooltip: 'Options for $fileName',
                  style: IconButton.styleFrom(
                    // Readable on any picture.
                    backgroundColor: palette.main.withValues(alpha: 0.8),
                    foregroundColor: palette.text,
                    minimumSize: const Size.square(32),
                    padding: EdgeInsets.zero,
                  ),
                  iconSize: 18,
                  icon: const Icon(Icons.more_horiz),
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
