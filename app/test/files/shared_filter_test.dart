import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/files/shared_filter.dart';
import 'package:null9/message_body/markup.dart';

void main() {
  SharedFile file(String name) => SharedFile(id: name, name: name, size: 5);

  test('tells kinds apart by the name alone, as the server does', () {
    for (final (name, kind) in [
      ('a.PNG', SharedKind.pictures),
      ('a.jpeg', SharedKind.pictures),
      ('png', SharedKind.files),
      ('a.png.zip', SharedKind.files),
      ('voice-message-0m07s.ogg', SharedKind.voiceMessages),
      ('my-voice-message-0m07s.ogg', SharedKind.files),
      ('voice-message-0m77s.ogg', SharedKind.files),
    ]) {
      expect(kindOf(file(name)), kind, reason: name);
    }
  });

  test('finds what passes in a new message', () {
    final message = Message(
      id: 'm1',
      channelId: 'c1',
      seq: 1,
      authorId: 'tess',
      authorName: 'Tess',
      body: 'see https://a.example/route',
      nonce: 'n',
      createdAt: DateTime(2026),
      files: [file('Route.png'), file('notes.pdf')],
    );
    void passes(SharedFilter filter, Set<String>? files, {bool links = false}) {
      final entry = filter.entryOf(message);
      expect(entry?.fileIds, files);
      expect(entry?.hasLinks ?? false, links);
    }

    passes(const SharedFilter(), {'Route.png', 'notes.pdf'}, links: true);
    passes(const SharedFilter(kind: SharedKind.pictures), {'Route.png'});
    passes(const SharedFilter(kind: SharedKind.links), {}, links: true);
    passes(const SharedFilter(kind: SharedKind.voiceMessages), null);
    passes(const SharedFilter(authorId: 'mako'), null);
    passes(const SharedFilter(name: 'ROUTE'), {'Route.png'}, links: true);
  });

  test('leaves out what was cleared', () {
    final message = Message(
      id: 'm1',
      channelId: 'c1',
      seq: 1,
      authorId: 'tess',
      authorName: 'Tess',
      body: '',
      nonce: 'n',
      createdAt: DateTime(2026),
      files: const [
        SharedFile(id: 'f1', name: 'a.zip', size: 5, isCleared: true),
        SharedFile(id: 'f2', name: 'b.zip', size: 5),
      ],
    );
    expect(const SharedFilter().entryOf(message)?.fileIds, {'f2'});
  });

  test('finds the links of a message, and none in code', () {
    final links = linksIn(
      parseMessage(
        'https://a.example and [**the** plan](https://b.example/x)\n'
        '> - https://a.example\n\n'
        '`https://c.example`\n```\nhttps://d.example\n```',
      ),
    );
    expect(
      [for (final one in links) (one.text, '${one.link.uri}')],
      [
        ('https://a.example', 'https://a.example'),
        ('the plan', 'https://b.example/x'),
        ('https://a.example', 'https://a.example'),
      ],
    );
    expect(
      [for (final one in links) one.link.showsAddress],
      [true, false, true],
    );
  });

  test('says which links a spoiler hides', () {
    const text =
        '||https://a.example|| [b||c||](https://b.example) https://d.example';
    List<bool> hidden({required bool hasSpoilers}) => [
      for (final one in linksIn(parseMessage(text, hasSpoilers: hasSpoilers)))
        one.isHidden,
    ];
    expect(hidden(hasSpoilers: true), [true, true, false]);
    expect(hidden(hasSpoilers: false), everyElement(isFalse));
  });
}
