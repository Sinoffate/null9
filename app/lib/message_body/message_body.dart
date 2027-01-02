import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../files/line_link.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../times/moment_sign.dart';
import 'code_tokens.dart';
import 'markup.dart';
import 'message_colors.dart';
import 'message_copying.dart';
import 'spoiler_covers.dart';

typedef OpenLink = Future<bool> Function(Uri address);

/// Shows the text of a message with its formatting. The text is untrusted.
class MessageBody extends StatefulWidget {
  const MessageBody({
    super.key,
    required this.text,
    required this.mentionName,
    this.emoji,
    this.hasMoments = false,
    this.hasSpoilers = false,
    this.openLink = openInBrowser,
  });

  /// The message as the server stores it.
  final String text;

  /// The name to show for the person with this id.
  final String Function(String id) mentionName;

  /// The emoji of the server that the text can hold, by name. Null where there are none.
  final Map<String, ServerEmoji>? emoji;

  /// Whether times show in the time zone of this device.
  final bool hasMoments;

  /// Whether text between double bars stays covered until someone presses it.
  final bool hasSpoilers;

  final OpenLink openLink;

  @override
  State<MessageBody> createState() => _MessageBodyState();
}

Future<bool> openInBrowser(Uri address) =>
    launchUrl(address, mode: LaunchMode.externalApplication);

class _MessageBodyState extends State<MessageBody> {
  /// What is on screen, which can be less than the whole text, and what it was read with.
  String? _shown;
  Set<String>? _names;
  bool? _hadMoments;
  bool _hasLineLinks = false;
  bool? _hadSpoilers;
  final _open = OpenSpoilers();
  late List<MessageBlock> _blocks;
  late final _copying = MessageCopyDelegate(
    () => widget.text.replaceAllMapped(
      _mention,
      (match) => '@${widget.mentionName(match[1]!.toLowerCase())}',
    ),
  );

  static final _mention = RegExp('<@([0-9a-fA-F-]{36})>');

  @override
  void didUpdateWidget(MessageBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _parse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _parse();
  }

  void _parse() {
    final text = StreamerScope.safeText(context, widget.text);
    final names = widget.emoji?.keys.toSet();
    final MessageBody(:hasMoments, :hasSpoilers) = widget;
    final hasLineLinks = LineLinks.of(context) != null;
    if (text == _shown &&
        setEquals(names, _names) &&
        hasMoments == _hadMoments &&
        hasSpoilers == _hadSpoilers &&
        hasLineLinks == _hasLineLinks) {
      return;
    }
    _hadMoments = hasMoments;
    _hasLineLinks = hasLineLinks;
    _shown = text;
    _names = names;
    _hadSpoilers = hasSpoilers;
    _blocks = parseMessage(
      text,
      emoji: {...?names},
      hasLineLinks: hasLineLinks,
      hasMoments: hasMoments,
      hasSpoilers: hasSpoilers,
    );
  }

  @override
  void dispose() {
    _copying.dispose();
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = ListenableBuilder(
      listenable: _open,
      builder: (context, _) => _Blocks(
        _blocks,
        mentionName: widget.mentionName,
        emoji: widget.emoji ?? const {},
        open: _open,
        openLink: widget.openLink,
      ),
    );
    final isLarge = widget.emoji != null && isOnlyEmoji(_blocks);
    return DefaultTextStyle.merge(
      style: TextStyle(
        fontSize: isLarge ? 34 : 16,
        height: isLarge ? 1.3 : 1.5,
      ).merge(isLarge ? null : ReadingScope.messageStyle(context)),
      child: ReadingScope.styledInside(
        child: SelectionContainer.maybeOf(context) == null
            ? body
            : SelectionContainer(delegate: _copying, child: body),
      ),
    );
  }
}

class _Blocks extends StatelessWidget {
  const _Blocks(
    this.blocks, {
    required this.mentionName,
    required this.emoji,
    required this.open,
    required this.openLink,
  });

