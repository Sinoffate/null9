import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart' show OpenLink, openInBrowser;
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'game_news.dart';

/// Stands for news of games, also in place of the picture of a person.
const newsIcon = Icons.newspaper_outlined;

/// Opens a page of Steam in the browser, or says that this did not work.
Future<void> openSteam(
  BuildContext context,
  Uri page, {
  OpenLink openLink = openInBrowser,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  bool isOpen;
  try {
    isOpen = await openLink(page);
  } on PlatformException {
    isOpen = false;
  }
  if (isOpen) return;
  messenger?.showSnackBar(
    SnackBar(content: Text('Could not open a browser. The address is $page')),
  );
}

/// What the server posted about a game. The frame around it tells a screen reader what the
/// text says.
class NewsPost extends StatelessWidget {
  const NewsPost(this.post, {super.key, this.openLink = openInBrowser});

  final GamePost post;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final page = post.page;
    return Container(
      padding: const EdgeInsetsDirectional.only(start: 14, top: 2, bottom: 2),
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: palette.line, width: 3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(StreamerScope.safeText(context, post.name), style: small),
                Text(
                  StreamerScope.safeText(context, post.title),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          if (page == null)
            Text(StreamerScope.safeText(context, post.link), style: small)
          else
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        unawaited(openSteam(context, page, openLink: openLink)),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Read it on Steam'),
                  ),
                  Text(page.host, style: small),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
