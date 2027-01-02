import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart' show DirectSession, showBlock;
import '../files/file_list.dart' show mayBePicture;
import '../message_body/message_body.dart' show OpenLink, openInBrowser;
import '../permissions/parts.dart';
import '../permissions/timeouts.dart' show momentText;
import '../screens/call_places.dart';
import '../screens/host_panel.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../message_body/spoilers.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../times/moment.dart';
import '../whispers/whisper_windows.dart' show keepWhisperChoice;
import 'models.dart';

const reportIcon = Icons.flag_outlined;

MenuRow reportRow(VoidCallback onPressed) =>
    MenuRow(icon: reportIcon, text: 'Report…', onPressed: onPressed);

extension Reporting on Session {
  /// Whether to offer reporting [userId] or what they wrote. Also during a timeout.
  bool mayReport(String userId) =>
      triesNext && userId != account.id && userId != deletedAccountId;
}

/// What someone is about to report.
sealed class ReportSubject {
  const ReportSubject();

  /// Whom it is about.
  String get userId;
}

class ReportedMessage extends ReportSubject {
  const ReportedMessage(this.message);
  final Message message;

  @override
  String get userId => message.authorId;
}

class ReportedFile extends ReportSubject {
  const ReportedFile(this.message, this.file);

  /// That it came with.
  final Message message;
  final SharedFile file;

  @override
  String get userId => message.authorId;
}

class ReportedPerson extends ReportSubject {
  const ReportedPerson(this.userId, {this.call});

  @override
  final String userId;

  /// The voice channel whose call they are in.
  final Channel? call;
}

/// What someone wrote in private messages. The server never saw it, so the person chooses
/// which of it to send.
class ReportedPrivate extends ReportSubject {
  const ReportedPrivate(this.chat, this.person, {this.message});

  final DirectChat chat;
  final DirectPerson person;

  /// Chosen at first.
  final DirectMessage? message;

  @override
  String get userId => person.id;

  /// What to choose from, oldest first: their latest texts, or those around [message].
  List<DirectMessage> get texts {
    final all = [
      for (final entry in chat.entries)
        if (entry is DirectMessage &&
            entry.authorId == person.id &&
            entry.body.trim().isNotEmpty)
          entry,
    ];
    final at = all.indexWhere((one) => one.id == message?.id);
    final end = at < 0 ? all.length : (at + 6).clamp(0, all.length);
    return all.sublist((end - NewReport.mostTexts).clamp(0, end), end);
  }
}

String _nameOf(Session session, ReportSubject subject) => switch (subject) {
  ReportedPrivate(:final chat, :final userId) => session.nameInChat(
    chat,
    userId,
  ),
  _ => session.nameOf(subject.userId),
};

/// Lets the person report something, and offers what helps them at once.
Future<void> showReportWindow(
  BuildContext context,
  Session session,
  ReportSubject subject, {
  OpenLink openLink = openInBrowser,
}) async {
  final window = _ReportWindow(
    session: session,
    subject: subject,
    openLink: openLink,
  );
  final sent = CallPlaces.maybeOf(context) == null
      ? await showDialog<(SentReport, ReportReason)>(
          context: context,
          builder: (_) => window,
        )
      : await showCallWindow<(SentReport, ReportReason)>(context, window);
  if (sent == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _SentWindow(
      session: session,
      sent: sent.$1,
      reason: sent.$2,
      subject: subject,
      openLink: openLink,
    ),
  );
}

class _ReportWindow extends StatefulWidget {
  const _ReportWindow({
    required this.session,
    required this.subject,
    required this.openLink,
  });

  final Session session;
  final ReportSubject subject;
  final OpenLink openLink;

  @override
  State<_ReportWindow> createState() => _ReportWindowState();
}

class _ReportWindowState extends State<_ReportWindow> {
  /// The person may look at another server while this is open.
  /// Null until the person chooses, if they share several with whoever wrote in private. It
  /// decides who learns of the report, so nothing is chosen for them.
  late String? _serverId = _private == null
      ? widget.session.serverId
      : _servers.length == 1
      ? _servers.single.id
      : null;
  late final _serverName = widget.session.server?.name ?? 'this server';
  late final _ownerId = widget.session.server?.ownerId;
  late final _name = _nameOf(widget.session, widget.subject);

