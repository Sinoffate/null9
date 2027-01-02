import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/link_previews/preview_cards.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/screens/message_tile.dart';

import '../permissions/open_app.dart';
import '../profiles/drawings.dart';

const _link = 'https://maps.example/peaks';
const _peaks = LinkPreview(
  id: 'p1',
  url: _link,
  title: 'Snow peaks',
  description: 'a map for 24 players',
  picture: (width: 420, height: 200),
);
const _found = FoundPreview(title: 'Snow peaks');

Finder get card => find.bySemanticsLabel(RegExp('^Preview from'));
final cross = find.byTooltip('Remove this preview for everyone');

void main() {
  late OpenApp opened;
  late List<Uri> looked;
  var seq = 2000;

  setUp(() {
    looked = [];
    opened = OpenApp()
      ..findPreview = (link) async {
        looked.add(link);
        return _found;
      };
    opened.api.serverList = [serverWith(hasLinkPreviews: true)];
    opened.api.linkPictures['p1'] = writeBackdrop(
      Uint8List.fromList([
        for (var i = 0; i < 420 * 200; i++) ...[90, 140, 200, 255],
      ]),
      420,
      200,
      bits: 0,
    );
    opened.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  Message post({
    String body = 'Try $_link',
    String by = 'tess',
    List<LinkPreview> previews = const [_peaks],
  }) => opened.api.post('netcode', body, by: by, previews: previews);

  Message withPreviews(Message message, List<LinkPreview> previews) => Message(
    id: message.id,
    channelId: message.channelId,
    seq: message.seq,
    authorId: message.authorId,
    authorName: message.authorName,
    body: message.body,
    nonce: message.nonce,
    createdAt: message.createdAt,
    previews: previews,
  );

  Future<void> send(WidgetTester tester, String text) async {
    await opened.session.timeline!.send(text);
    await tester.pumpAndSettle();
  }

  group('a card', () {
    testDesktop('shows site, title, text and picture', (tester) async {
      post();
      await opened.open(tester);
      await letPicturesLoad(tester);
      expect(find.text('maps.example'), findsOneWidget);
      expect(find.text('Snow peaks'), findsOneWidget);
      expect(find.text('a map for 24 players'), findsOneWidget);
      expect(
        tester.getSemantics(card).label,
        'Preview from maps.example: Snow peaks, a map for 24 players',
      );
      final picture = find.descendant(
        of: find.byType(PreviewCards),
        matching: find.byType(RawImage),
      );
      expect(tester.widget<RawImage>(picture).image, isNotNull);
      final size = tester.getSize(picture);
      expect(size.width, 416);
      expect(size.height, closeTo(416 * 200 / 420, 1));
    });

    testDesktop('comes in without moving the picture later', (tester) async {
      post();
      await opened.open(tester);
      final before = tester.getSize(find.byType(PreviewCards));
      await letPicturesLoad(tester);
      expect(tester.getSize(find.byType(PreviewCards)), before);
    });

    testDesktop('is only there for a link in the text', (tester) async {
      post(body: 'Try https://other.example');
      post(body: '`$_link`');
      await opened.open(tester);
      expect(card, findsNothing);
    });

    testDesktop('names the site of the link, whatever the page says', (
      tester,
    ) async {
      post(
        body: '[my bank]($_link)',
        previews: const [
          LinkPreview(id: 'p2', url: _link, title: 'bank.example **sign in**'),
        ],
      );
      await opened.open(tester);
      expect(
        tester.getSemantics(card).label,
        'Preview from maps.example: bank.example **sign in**',
      );
      // The same question as the link in the text.
      await tapOn(tester, find.text('bank.example **sign in**'));
      expect(find.text('Open maps.example?'), findsOneWidget);
    });

    testDesktop('waits with the picture if pictures do not load', (
      tester,
    ) async {
      opened.settings.setChoice('pictures.load', false);
      post();
      await opened.open(tester);
      await letPicturesLoad(tester);
      expect(opened.api.log, isNot(contains('link picture p1')));
      await tapOn(tester, find.text('Show the picture'));
      await letPicturesLoad(tester);
      expect(opened.api.log, contains('link picture p1'));
    });

    testDesktop('stays whole without its picture', (tester) async {
      opened.api.linkPictures['p1'] = stillPicture;
      post();
      await opened.open(tester);
      await letPicturesLoad(tester);
      expect(tester.takeException(), isNull);
      expect(card, findsOneWidget);
    });

    testDesktop('hides with an invite in streamer mode', (tester) async {
      const invite = 'https://voice.example.org/peaks';
      post(
        body: invite,
        previews: const [LinkPreview(id: 'p3', url: invite, title: 'Ours')],
      );
      await opened.open(tester);
      expect(card, findsOneWidget);
      opened.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        shares: [
          CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);
    });

    testWidgets('fits on a phone, as wide as the messages', (tester) async {
      post(by: 'ann');
      await opened.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      await letPicturesLoad(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(card).width, greaterThan(250));
      expect(
        tester
            .getSize(find.widgetWithIcon(IconButton, Icons.close))
            .shortestSide,
        greaterThanOrEqualTo(48),
      );
    });
  });

  testWidgets('a card shows all of a long address on a small phone', (
    tester,
  ) async {
    const site =
        'accounts.bank.example.with.a.very.long.name.that.goes.on.evil.example';
    const link = 'https://$site/x';
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    post(
      by: 'ann',
      body: link,
      previews: const [LinkPreview(id: 'p4', url: link, title: 'Sign in')],
    );
    await opened.open(tester, size: const Size(360, 740));
    await tapOn(tester, find.text('netcode'));
    expect(tester.takeException(), isNull);
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(site), matching: find.byType(RichText)),
    );
    expect(text.didExceedMaxLines, isFalse);
    expect(text.size.height, greaterThan(60));
    // Beside the cross, and not below it.
    expect(
      tester.getRect(find.text(site)).overlaps(tester.getRect(cross)),
      isFalse,
    );
  });

  testDesktop('a card finds a link that is typed with capitals', (
    tester,
  ) async {
    const typed = 'https://Maps.example/größe';
    post(
      body: 'Try $typed',
      previews: const [LinkPreview(id: 'p5', url: typed, title: 'Peaks')],
    );
    await opened.open(tester);
    expect(card, findsOneWidget);
    await send(tester, 'See $typed');
    expect(opened.api.addedPreviews.single.$2, typed);
  });

  group('a card that arrives', () {
    late Message newest;

    Future<void> arrive(WidgetTester tester) async {
      opened.live.event(
        'message_updated',
        ++seq,
        message: withPreviews(newest, const [_peaks]),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      for (var i = 0; i < 40; i++) {
        post(body: 'Line $i', previews: const []);
      }
      newest = post(previews: const []);
    });

    testDesktop('stays in view for whoever looks at the newest message', (
      tester,
    ) async {
      await opened.open(tester);
      final bottom = tester.getBottomLeft(find.byType(MessageTile).first).dy;
      await arrive(tester);
      expect(find.text('maps.example').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byType(MessageTile).first).dy,
        moreOrLessEquals(bottom, epsilon: 1),
      );
    });

    for (final distance in [150.0, 1000.0]) {
      testDesktop('moves nothing for whoever reads $distance further up', (
        tester,
      ) async {
        await opened.open(tester);
        await tester.drag(find.text('Line 38'), Offset(0, distance));
        await tester.pumpAndSettle();
        final lines = find.textContaining(RegExp(r'^Line \d+$')).hitTestable();
        final seen = tester.widgetList<RichText>(
          find.descendant(of: lines, matching: find.byType(RichText)),
        );
        final line = find.text(seen.elementAt(2).text.toPlainText());
        final before = tester.getTopLeft(line);
        await arrive(tester);
        expect(tester.getTopLeft(line), before);
        // It did arrive. The list learns only on the way how tall it is.
        for (var i = 0; i < 2; i++) {
          await tester.dragFrom(before, const Offset(0, -5000));
          await tester.pumpAndSettle();
        }
        expect(find.text('maps.example').hitTestable(), findsOneWidget);
      });
    }
  });

  group('taking one away', () {
    testDesktop('works for the author and for whoever may delete', (
      tester,
    ) async {
      final message = post();
      await opened.open(tester);
      await tapOn(tester, cross);
      await tapOn(tester, find.text('Cancel'));
      expect(opened.api.log.where((it) => it.startsWith('remove')), isEmpty);
      await tapOn(tester, cross);
      await tapOn(tester, find.text('Remove'));
      expect(opened.api.log, contains('remove preview p1 of ${message.id}'));
      opened.live.event(
        'message_updated',
        ++seq,
        message: withPreviews(message, const []),
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);
    });

    testDesktop('is not offered to others', (tester) async {
      opened.api.serverList = [
        serverWith(
          held: {'view_channel', 'send_messages'},
          hasLinkPreviews: true,
        ),
      ];
      post();
      post(by: 'ann', body: 'Mine: $_link');
      await opened.open(tester);
      expect(card, findsNWidgets(2));
      expect(cross, findsOneWidget);
    });

    testDesktop('says when it did not work', (tester) async {
      post();
      await opened.open(tester);
      opened.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, cross);
      await tapOn(tester, find.text('Remove'));
      expect(find.text('No answer.'), findsOneWidget);
      expect(card, findsOneWidget);
    });
  });

  group('sending', () {
    testDesktop('looks at each page once and adds what it says', (
      tester,
    ) async {
      await opened.open(tester);
      await send(tester, 'See $_link and `https://code.example`');
      expect(looked, [Uri.parse(_link)]);
      final (id, url, preview) = opened.api.addedPreviews.single;
      expect(id, opened.api.posted.last.id);
      expect((url, preview.title), (_link, 'Snow peaks'));
    });

    for (final (why, turnOff) in <(String, void Function(OpenApp))>[
      ('the person', (it) => it.settings.showsLinkPreviews = false),
      ('the switch for 0.5.0', (it) => it.settings.triesNext = false),
      (
        'the host',
        (it) => it.api.serverList = [serverWith(hasLinkPreviews: false)],
      ),
      ('an older server', (it) => it.api.serverList = [serverWith()]),
    ]) {
      testDesktop('$why can turn it off, also for those there are', (
        tester,
      ) async {
        turnOff(opened);
        post();
        await opened.open(tester);
        expect(card, findsNothing);
        await send(tester, 'See $_link');
        expect(opened.api.log, contains('send See $_link'));
        expect(looked, isEmpty);
        expect(opened.api.addedPreviews, isEmpty);
      });
    }

    testDesktop('adds nothing that comes after it was turned off', (
      tester,
    ) async {
      final page = Completer<FoundPreview?>();
      opened.findPreview = (_) => page.future;
      await opened.open(tester);
      await send(tester, 'See $_link');
      opened.settings.showsLinkPreviews = false;
      page.complete(_found);
      await tester.pumpAndSettle();
      expect(opened.api.addedPreviews, isEmpty);
    });

    testDesktop('reading or editing never looks at a page', (tester) async {
      final message = post(by: 'ann', body: 'Mine', previews: const []);
      await opened.open(tester);
      await opened.api.edit(message.id, 'Now $_link');
      opened.live.event(
        'message_created',
        ++seq,
        message: post(body: 'New: $_link', previews: const []),
      );
      await tester.pumpAndSettle();
      expect(looked, isEmpty);
    });

    testDesktop('a link stays alone if there is nothing to show', (
      tester,
    ) async {
      opened.findPreview = (_) async => null;
      await opened.open(tester);
      await send(tester, 'See $_link');
      expect(opened.api.addedPreviews, isEmpty);
      expect(card, findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  testDesktop('the settings for the look say who learns what', (tester) async {
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Look').first);
    final row = find.text('Show previews of links');
    await findOnLook(tester, row);
    expect(find.textContaining('sees your internet address'), findsOneWidget);
    await tapOn(tester, row);
    expect(opened.settings.showsLinkPreviews, isFalse);
  });
}
