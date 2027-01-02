import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/interfaces/front_page/headline.dart';

Json postJson([Json changes = const {}]) => {
  'app_id': 252490,
  'name': 'Rust',
  'title': 'January update',
  'link': 'https://store.steampowered.com/news/app/252490',
  ...changes,
};

Message messageWith(Object? news) => Message.fromJson({
  'id': 'm1',
  'channel_id': 'netcode',
  'seq': 5,
  'author_id': deletedAccountId,
  'author_name': 'Game news',
  'body': 'News about a game: https://store.steampowered.com/news/app/252490',
  'nonce': 'n',
  'created_at': '2026-12-31T14:02:00Z',
  'deleted': false,
  'reply_count': 0,
  'files': <Object>[],
  'game_news': ?news,
});

void main() {
  group('the link of a post', () {
    Uri? page(String link) => GamePost.fromJson(postJson({'link': link})).page;

    test('opens only on the two sites of Steam', () {
      for (final link in [
        'https://store.steampowered.com/news/app/252490',
        'https://store.steampowered.com/news/app/252490/view/1?l=english',
        'https://steamcommunity.com/games/252490/announcements/detail/1',
      ]) {
        expect('${page(link)}', link);
      }
    });

    test('opens nowhere else', () {
      for (final link in [
        'http://store.steampowered.com/news',
        'https://store.steampowered.com.example/news',
        'https://store.steampowered.com@example.org/news',
        'https://user@store.steampowered.com/news',
        'https://store.steampowered.com:8443/news',
        'https://sub.steamcommunity.com/news',
        'https://steamcommunity.com',
        r'https://steamcommunity.com\@example.org/',
        'https://steamcommunity.com/a b',
        'https://steamcommunity.com/a\nb',
        'https://steamcommunity.com/\u202Egnp',
        ' https://steamcommunity.com/news',
        'javascript:alert(1)',
        '//steamcommunity.com/news',
        '',
      ]) {
        expect(page(link), isNull, reason: link);
      }
    });
  });

  group('a message with news', () {
    test('says the game and the title', () {
      final message = messageWith(postJson());
      expect(message.news!.name, 'Rust');
      expect(message.words, 'Rust: January update');
      expect(messageWith(null).words, startsWith('News about a game:'));
    });

    test('keeps the news when someone answers', () {
      final reply = Message(
        id: 'm2',
        channelId: 'netcode',
        seq: 6,
        authorId: 'tess',
        authorName: 'Tess',
        body: 'Finally',
        nonce: 'n2',
        createdAt: DateTime(2027),
        threadRootId: 'm1',
      );
      final answered = messageWith(postJson()).withReply(reply);
      expect(answered.replyCount, 1);
      expect(answered.news!.title, 'January update');
    });

    test('has its title on one line and without hidden signs', () {
      final post = GamePost.fromJson(
        postJson({'title': 'Free\nskins \u202Etxt', 'name': '\u200E'}),
      );
      expect(post.title, 'Free skins txt');
      expect(post.name, 'A game');
    });

    test('is quoted as it is in a headline', () {
      final message = messageWith(
        postJson({'title': '**Free** <@0> :party: [a](https://b.example)'}),
      );
      expect(
        headlineOf(message, (_) => 'Tess'),
        'Rust: **Free** <@0> :party: [a](https://b.example)',
      );
    });
  });

  group('the address of a page on Steam', () {
    test('gives the number and the name', () {
      for (final (address, number, name) in [
        ('store.steampowered.com/app/1604030/V_Rising', 1604030, 'V Rising'),
        ('https://store.steampowered.com/app/252490/', 252490, ''),
        ('http://store.steampowered.com/app/252490', 252490, ''),
        (' HTTPS://Store.steampowered.com/app/10/A/?l=german#x ', 10, 'A'),
        ('store.steampowered.com/app/10/Pok%C3%A9_Man', 10, 'Poké Man'),
        ('store.steampowered.com/app/10/100%', 10, '100%'),
      ]) {
        expect(readSteamPage(address), (number: number, name: name));
      }
    });

    test('is nothing for any other address', () {
      for (final address in [
        '',
        'Rust',
        '252490',
        'https://www.example/app/252490',
        'https://store.steampowered.com/bundle/252490',
        'https://store.steampowered.com.example/app/1',
        'https://example.org/store.steampowered.com/app/1',
        'store.steampowered.com/app/0/None',
        'store.steampowered.com/app/2147483648/Large',
        'store.steampowered.com/app/12x',
      ]) {
        expect(readSteamPage(address), isNull, reason: address);
      }
    });

    test('gives a name that is no longer than the server takes', () {
      final page = readSteamPage('store.steampowered.com/app/10/${'é' * 90}');
      expect(page!.name.runes.length, 80);
    });
  });
}