  final List<MessageBlock> blocks;
  final String Function(String id) mentionName;
  final Map<String, ServerEmoji> emoji;
  final OpenSpoilers open;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      for (final block in blocks)
        switch (block) {
          ParagraphBlock(:final runs) => _Paragraph(
            runs,
            mentionName: mentionName,
            emoji: emoji,
            open: open,
            openLink: openLink,
          ),
          CodeBlock(spoiler: null) => _Code(block),
          CodeBlock(:final spoiler!) => SpoilerBlock(
            isOpen: open.contains(spoiler),
            onToggle: () => open.toggle(spoiler),
            child: _Code(block),
          ),
          QuoteBlock(:final blocks) => _quote(context, blocks),
          ListBlock() => _list(block),
        },
    ],
  );

  _Blocks _inner(List<MessageBlock> blocks) => _Blocks(
    blocks,
    mentionName: mentionName,
    emoji: emoji,
    open: open,
    openLink: openLink,
  );

  Widget _quote(BuildContext context, List<MessageBlock> blocks) =>
      DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(color: MessageColors.of(context).line, width: 3),
          ),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 12),
          child: _inner(blocks),
        ),
      );

  Widget _list(ListBlock list) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      for (final ListItem(:number, :blocks) in list.items)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectionContainer.disabled(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 24),
                child: Text(number == null ? '•' : '$number '),
              ),
            ),
            Expanded(child: _inner(blocks)),
          ],
        ),
    ],
  );
}

class _Code extends StatelessWidget {
  _Code(this.block)
    : tokens = tokenizeCode(block.code, block.info.split(' ').first);

  final CodeBlock block;
  final List<CodeToken> tokens;