  /// Null for what was not written in private messages.
  late final _private = switch (widget.subject) {
    final ReportedPrivate subject => subject,
    _ => null,
  };

  /// Whose moderators can read a report about private messages. They belong to no server.
  late final _servers = widget.session.sharedServers(widget.subject.userId);
  late final _texts = _private?.texts ?? const <DirectMessage>[];

  /// Whether the older ones are there too. At first only the nearest are, so that the
  /// reasons stay close.
  bool _showsOlder = false;
  late final _chosen = {
    if (_private?.message case final message?)
      if (_texts.any((one) => one.id == message.id)) message.id,
  };

  /// What goes out with the report, which is nothing for the reasons of the host.
  List<String> get _excerpt => [
    if (!(_reason?.isForHost ?? false))
      for (final text in _texts)
        if (_chosen.contains(text.id)) text.body,
  ];

  bool get _isTooLong =>
      _excerpt.fold(0, (sum, text) => sum + text.runes.length) >
      NewReport.mostCharacters;

  bool get _isAboutOwner => _private == null
      ? _ownerId == widget.subject.userId
      : _readers == ReportReaders.host;

  final _words = TextEditingController();
  ReportReason? _reason;

  /// Null until the server has said them.
  ReportReaders? _readers;
  HostInfo? _host;
  String? _loadProblem;

  /// Whether it is about the call, where nothing is kept that could be copied.
  bool _isAboutCall = false;

