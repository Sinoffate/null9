import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../message_body/markup.dart';
import '../message_body/message_body.dart';
import '../permissions/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'link_picture.dart';

/// The previews of the links in a message, below its text.
class PreviewCards extends StatelessWidget {
  const PreviewCards({
    super.key,
    required this.session,
    required this.message,
    required this.mayRemove,
    this.openLink = openInBrowser,
  });

  final Session session;
  final Message message;
  final bool mayRemove;
  final OpenLink openLink;

  /// Asks, because it can't be undone and stands where a thumb may land by mistake.
  Future<void> _remove(BuildContext context, LinkPreview preview) => askFirst(
    context,
    session,
    title: 'Remove this preview?',
    text: 'It goes away for everyone and does not come back. The link stays.',
    action: 'Remove',
    // The live update takes it off the screen.
    onAction: () => session.api.removeLinkPreview(message.id, preview.id),
  );

  @override
  Widget build(BuildContext context) {
    // An invite that streamer mode hides in the text must not show here.
    final text = StreamerScope.safeText(context, message.body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        for (final (link, preview) in session.linkPreviewsOf(message))
          if (text.contains(preview.url))
            _Card(
              key: ValueKey(preview.id),
              api: session.api,
              link: link,
              preview: preview,
              onOpen: () => unawaited(openMessageLink(context, link, openLink)),
              onRemove: mayRemove
                  ? () => unawaited(_remove(context, preview))
                  : null,
            ),
      ],
    );
  }
}

class _Card extends StatefulWidget {
  const _Card({
    super.key,
    required this.api,
    required this.link,
    required this.preview,
    required this.onOpen,
    required this.onRemove,
  });

  final Null9Api api;
  final MessageLink link;
  final LinkPreview preview;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  /// Whether the person asked for the picture.
  bool _isAsked = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final _Card(:link, :preview, :onRemove) = widget;
    // From the link and never from the page, which could name any site.
    final site = link.uri.authority;
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    final title = StreamerScope.safeText(context, preview.title);
    final description = StreamerScope.safeText(context, preview.description);
    final about = [title, if (description.isNotEmpty) description].join(', ');
    final loads = _isAsked || FileSettings.loadsPictures(context);
    final size = preview.picture;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Padding(
          // Room for the cross.
          padding: EdgeInsets.only(right: onRemove == null ? 0 : 36),
          child: Text(
            // All of it: what is cut off could be where the link really leads.
            site,
            style: TextStyle(fontSize: 13, color: palette.muted),
          ),
        ),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        if (description.isNotEmpty)
          Text(
            description,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
      ],
    );
    final picture = size == null || !loads
        ? null
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: size.width.toDouble()),
              // Its place is there before the picture, so nothing moves.
              child: AspectRatio(
                aspectRatio: size.width / size.height,
                child: Image(
                  image: LinkPicture(widget.api, preview.id),
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => const SizedBox.expand(),
                ),
              ),
            ),
          );
    return SizedBox(
      width: isTouch ? double.infinity : maxLinkPictureWidth.toDouble(),
      // Nobody wants to copy it with the message.
      child: SelectionContainer.disabled(
        child: Material(
          color: palette.panel,
          borderRadius: palette.corners,
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(color: palette.muted, width: 4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MergeSemantics(
                      child: Semantics(
                        link: true,
                        label: 'Preview from $site: $about',
                        child: InkWell(
                          onTap: widget.onOpen,
                          child: ExcludeSemantics(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: words,
                                ),
                                ?picture,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (size != null && !loads)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => setState(() => _isAsked = true),
                            child: const Text('Show the picture'),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (onRemove != null)
                Positioned(
                  top: 2,
                  right: 2,
                  child: IconButton(
                    tooltip: 'Remove this preview for everyone',
                    iconSize: 18,
                    color: palette.muted,
                    style: isTouch
                        ? null
                        : IconButton.styleFrom(
                            minimumSize: const Size.square(32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                          ),
                    icon: const Icon(Icons.close),
                    onPressed: onRemove,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
