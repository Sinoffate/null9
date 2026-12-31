import '../message_body/markup.dart';

/// The most links of one message that get a preview.
const maxPreviews = 3;

/// The links in [body] that can have a preview, in their order: no address in code or in a
/// spoiler, and each page once.
List<MessageLink> previewLinks(String body) {
  final hidden = [for (final part in _spoiler.allMatches(body)) part[0]!];
  final pages = <Uri>{};
  final links = <MessageLink>[];
  for (final link in _linksIn(parseMessage(body))) {
    final address = '${link.uri}';
    // The server finds the link of a preview in the text by its letters.
    if (body.contains(address) &&
        !hidden.any((part) => part.contains(address)) &&
        pages.add(link.uri.removeFragment())) {
      links.add(link);
    }
    if (links.length == maxPreviews) break;
  }
  return links;
}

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