  /// Whether the help outside is open, where there is no reason to choose.
  bool _showsHelp = false;

  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _words.addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final serverId = _serverId;
    setState(() {
      _loadProblem = null;
      _readers = null;
    });
    final api = widget.session.api;
    ReportReaders? readers;
    HostInfo host;
    String? problem;
    try {
      if (serverId != null) {
        readers = await api.reports.readers(serverId, widget.subject.userId);
      }
    } on ApiException catch (error) {
      problem = error.problem == ApiProblem.notFound
          ? "This server can't take this report. It may be too old for that, or "
                '$_name is no longer here.'
          : error.message;
    }
    try {
      host = await api.about();
    } on ApiException {
      host = HostInfo.nothing;
    }
    // The person may have chosen another server meanwhile.
    if (!mounted || serverId != _serverId) return;
    setState(() {
      _readers = readers;
      _host = host;
      _loadProblem = problem;
    });
  }

  bool get _isForHost =>
      _isAboutOwner ||
      _readers == ReportReaders.host ||
      (_reason?.isForHost ?? false);

  bool get _needsWords =>
      _reason == ReportReason.other ||
      _isAboutCall ||
      _private != null && _excerpt.isEmpty;

  /// Null while something is missing.
  Future<void> Function()? get _send {
    if (_isBusy ||
        _reason == null ||
        _readers == null ||
        _isTooLong ||
        _needsWords && _words.text.trim().isEmpty) {
      return null;
    }
    return () async {
      setState(() {
        _isBusy = true;
        _problem = null;
      });
      final reason = _reason!;
      try {
        final sent = await widget.session.api.reports.send(
          _serverId!,
          switch (widget.subject) {
            ReportedMessage(:final message) => NewReport.message(message.id),
            ReportedFile(:final file) => NewReport.file(file.id),
            ReportedPerson(:final userId, :final call) => NewReport.person(
              userId,
              channelId: _isAboutCall ? call!.id : null,
            ),
            ReportedPrivate(:final userId) => NewReport.privateMessages(
              userId,
              excerpt: _excerpt,
            ),
          },
          reason: reason,
          words: _words.text.trim(),
        );
        if (mounted) Navigator.pop(context, (sent, reason));
      } on ApiException catch (error) {
        if (!mounted) return;
        setState(() {
          _isBusy = false;
          _problem = error.problem == ApiProblem.tooFast
              ? '${error.message} If it is urgent, contact whoever runs this '
                    'server. ${_contactText(context)}'
              : error.message;
        });
      }
    };
  }

  String _contactText(BuildContext context) =>
      hostContactText(_host ?? HostInfo.nothing, context);

  /// Whoever reports something may not have opened its spoilers.
  String _shown(String body) => withoutMomentMarks(
    widget.session.triesLater ? withoutSpoilers(body) : body,
  );

  bool _hides(String body) =>
      widget.session.triesLater && spoilersIn(body).isNotEmpty;

  Widget _about(BuildContext context) => switch (widget.subject) {
    ReportedMessage(:final message) => _Quote(
      title: '$_name, ${momentText(context, message.createdAt)}',
      text: message.body.isEmpty
          ? 'A message with files'
          : _shown(message.body),
      note: message.body.isEmpty
          ? _dontPass
          : _hides(message.body)
          ? 'They also read what is hidden as a spoiler.'
          : null,
    ),
    // Never the picture itself.
    ReportedFile(:final message, :final file) => _Quote(
      icon: mayBePicture(file)
          ? Icons.image_outlined
          : Icons.insert_drive_file_outlined,
      title:
          '${mayBePicture(file) ? 'A picture' : 'A file'} from $_name, '
          '${momentText(context, message.createdAt)}',
      text: null,
      note: _dontPass,
    ),
    ReportedPerson(:final call) =>
      call == null
          ? const Muted(
              'To report something they wrote, use the menu of that message.',
            )
          : CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _isAboutCall,
              title: Text('It was said in ${call.name}'),
              subtitle: const Text(
                'Nothing said in a call is recorded, so describe it below.',
              ),
              onChanged: (isOn) => setState(() => _isAboutCall = isOn!),
            ),
    ReportedPrivate() => _choice(context),
  };

  /// One line for each thing, so that none is missed.
  static Widget _advice(ReportReason reason) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      const Muted(
        'No message is sent for this reason, only what you describe.',
      ),
      for (final advice in [
        if (reason == ReportReason.intimateImage) ...[
          "Don't save, copy or forward the image. Doing so can be against "
              'the law, and spreads it further.',
          "Don't delete the conversation, because the authorities may need it.",
        ] else ...[
          "Don't delete the conversation, because the authorities may need it.",
          "Don't warn or confront the person. That can put the child at more "
              'risk.',
          'If a child is in danger right now, contact your local emergency '
              'number.',
        ],
        'Describe what happened below.',
      ])
        Text(advice, style: const TextStyle(fontSize: 15)),
    ],
  );

  /// What to send of the private messages, and to which server.
  Widget _choice(BuildContext context) {
    const from = Muted('From your private messages');
    if (_reason?.isForHost ?? false) return from;
    final older = _showsOlder
        ? 0
        : (_texts.length - _firstShown).clamp(0, _texts.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        from,
        if (_texts.isEmpty)
          Muted('This device has no text from $_name. Describe it below.')
        else ...[
          const SectionTitle('Choose what to send'),
          if (older > 0)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _showsOlder = true),
                child: const Text('Show older ones'),
              ),
            ),
          for (final text in _texts.skip(older))
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              visualDensity: VisualDensity.compact,
              value: _chosen.contains(text.id),
              title: Text(
                StreamerScope.safeText(context, _shown(text.body)),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('$_name, ${momentText(context, text.at)}'),
              onChanged: (isOn) => setState(
                () => isOn! ? _chosen.add(text.id) : _chosen.remove(text.id),
              ),
            ),
          if (_excerpt.any(_hides))
            const Muted('What is hidden as a spoiler is sent too.'),
          if (_isTooLong)
            const Problem('That is too much text for one report. Choose less.'),
        ],
      ],
    );
  }

  static const _firstShown = 8;

  static const _dontPass =
      "Not shown here. Don't save it or send it to anyone.";

  final _whatIsWrong = GlobalKey();

  void _choose(ReportReason? reason) {
    setState(() => _reason = reason);
    if (reason == null || !reason.isForHost) return;
    // The list of reasons goes, so the advice under it could end up out of sight.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_whatIsWrong.currentContext case final context?) {
        unawaited(Scrollable.ensureVisible(context));
      }
    });
  }

  Widget _reasons() {
    final chosen = _reason;
    if (chosen != null && chosen.isForHost) {
      return Row(
        spacing: 8,
        children: [
          Icon(Icons.radio_button_checked, color: context.palette.accent),
          Expanded(
            child: Text(chosen.title, style: const TextStyle(fontSize: 16)),
          ),
          OutlinedButton(
            onPressed: () => setState(() => _reason = null),
            child: const Text('Change', semanticsLabel: 'Change the reason'),
          ),
        ],
      );
    }
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return RadioGroup<ReportReason>(
      groupValue: chosen,
      onChanged: _choose,
      child: Column(
        children: [
          for (final reason in ReportReason.values)
            RadioListTile<ReportReason>(
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              // All of them fit in a small window that way.
              minTileHeight: isTouch ? null : 34,
              minVerticalPadding: 0,
              value: reason,
              title: Text(reason.title),
            ),
        ],
      ),
    );
  }

  /// Who reads it, which changes with the reason.
  Widget _whoReads(BuildContext context) {
    if (_isForHost) {
      return InfoBox(
        icon: Icons.shield_outlined,
        parts: [
          ('This goes only to ', false),
          ('whoever runs this server', true),
          (
            ', who will see that you sent it. Moderators and the owner '
                "don't see it in the app. ",
            false,
          ),
          if (_excerpt.isNotEmpty)
            (
              'They read ${_counted(_excerpt.length)} you chose, and that the '
                  "server can't check private messages. ",
              false,
            ),
          if (_isAboutOwner)
            (
              '$_name owns this server. On many servers, the owner also runs '
                  "it. If you think so, don't send this. ",
              false,
            ),
          ('It can take days until someone reads this.', true),
          ('\n${_contactText(context)}', false),
        ],
      );
    }
    final who = _readers == ReportReaders.above
        ? 'People who rank above $_name'
        : 'Moderators of ${_chosenServerName()}';
    if (_private case final private?) {
      final count = _excerpt.length;
      final what = [
        if (count > 0) '${_counted(count)} you chose',
        if (count == 0 || _words.text.trim().isNotEmpty) 'your words',
      ].join(' and ');
      final isGroup = private.chat.isGroup;
      // By name, so that nobody takes it for the one who is reported.
      final readers = _readers == ReportReaders.above
          ? 'the people who rank above $_name'
          : 'the moderators';
      return InfoBox(
        icon: Icons.people_outline,
        parts: [
          (
            '$who will read $what, and nothing else from this '
                '${isGroup ? 'group' : 'conversation'}. Because it is about '
                'private messages, ',
            false,
          ),
          (
            '$readers will know that it was ${isGroup ? 'one of you' : 'you'}.',
            true,
          ),
          (' $_name is not told.', false),
          if (count > 0)
            (
              "\nThe server can't check private messages, so the report says "
                  'that.',
              false,
            ),
        ],
      );
    }
    return InfoBox(
      icon: Icons.people_outline,
      parts: [
        (
          '$who read this and your words. They don\'t see who sent it, and '
              '$_name is not told.',
          false,
        ),
      ],
    );
  }

  String _chosenServerName() => _private == null
      ? _serverName
      : _servers.firstWhere((server) => server.id == _serverId).name;

  static String _counted(int count) =>
      count == 1 ? 'the message' : 'the $count messages';

  /// Whether no server can take the report, because they share none.
  bool get _hasNoServer => _private != null && _servers.isEmpty;

  /// What helps without a report.
  Widget _instead(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Note(
          text:
              'You and $_name are on no server together, so nobody can take a '
              'report. You can contact whoever runs this server yourself.',
        ),
        if (_host case final host?) HostPanel(info: host, isOnlyContact: true),
        if (_showsHelp) ...[
          ?_outsideHelp(ReportReason.harmToChild, widget.openLink),
          ?_outsideHelp(ReportReason.intimateImage, widget.openLink),
        ] else ...[
          const Text(
            'Is a child in danger, or was an intimate image shared?',
            style: TextStyle(fontSize: 16),
          ),
          OutlinedButton(
            onPressed: () => setState(() => _showsHelp = true),
            child: const Text('Where to get help'),
          ),
        ],
        ListenableBuilder(
          listenable: widget.session,
          builder: (context, _) =>
              widget.session.hasBlocked(widget.subject.userId)
              ? Muted('$_name is blocked.')
              : OutlinedButton.icon(
                  icon: const Icon(Icons.block),
                  label: Text('Block $_name'),
                  onPressed: () => unawaited(
                    showBlock(context, widget.session, _private!.person),
                  ),
                ),
        ),
      ],
    ),
  );

  Widget _form(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _about(context),
        Column(
          key: _whatIsWrong,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            const Text('What is wrong?', style: TextStyle(fontSize: 14)),
            _reasons(),
          ],
        ),
        if (_private != null && (_reason?.isForHost ?? false))
          _advice(_reason!),
        ?_outsideHelp(_reason, widget.openLink),
        if (_private == null) ?_readersOrProblem(context),
        LabelledField(
          label: _needsWords
              ? 'What happened?'
              : "Anything to add? You don't have to",
          hint: 'What should they know?',
          controller: _words,
          lines: 2,
        ),
        if (_private != null && _servers.length > 1)
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _serverId,
            decoration: const InputDecoration(
              labelText: 'Which server should get this report?',
            ),
            items: [
              for (final server in _servers)
                DropdownMenuItem(
                  value: server.id,
                  child: Text(server.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _isBusy
                ? null
                : (id) {
                    _serverId = id;
                    unawaited(_load());
                  },
          ),
        // Right above the button, since this tells who sent it.
        if (_private != null) ?_readersOrProblem(context),
        if (_problem case final problem?) Problem(problem),
      ],
    ),
  );

  Widget? _readersOrProblem(BuildContext context) {
    if (_loadProblem case final problem?) {
      return Note(
        text: problem,
        action: OutlinedButton(
          onPressed: _load,
          child: const Text('Try again'),
        ),
      );
    }
    return _readers == null ? null : _whoReads(context);
  }

  /// The button to send comes after the text about who reads it and scrolls with it, so
  /// nobody sends a report without having passed that.
  @override
  Widget build(BuildContext context) {
    final title = switch (widget.subject) {
      ReportedMessage() => 'Report this message',
      ReportedFile() => 'Report this file',
      ReportedPerson() => 'Report $_name',
      ReportedPrivate() => 'Report $_name',
    };
    final send = FilledButton(
      onPressed: _send,
      child: Text(switch (_excerpt.length) {
        0 => 'Send report',
        1 => 'Send report with 1 message',
        final count => 'Send report with $count messages',
      }),
    );
    final size = MediaQuery.sizeOf(context);
    // Asked for here, since a dialog hides it from what is in it.
    final isTyping = MediaQuery.viewInsetsOf(context).bottom > 0;
    final close = _isBusy ? null : () => Navigator.pop(context);
    // Stays open while it sends, or the person would never see the code of the report.
    return PopScope(
      canPop: !_isBusy,
      child: size.width < phoneWidth
          ? _phone(
              title,
              send,
              close,
              hasCall: CallPlaces.maybeOf(context) != null,
              isTyping: isTyping,
              isLow: size.height < 480,
            )
          : _desktop(title, send, close),
    );
  }

  Widget _phone(
    String title,
    Widget send,
    VoidCallback? close, {
    required bool hasCall,
    required bool isTyping,
    required bool isLow,
  }) => Dialog.fullscreen(
    child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
            child: Row(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: close,
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (box.maxHeight - 32).clamp(0, double.infinity),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: _hasNoServer
                        ? [_instead(context)]
                        : [_form(context), send],
                  ),
                ),
              ),
            ),
          ),
          if (hasCall) CallBarBelow(isTyping: isTyping, isLow: isLow),
        ],
      ),
    ),
  );

  Widget _desktop(String title, Widget send, VoidCallback? close) =>
      AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 24,
              children: [
                _hasNoServer ? _instead(context) : _form(context),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: close,
                      child: Text(_hasNoServer ? 'Close' : 'Cancel'),
                    ),
                    if (!_hasNoServer) send,
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}

