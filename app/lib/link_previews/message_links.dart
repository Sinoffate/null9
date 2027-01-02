import '../message_body/markup.dart';
import '../message_body/web_link.dart';

/// The most links of one message that get a preview.
const maxPreviews = 3;

/// A link, and its address the way that the author typed it. The server only knows that one.
typedef TypedLink = ({MessageLink link, String typed});

/// The links in [body] that can have a preview, in their order: no address in code or in a
/// spoiler, and each page once.
List<TypedLink> previewLinks(String body) {
  final hidden = [for (final part in _spoiler.allMatches(body)) part[0]!];
  final pages = <Uri>{};
  final links = <TypedLink>[];
  final addresses = _addresses(body);
  for (final link in _linksIn(parseMessage(body))) {
    final typed = addresses[link.uri];
    if (typed != null &&
        !hidden.any((part) => part.contains(typed)) &&
        pages.add(link.uri.removeFragment())) {
      links.add((link: link, typed: typed));
    }
    if (links.length == maxPreviews) break;
  }
  return links;
}

/// Where each address in [body] leads, and how it is written there. A name in capitals or a
/// letter like ä looks different in a [Uri].
Map<Uri, String> _addresses(String body) {
  final found = <Uri, String>{};
  for (final match in _address.allMatches(body)) {
    var typed = match[0]!;
    // A label ends with a bracket, and a sentence with a full stop. A few, so that a long
    // row of them takes no time.
    for (var tries = 0; tries < 8; tries++) {
      final uri = parseWebLink(typed);
      if (uri != null) found.putIfAbsent(uri, () => typed);
      final end = typed.lastIndexOf(_end);
      if (end < 0 || end < typed.length - 1) break;
      typed = typed.substring(0, end);
    }
    // More may stand right behind a link with a label.
    final label = typed.indexOf(')');
    if (label > 0) {
      final uri = parseWebLink(typed.substring(0, label));
      if (uri != null) {
        found.putIfAbsent(uri, () => typed.substring(0, label));
      }
    }
  }
  return found;
}

final _address = RegExp(
  r'https?://[^\s<>"`“”‘’«»、。，！？；：（）「」『』【】《》]+',
  caseSensitive: false,
);
final _end = RegExp(r"""[).,:;!?*_~'\]]""");

/// Text that its author wants people to see only if they ask.
final _spoiler = RegExp(r'\|\|.+?\|\|', dotAll: true);

Iterable<MessageLink> _linksIn(List<MessageBlock> blocks) sync* {
  for (final block in blocks) {
    switch (block) {
      case ParagraphBlock(:final runs):
        for (final run in runs) {
          if (run.link case final link?) yield link;
        }
      case CodeBlock():
        break;
      case QuoteBlock(:final blocks):
        yield* _linksIn(blocks);
      case ListBlock(:final items):
        for (final item in items) {
          yield* _linksIn(item.blocks);
        }
    }
  }
}