  @override
  Widget build(BuildContext context) {
    final colors = MessageColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.codeBackground,
        border: Border.all(color: colors.line),
        borderRadius: context.palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (block.info.isNotEmpty)
            SelectionContainer.disabled(
              child: Text(
                block.info,
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
            ),
          Text.rich(
            TextSpan(
              style: MessageColors.codeFont,
              children: [
                for (final (:text, :kind) in tokens)
                  TextSpan(
                    text: text,
                    style: TextStyle(color: colors.code(kind)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Paragraph extends StatefulWidget {
  const _Paragraph(
    this.runs, {
    required this.mentionName,
    required this.emoji,
    required this.open,
    required this.openLink,
  });

  final List<TextRun> runs;
  final String Function(String id) mentionName;
  final Map<String, ServerEmoji> emoji;
  final OpenSpoilers open;
  final OpenLink openLink;

  @override
  State<_Paragraph> createState() => _ParagraphState();
}

class _ParagraphState extends State<_Paragraph> {
  /// Those that can be pressed.
  final _links = <MessageLink, TapGestureRecognizer>{};
  int? _focused;

  bool _isCovered(TextRun run) => switch (run.spoiler) {
    final spoiler? => !widget.open.contains(spoiler),
    null => false,
  };

  @override
  void initState() {
    super.initState();
    _findLinks();
    widget.open.addListener(_onOpen);
  }

  @override
  void didUpdateWidget(_Paragraph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runs != widget.runs) _findLinks();
  }

  void _onOpen() {
    if (widget.runs.any((run) => run.spoiler != null)) setState(_findLinks);
  }

  @override
  void dispose() {
    widget.open.removeListener(_onOpen);
    _dropLinks();
    super.dispose();
  }

  void _findLinks() {
    _dropLinks();
    for (final run in widget.runs) {
      final link = run.link;
      if (link == null || _isCovered(run)) continue;
      _links.putIfAbsent(
        link,
        () => TapGestureRecognizer()..onTap = () => _open(link),
      );
    }
    if ((_focused ?? 0) >= _links.length) _focused = null;
  }

  void _dropLinks() {
    for (final recognizer in _links.values) {
      recognizer.dispose();
    }
    _links.clear();
  }

  Future<void> _open(MessageLink link) =>
      openMessageLink(context, link, widget.openLink);

  @override
  Widget build(BuildContext context) {
    final (spans, places) = _spans(MessageColors.of(context));
    final span = TextSpan(children: spans);
    final text = places.isEmpty
        ? Text.rich(span)
        : SpoilerText(text: span, places: places, onToggle: widget.open.toggle);
    if (_links.isEmpty) return text;

    // Links inside text can't take keyboard focus, so each one has an invisible
    // stand-in that can.
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: Stack(
        children: [
          text,
          for (final (index, link) in _links.keys.indexed)
            Positioned(
              left: 0,
              top: 0,
              child: FocusTraversalOrder(
                order: NumericFocusOrder(index.toDouble()),
                child: FocusableActionDetector(
                  includeFocusSemantics: false,
                  onShowFocusHighlight: (focused) => setState(() {
                    if (focused) {
                      _focused = index;
                    } else if (_focused == index) {
                      _focused = null;
                    }
                  }),
                  actions: {
                    ActivateIntent: CallbackAction<ActivateIntent>(
                      onInvoke: (_) => unawaited(_open(link)),
                    ),
                  },
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// What to draw, and where the spoilers are in it.
  (List<InlineSpan>, List<SpoilerPlace>) _spans(MessageColors colors) {
    final spans = <InlineSpan>[];
    final places = <SpoilerPlace>[];
    var length = 0;
    for (final (index, run) in widget.runs.indexed) {
      final start = length;
      for (final span in _spansOf(run, index, colors)) {
        spans.add(span);
        length += span.toPlainText(includeSemanticsLabels: false).length;
      }
      final spoiler = run.spoiler;
      if (spoiler == null || length == start) continue;
      final goesOn = places.lastOrNull?.spoiler == spoiler;
      places.add((
        spoiler: spoiler,
        range: TextRange(
          start: goesOn ? places.removeLast().range.start : start,
          end: length,
        ),
        isOpen: !_isCovered(run),
      ));
    }
    return (spans, places);
  }

  List<InlineSpan> _spansOf(TextRun run, int index, MessageColors colors) {
    final isCovered = _isCovered(run);
    WidgetSpan sign(Widget child) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: UnderCover(isCovered: isCovered, child: child),
    );
    if (run.emoji) {
      final name = run.text.substring(1, run.text.length - 1).toLowerCase();
      if (widget.emoji[name] case final emoji?) {
        final size = DefaultTextStyle.of(context).style.fontSize!;
        return [sign(EmojiPicture(emoji, size: size * 1.35, typed: run.text))];
      }
    }
    if (run.moment case final moment?) return [sign(MomentSign(moment))];

    final link = run.link;
    final focused = _focused == null ? null : _links.keys.elementAt(_focused!);
    final focusColor = link != null && link == focused
        ? colors.link.withValues(alpha: 0.3)
        : null;
    Color? readable(Color? color) => run.spoiler == null
        ? color
        : Palette.signOn(context.palette.openSpoiler, color ?? colors.text);
    final style = TextStyle(
      color: readable(
        link != null
            ? colors.link
            : run.mention
            ? colors.mention
            : null,
      ),
      fontWeight: run.bold || run.mention ? FontWeight.bold : null,
      fontStyle: run.italic ? FontStyle.italic : null,
      decoration: link == null ? null : TextDecoration.underline,
      backgroundColor: focusColor ?? (run.code ? colors.codeBackground : null),
    );

    TextSpan span(String text, TextStyle style) => isCovered
        ? TextSpan(
            text: text,
            // Not even selecting it makes it readable.
            style: style.merge(
              const TextStyle(
                color: Colors.transparent,
                backgroundColor: Colors.transparent,
                decoration: TextDecoration.none,
              ),
            ),
            semanticsLabel: '',
          )
        : TextSpan(
            text: text,
            style: style,
            recognizer: _links[link],
            mouseCursor: link == null ? null : SystemMouseCursors.click,
          );

    final text = run.mention ? '@${widget.mentionName(run.text)}' : run.text;
    final linkEnds =
        index + 1 == widget.runs.length || widget.runs[index + 1].link != link;
    return [
      span(
        link != null && link.showsAddress ? _leftToRight(text) : text,
        run.code ? style.merge(MessageColors.codeFont) : style,
      ),
      if (link != null && linkEnds && !link.showsAddress)
        span(
          ' (${_leftToRight(link.uri.authority)})',
          TextStyle(color: readable(colors.muted), backgroundColor: focusColor),
        ),
    ];
  }
}

/// Keeps an address in its own order when it stands in Arabic or Hebrew text.
String _leftToRight(String address) => '\u2066$address\u2069';

/// Opens [link], after a question if its text hides where it leads.
Future<void> openMessageLink(
  BuildContext context,
  MessageLink link,
  OpenLink openLink,
) async {
  if (LineLink.parse('${link.uri}') case final line?) {
    return context.getInheritedWidgetOfExactType<LineLinks>()?.open?.call(line);
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!link.showsAddress) {
    final open = await showDialog<bool>(
      context: context,
      builder: (_) => _OpenLinkDialog(link.uri),
    );
    if (open != true) return;
  }
  var opened = false;
  try {
    opened = await openLink(link.uri);
  } on Exception {
    // The message below covers it.
  }
  if (!opened) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('Could not open a browser.')),
    );
  }
}

class _OpenLinkDialog extends StatelessWidget {
  const _OpenLinkDialog(this.address);

  final Uri address;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Open ${address.authority}?'),
    content: Text('$address'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Open in browser'),
      ),
    ],
  );
}