/// How to reach whoever runs the server, in one line.
String hostContactText(HostInfo host, BuildContext context) {
  final parts = [
    ?host.name,
    if (host.contact case final contact?)
      StreamerScope.hidesDetails(context)
          ? 'contact hidden by streamer mode'
          : contact,
  ];
  return parts.isEmpty
      ? "This server doesn't say who runs it."
      : parts.join(', ');
}

/// What is reported, as the person sees it before sending.
class _Quote extends StatelessWidget {
  const _Quote({required this.title, required this.text, this.note, this.icon});

  final String title;
  final String? text;
  final String? note;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: palette.corners,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (icon case final icon?) Icon(icon, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                if (text case final text?)
                  Text(
                    StreamerScope.safeText(context, text),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16),
                  ),
                if (note case final note?) Muted(note),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Null for a reason that needs none.
Widget? _outsideHelp(ReportReason? reason, OpenLink openLink) =>
    switch (reason) {
      ReportReason.harmToChild => _OutsideHelp(
        title: 'Tell the police or a hotline too',
        text:
            "Don't wait for an answer here. If someone is in danger now, call "
            'your emergency number.',
        links: const [
          ('United States', 'report.cybertip.org'),
          ('Other countries', 'inhope.org'),
        ],
        openLink: openLink,
      ),
      ReportReason.intimateImage => _OutsideHelp(
        title: 'You can get help outside too',
        text:
            'The police can help. These services help to stop a picture from '
            'spreading, without you sending it to them.',
        links: const [
          ('For adults', 'stopncii.org'),
          ('From before someone was 18', 'takeitdown.ncmec.org'),
        ],
        openLink: openLink,
      ),
      _ => null,
    };

/// Where else to turn, above everything about the report itself.
class _OutsideHelp extends StatelessWidget {
  const _OutsideHelp({
    required this.title,
    required this.text,
    required this.links,
    required this.openLink,
  });

