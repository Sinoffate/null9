import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_list.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'direct_words.dart';

/// The files of a conversation that are on this device, the newest first.
class ChatFiles extends StatefulWidget {
  const ChatFiles({
    super.key,
    required this.session,
    required this.chat,
    required this.onMessage,
  });

  final Session session;
  final DirectChat chat;

  /// Shows the message with an id.
  final void Function(String id) onMessage;

  @override
  State<ChatFiles> createState() => _ChatFilesState();
}

class _ChatFilesState extends State<ChatFiles> {
  /// Null until the first ones were read.
  List<DirectMessage>? _messages;
  bool _hasOlder = true;
  bool _hasFailed = false;
  bool _isReading = false;

  /// Something changed while it was reading.
  bool _isStale = false;

  /// A conversation changes many times a second while a file goes out.
  Timer? _wait;

  DirectChat get _chat => widget.chat;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_refresh);
    unawaited(_read());
  }

  @override
  void dispose() {
    _wait?.cancel();
    _chat.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (_wait?.isActive ?? false) return;
    _wait = Timer(
      const Duration(milliseconds: 300),
      () => _isReading ? _isStale = true : unawaited(_read()),
    );
  }

  /// Reads what is shown again, because a message can come or go, or one page [further].
  Future<void> _read({bool further = false}) async {
    if (_isReading) return;
    _isReading = true;
    final shown = _messages ?? const [];
    final read = [if (further) ...shown];
    var hasOlder = true;
    try {
      do {
        final page = await _chat.messagesWithFiles(
          before: read.lastOrNull?.number,
        );
        read.addAll(page);
        hasOlder = page.isNotEmpty;
      } while (!further && hasOlder && read.length < shown.length);
      if (!mounted) return;
      setState(() {
        _messages = read;
        _hasOlder = hasOlder;
        _hasFailed = false;
      });
    } on Object catch (error) {
      // What went wrong may name a file, so only its kind is told.
      debugPrint('Files were not listed: ${error.runtimeType}');
      if (mounted) setState(() => _hasFailed = true);
    } finally {
      _isReading = false;
      if (_isStale && mounted) {
        _isStale = false;
        unawaited(_read());
      }
    }
  }

  Widget _file(BuildContext context, DirectMessage message) {
    final session = widget.session;
    final name = message.authorId == session.account.id
        ? 'You'
        : session.nameInChat(_chat, message.authorId);
    final at = message.at.toLocal();
    final day = dayInWords(at, withYear: at.year != DateTime.now().year);
    return Padding(
      key: ValueKey(message.id),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Tooltip(
            message: 'Show the message',
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: context.palette.muted,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                textStyle: TextStyle(
                  fontFamily: context.palette.buttonFont,
                  fontSize: 14,
                ),
              ),
              onPressed: () => widget.onMessage(message.id),
              child: Text('$name, $day'),
            ),
          ),
          if (session.direct case final direct?)
            FileList(
              api: direct,
              files: message.files,
              author: name,
              words: wordsIn(
                message,
                isOwn: message.authorId == session.account.id,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      fontSize: 14,
      height: 1.45,
      color: context.palette.muted,
    );
    final shown = [
      for (final message in _messages ?? const <DirectMessage>[])
        if (!widget.session.hasBlocked(message.authorId)) message,
    ];
    return ListView.builder(
      key: const ValueKey('chat-files'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: shown.length + 1,
      itemBuilder: (context, index) {
        if (index < shown.length) return _file(context, shown[index]);
        if (_hasFailed) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              const Problem('The files could not be read.'),
              OutlinedButton(
                onPressed: () => unawaited(_read()),
                child: const Text('Try again'),
              ),
            ],
          );
        }
        if (_messages != null && _hasOlder) {
          // The end is near, so that the next ones are there in time.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _hasOlder) unawaited(_read(further: true));
          });
        }
        if (_messages == null || _hasOlder) return const SizedBox(height: 1);
        return Text(
          shown.isEmpty
              ? 'No files here yet. Files that you send or get in this '
                    'conversation are listed here.'
              : 'These are the files that this device knows of. The server '
                    'does not have this list.',
          style: muted,
        );
      },
    );
  }
}