  final String title;
  final String text;

  /// For whom, and the address without `https://`.
  final List<(String, String)> links;
  final OpenLink openLink;

  Future<void> _open(BuildContext context, String host) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var isOpen = false;
    try {
      isOpen = await openLink(Uri.https(host));
    } on Exception {
      // The message below covers it.
    }
    if (!isOpen) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not open a browser for $host.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: palette.warning),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(Icons.warning_amber_rounded, color: palette.warning),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(text, style: const TextStyle(fontSize: 15)),
                  for (final (who, host) in links)
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        Text('$who:', style: const TextStyle(fontSize: 15)),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(0, 32),
                          ),
                          onPressed: () => unawaited(_open(context, host)),
                          child: Text(
                            host,
                            style: TextStyle(
                              fontSize: 15,
                              color: palette.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet box with something to know before going on.
class InfoBox extends StatelessWidget {
  const InfoBox({super.key, required this.icon, required this.parts});

  final IconData icon;

  /// Each with whether it stands out.
  final List<(String, bool)> parts;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(icon, size: 20, color: palette.muted),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    for (final (text, isBold) in parts)
                      TextSpan(
                        text: text,
                        style: isBold
                            ? const TextStyle(fontWeight: FontWeight.bold)
                            : null,
                      ),
                  ],
                ),
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SentWindow extends StatelessWidget {
  const _SentWindow({
    required this.session,
    required this.sent,
    required this.reason,
    required this.openLink,
    required this.subject,
  });

  final Session session;
  final SentReport sent;
  final ReportReason reason;
  final ReportSubject subject;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final choices = session.whisperChoices;
      final userId = subject.userId;
      final name = _nameOf(session, subject);
      final person = switch (subject) {
        ReportedPrivate(:final person) => person,
        _ => null,
      };
      final isBlocked = choices?.blocked.contains(userId) ?? false;
      return AlertDialog(
        title: Text(sent.isNew ? 'Report sent' : 'You already reported this'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Text(
                sent.isNew
                    ? 'It hides nothing by itself. You can follow it in the '
                          'settings, on the page "Account" under "Reports you '
                          'sent". Its code is ${sent.code}.'
                    : '${sent.progress.text} Its code is ${sent.code}.',
                style: const TextStyle(fontSize: 16),
              ),
              ?_outsideHelp(reason, openLink),
              if (isBlocked)
                Muted(
                  person == null
                      ? 'Pokes and whispers from $name are blocked.'
                      : '$name is blocked.',
                )
              else if (choices != null)
                OutlinedButton.icon(
                  icon: const Icon(Icons.block),
                  label: Text(
                    person == null
                        ? 'Block pokes and whispers from $name'
                        : 'Block $name',
                  ),
                  onPressed: () => unawaited(
                    person == null
                        ? keepWhisperChoice(
                            context,
                            () => session.setWhispersBlocked(
                              userId,
                              blocked: true,
                            ),
                          )
                        : showBlock(context, session, person),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      );
    },
  );
}
