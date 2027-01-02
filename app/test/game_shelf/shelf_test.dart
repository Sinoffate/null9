import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/game_shelf/games_page.dart';
import 'package:null9/game_shelf/section_draft.dart';
import 'package:null9/game_shelf/section_editor.dart';
import 'package:null9/game_shelf/shelf.dart';
import 'package:null9/game_shelf/shelf_windows.dart';
import 'package:null9/game_shelf/shelves.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/message_body/spoiler_covers.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/screens/page_tab.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_shelf_api.dart';

// Made up, and nothing that a scan for secrets would stop at.
const address = ShelfField(ShelfFieldKind.address, 'factory.example:34197');
final password = ShelfField(ShelfFieldKind.password, ['oak', 'elm'].join(' '));

class _Picker implements FilePicker {
  _Picker(this.picked);

  final List<PickedFile> picked;

  @override
  Future<List<PickedFile>> pick() async => picked;
}

void main() {
  late OpenApp it;
  late FakeShelfApi shelf;
  late FakeGame factorio, valheim;
  late FakeSection join, mods;

  void serve({bool hasShelf = true}) => it.api.serverList = [
    serverWith(
      hasShelf: hasShelf,
      maxFileBytes: 100000000,
      held: {...all, 'edit_shelf'},
    ),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    serve();
    shelf = it.api.shelf;
    valheim = shelf.put('Valheim');
    factorio = shelf.put('Factorio');
    join = shelf.write(
      factorio,
      'How to join',
      text: 'Add the server by hand.',
      fields: [address, password],
      roleIds: ['lead', 'builder'],
    );
    mods = shelf.write(factorio, 'Mods', text: 'Turn on **sync**.');
  });

  Finder inList(String text) =>
      find.descendant(of: find.byType(ChannelList), matching: find.text(text));

  Future<void> openShelf(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, inList('Game shelf'));
  }

  Future<void> openGame(WidgetTester tester, {Size size = desktop}) async {
    await openShelf(tester, size: size);
    await tapOn(tester, find.text('Factorio'));
  }

  Future<void> change(WidgetTester tester) async {
    it.live.push({'type': 'shelf_changed', 'server_id': 's1'});
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester, String title) async {
    await tapOn(tester, find.byTooltip('More for $title'));
    await tapOn(tester, find.text('Edit'));
  }

  Future<void> write(WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(field(label));
    await tester.enterText(field(label), text);
    await tester.pumpAndSettle();
  }

  final body = find.descendant(
    of: find.byType(SectionEditor),
    matching: find.byWidgetPredicate(
      (w) => w is TextField && w.keyboardType == TextInputType.multiline,
    ),
  );

  testDesktop('a section keeps a spoiler covered', (tester) async {
    shelf.write(factorio, 'Bosses', text: 'The boss ||is the cook||.');
    await openGame(tester);
    expect(find.byType(SpoilerCover), findsOneWidget);
    expect(find.textContaining('The boss', findRichText: true), findsWidgets);
  });

  group('the list', () {
    testDesktop('shows the games by name, with the titles of their sections', (
      tester,
    ) async {
      await openShelf(tester);
      expect(
        tester.getTopLeft(find.text('Factorio')).dx,
        lessThan(tester.getTopLeft(find.text('Valheim')).dx),
      );
      expect(find.text('How to join, Mods'), findsOneWidget);
      expect(find.text('Nothing here yet'), findsOneWidget);
      // With one part, there is nothing to switch between.
      expect(find.byType(PageTab), findsNothing);
    });

    testDesktop('is not there for an old server or without the switch', (
      tester,
    ) async {
      serve(hasShelf: false);
      await it.open(tester);
      expect(inList('Game shelf'), findsNothing);
      expect(it.api.log, isNot(contains('shelf')));
    });

    testDesktop('goes away when nothing is left for this person', (
      tester,
    ) async {
      shelf.canEdit = false;
      await openShelf(tester);
      shelf.games.clear();
      await change(tester);
      expect(inList('Game shelf'), findsNothing);
      expect(find.text('Factorio'), findsNothing);
      expect(find.textContaining('hidden'), findsNothing);
    });

    testDesktop('shares its page with the games in common', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        sharesGames: false,
      );
      it.settings.triesNext = true;
      await it.open(tester);
      await tapOn(tester, inList('Games'));
      expect(find.text('Factorio'), findsOneWidget);
      await tapOn(tester, find.text('In common'));
      expect(find.text('Factorio'), findsNothing);
      expect(find.text('My games'), findsOneWidget);
      await tapOn(tester, find.text('Shelf'));
      expect(find.text('Factorio'), findsOneWidget);
    });

    testDesktop('offers to add the first game to those who may', (
      tester,
    ) async {
      shelf.games.clear();
      await openShelf(tester);
      expect(find.text('No games on the shelf yet'), findsOneWidget);
      await tapOn(tester, button('Add a game').last);
      await write(tester, 'Game', 'Rust');
      await tapOn(tester, button('Add it'));
      expect(shelf.games.single.name, 'Rust');
      expect(shelf.games.single.roleIds, isNull);
      expect(find.text('Nothing written about Rust yet'), findsOneWidget);
    });

    testDesktop('stays as it was without a connection, but only to read', (
      tester,
    ) async {
      await openShelf(tester);
      it.live.drop();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('You see the shelf as it was'), findsOne);
      expect(button('Add a game'), findsNothing);
      await tapOn(tester, find.text('Factorio'));
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('a game', () {
    testDesktop('shows its sections, and who can read the closed ones', (
      tester,
    ) async {
      await openGame(tester);
      expect(find.text('How to join'), findsOneWidget);
      expect(find.text('Only Lead and Builder'), findsOneWidget);
      expect(find.textContaining('Changed today by Mako'), findsOneWidget);
      expect(
        find.bySemanticsLabel('How to join, only Lead and Builder'),
        findsOneWidget,
      );
    });

    testDesktop('leaves no trace of what someone may not see', (tester) async {
      shelf.canEdit = false;
      join.change = shelf.changeBy('mako', 'Mako');
      mods.change = shelf.changeBy('tess', 'Tess', DateTime(2026, 3, 2));
      await openGame(tester);
      expect(find.text('Mods'), findsOneWidget);
      expect(find.text('How to join'), findsNothing);
      expect(find.textContaining('by Tess'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(GamesPage),
          matching: find.textContaining('Mako'),
        ),
        findsNothing,
      );
      expect(find.byIcon(Icons.lock_outline), findsNothing);
      expect(find.byTooltip('More for Mods'), findsNothing);
      expect(button('Add a section'), findsNothing);
    });

    testDesktop('looks empty to someone for whom all of it is closed', (
      tester,
    ) async {
      shelf.canEdit = false;
      mods.isOff = true;
      await openGame(tester);
      expect(find.text('Nothing here yet'), findsOneWidget);
    });

    testDesktop('closes a section at once for someone who lost the role', (
      tester,
    ) async {
      shelf
        ..canEdit = false
        ..held = {'builder'};
      await openGame(tester);
      await tapOn(tester, button('Show').first);
      expect(find.text(address.value), findsOneWidget);
      shelf.held = {};
      await change(tester);
      expect(find.text('How to join'), findsNothing);
      expect(find.text(address.value), findsNothing);
      expect(find.text('Mods'), findsOneWidget);
    });

    testDesktop('says the same for what is gone and what is closed', (
      tester,
    ) async {
      shelf.canEdit = false;
      await openGame(tester);
      factorio.roleIds = ['lead'];
      await change(tester);
      expect(find.text('There is nothing here'), findsOneWidget);
      await tapOn(tester, button('To the shelf'));
      expect(find.text('Valheim'), findsOneWidget);
      expect(find.text('Factorio'), findsNothing);
    });

    testDesktop('covers addresses and passwords until someone asks', (
      tester,
    ) async {
      await openGame(tester);
      expect(find.text('••••••'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Password, covered'), findsOneWidget);
      await tapOn(tester, button('Show').last);
      expect(find.text(password.value), findsOneWidget);
      expect(find.text(address.value), findsNothing);
      // Until they leave the page.
      await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, find.text('Factorio'));
      expect(find.text(password.value), findsNothing);
    });

    testDesktop('copies without showing', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await openGame(tester);
      await tapOn(tester, button('Copy').last);
      expect(copied, [password.value]);
      expect(find.text(password.value), findsNothing);
      expect(find.text('Password copied'), findsOneWidget);
    });

    testDesktop('covers them again when streamer mode comes on', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, button('Show').last);
      expect(find.text(password.value), findsOneWidget);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      expect(find.text(password.value), findsNothing);
      await tapOn(tester, button('Show anyway').last);
      expect(find.text(password.value), findsOneWidget);
    });

    testDesktop('moves and deletes sections, and brings them back', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Mods'));
      expect(find.text('Move down'), findsNothing);
      await tapOn(tester, find.text('Move up'));
      expect(factorio.sections.first, mods);
      await tapOn(tester, find.byTooltip('More for Mods'));
      await tapOn(tester, find.text('Delete…'));
      await tapOn(tester, button('Delete it'));
      expect(find.text('Mods'), findsNothing);
      await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, find.byTooltip('More for the game shelf'));
      await tapOn(tester, find.text('Recently taken off'));
      expect(find.text('Mods, of Factorio'), findsOneWidget);
      await tapOn(tester, button('Bring it back'));
      expect(mods.isOff, isFalse);
      expect(find.text('Nothing was taken off.'), findsOneWidget);
    });

    testDesktop('can be taken off the shelf', (tester) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Factorio'));
      await tapOn(tester, find.text('Take off the shelf…'));
      expect(find.textContaining('its 2 sections'), findsOneWidget);
      await tapOn(tester, button('Take it off'));
      expect(factorio.isOff, isTrue);
      expect(find.text('Valheim'), findsOneWidget);
    });

    testDesktop('asks before it closes for fewer people', (tester) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Mods'));
      await tapOn(tester, find.text('Who can read it'));
      expect(find.text('4 people will be able to read it'), findsOneWidget);
      await tapOn(tester, find.text('Only these roles'));
      expect(find.text('Pick a role first'), findsOneWidget);
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.widgetWithText(FilterChip, 'Lead'));
      expect(find.text('2 people will be able to read it'), findsOneWidget);
      await tapOn(tester, button('Save'));
      expect(find.text('Close "Mods" for 2 people?'), findsOneWidget);
      expect(mods.roleIds, isNull);
      await tapOn(tester, button('Close it'));
      expect(mods.roleIds, ['lead']);
      expect(find.text('Only Lead'), findsOneWidget);
    });

    testDesktop('offers only the roles that can see the game', (tester) async {
      factorio.roleIds = ['lead'];
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Mods'));
      await tapOn(tester, find.text('Who can read it'));
      await tapOn(tester, find.text('Only these roles'));
      expect(find.widgetWithText(FilterChip, 'Lead'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'Builder'), findsNothing);
    });
  });

  group('writing', () {
    testDesktop('starts closed once there is a password', (tester) async {
      await openGame(tester);
      await tapOn(tester, button('Add a section'));
      await write(tester, 'Title', 'New server');
      expect(find.text('4 people will be able to read it'), findsOneWidget);
      await tapOn(tester, button('Add a password'));
      expect(find.text('1 person will be able to read it'), findsOneWidget);
      expect(find.textContaining('also the password'), findsOneWidget);
      await write(tester, 'Password', password.value);
      await tapOn(tester, button('Save'));
      final made = factorio.sections.last;
      expect(made.contents.fields, [password]);
      expect(made.roleIds, isEmpty);
      expect(find.text('New server'), findsOneWidget);
      expect(find.byType(SectionEditor), findsNothing);
    });

    testDesktop('asks before everyone can read a password', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tapOn(tester, button('Add a password'));
      expect(find.text('Everyone can read this section'), findsOneWidget);
      expect(
        find.text(
          'You are adding a password. 4 people will be able to read it.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Close it first'));
      await write(tester, 'Password', password.value);
      await tapOn(tester, button('Save'));
      await tapOn(tester, button('Close it'));
      expect(mods.roleIds, isEmpty);
      expect(mods.contents.fields, [password]);
    });

    testDesktop('asks when a section with a password opens', (tester) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await tapOn(tester, find.text('Everyone who sees Factorio'));
      await tapOn(tester, button('Save'));
      expect(find.text('Everyone can read this section'), findsOneWidget);
      expect(join.roleIds, ['lead', 'builder']);
      await tapOn(tester, button('Leave it open'));
      expect(join.roleIds, isNull);
    });

    testDesktop('covers them in streamer mode too', (tester) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await openGame(tester);
      await edit(tester, 'How to join');
      bool isCovered() =>
          tester.widget<EditableText>(field('Password')).obscureText;
      expect(isCovered(), isTrue);
      await tapOn(tester, button('Show anyway').last);
      expect(isCovered(), isFalse);
      expect(tester.widget<EditableText>(field('Address')).obscureText, isTrue);
    });

    testDesktop('keeps the text on this device, but no password', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await tester.enterText(body, 'Ask Mako first.');
      await write(tester, 'Password', 'pine ash');
      await tester.pump(const Duration(seconds: 2));
      expect(it.sectionDrafts.saved, contains('Ask Mako first.'));
      for (final secret in ['pine ash', password.value, address.value]) {
        expect(it.sectionDrafts.saved, isNot(contains(secret)));
      }
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tapOn(tester, button('Keep my text'));
      expect(find.byType(SectionEditor), findsNothing);
      await edit(tester, 'How to join');
      expect(find.textContaining('is back.'), findsOneWidget);
      expect(find.text('Ask Mako first.'), findsOneWidget);
      await tapOn(tester, button('Save'));
      expect(join.contents.text, 'Ask Mako first.');
      expect(join.contents.fields, [address, password]);
      expect(it.sectionDrafts.saved, isNull);
    });

    testDesktop('forgets the text when the person signs out', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Half a thought');
      await tester.pump(const Duration(seconds: 2));
      expect(it.sectionDrafts.saved, isNotNull);
      await it.app.signOut();
      await tester.pumpAndSettle();
      expect(it.sectionDrafts.saved, isNull);
    });

    testDesktop('forgets it when the person may not edit any more', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await tester.enterText(body, 'Half a thought');
      await tester.pump(const Duration(seconds: 2));
      shelf.canEdit = false;
      await change(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(SectionEditor), findsNothing);
      expect(it.sectionDrafts.saved, isNull);
      expect(find.text('How to join'), findsNothing);
    });

    testDesktop('lets the person pick when someone else was faster', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      shelf
        ..change(
          mods,
          const SectionContents(title: 'Mods', text: 'Theirs'),
          shelf.changeBy('mako', 'Mako'),
        )
        ..beforeChange = null;
      mods.roleIds = ['lead'];
      await tapOn(tester, button('Save'));
      expect(
        find.text('Mako changed this while you were writing'),
        findsOneWidget,
      );
      await tapOn(tester, button('Look at theirs'));
      expect(find.text('Theirs'), findsOneWidget);
      await tapOn(tester, button('Close'));
      await tapOn(tester, button('Save mine'));
      expect(mods.contents.text, 'Mine');
      expect(mods.before.first.$1.text, 'Theirs');
      // Mako closed it meanwhile, and nobody here opened it again.
      expect(mods.roleIds, ['lead']);
    });

    testDesktop('keeps what was written when theirs stays', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      shelf.change(
        mods,
        const SectionContents(title: 'Mods', text: 'Theirs'),
        shelf.changeBy('mako', 'Mako'),
      );
      await tapOn(tester, button('Save'));
      await tapOn(tester, button('Keep theirs'));
      expect(mods.contents.text, 'Theirs');
      expect(find.text('Theirs'), findsOneWidget);
      await edit(tester, 'Mods');
      expect(find.text('Mine'), findsOneWidget);
    });

    testDesktop('says that nothing was saved without the server', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      shelf.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, button('Save'));
      expect(find.textContaining('Not saved yet.'), findsOneWidget);
      expect(find.textContaining('kept on this device'), findsOneWidget);
      shelf.failure = null;
      await tapOn(tester, button('Try again'));
      expect(mods.contents.text, 'Mine');
    });

    testDesktop('puts the text into a new section if the old one is gone', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      mods.isOff = true;
      await change(tester);
      expect(find.textContaining('was deleted meanwhile'), findsOneWidget);
      await tapOn(tester, button('Save'));
      expect(factorio.sections.last.contents.text, 'Mine');
      expect(mods.contents.text, 'Turn on **sync**.');
    });

    testDesktop('can use an earlier version again', (tester) async {
      shelf.change(
        mods,
        const SectionContents(title: 'Mods', text: 'Newer'),
        shelf.changeBy('tess', 'Tess'),
      );
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Mods'));
      await tapOn(tester, find.text('Earlier versions'));
      await tapOn(tester, button('Look'));
      await tapOn(tester, button('Use this one again'));
      expect(mods.contents.text, 'Turn on **sync**.');
      expect(mods.before.first.$1.text, 'Newer');
    });
  });

  group('files', () {
    PickedFile file(String name, List<int> bytes) =>
        (name: name, size: bytes.length, read: (end) => Stream.value(bytes));

    testDesktop('go to the server with the section', (tester) async {
      await openGame(tester);
      final game = it.session.shelves.game(factorio.id)!;
      unawaited(
        showCallWindow<void>(
          tester.element(find.byType(GamesPage)),
          Scaffold(
            body: SectionEditor(
              session: it.session,
              game: game,
              sectionId: mods.id,
              isConnected: true,
              picker: _Picker([
                file('list.txt', [1, 2, 3]),
                file('empty.txt', []),
              ]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Add pictures or files'));
      expect(find.text('list.txt'), findsOneWidget);
      expect(find.text('empty.txt is empty.'), findsOneWidget);
      await tapOn(tester, button('Save'));
      final id = mods.contents.fileIds.single;
      expect(shelf.files[id]!.name, 'list.txt');
      expect(it.api.contents[id], [1, 2, 3]);
    });

    testDesktop('can be the picture of a game, drawn again', (tester) async {
      await openGame(tester);
      unawaited(
        showCallWindow<void>(
          tester.element(find.byType(GamesPage)),
          GameWindow(
            session: it.session,
            serverId: 's1',
            game: it.session.shelves.game(factorio.id),
            picker: _Picker([
              file(
                'photo.png',
                writeBackdrop(Uint8List(64 * 64 * 4), 64, 64, bits: 0),
              ),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(button('Add a picture…'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tapOn(tester, button('Save'));
      expect(isShelfPicture(shelf.pictures[factorio.picture]!), isTrue);
    });
  });

  group('the review found', () {
    Future<void> lookAway(WidgetTester tester) async {
      await tapOn(tester, inList('netcode'));
      expect(find.byType(SectionEditor), findsNothing);
      expect(find.text('Leave without saving?'), findsNothing);
      await tapOn(tester, inList('Game shelf'));
    }

    testDesktop('that kept text has to keep who can read it', (tester) async {
      await openGame(tester);
      await tapOn(tester, button('Add a section'));
      await write(tester, 'Title', 'Plans');
      await tester.enterText(body, 'For Mako');
      await tapOn(tester, find.text('Only these roles'));
      await tapOn(tester, find.widgetWithText(FilterChip, 'Lead'));
      await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, button('Keep my text'));
      await tapOn(tester, button('Add a section'));
      expect(find.text('For Mako'), findsOneWidget);
      await tapOn(tester, button('Save'));
      expect(factorio.sections.last.roleIds, ['lead']);
    });

    testDesktop('that a kept closed text stays closed if its role is gone', (
      tester,
    ) async {
      await openGame(tester);
      final game = it.session.shelves.game(factorio.id)!;
      await it.session.sectionDrafts.keep(
        game,
        null,
        SectionDraft(
          title: 'Plans',
          text: 'Secret',
          at: DateTime.now(),
          readers: (['gone'],),
        ),
      );
      await tapOn(tester, button('Add a section'));
      await tapOn(tester, button('Save'));
      expect(
        find.textContaining('Pick a role that can read this'),
        findsOneWidget,
      );
      expect(factorio.sections, [join, mods]);
    });

    testDesktop('that the window has to ask before a password opens', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for How to join'));
      await tapOn(tester, find.text('Who can read it'));
      await tapOn(tester, find.text('Everyone who sees Factorio'));
      await tapOn(tester, button('Save'));
      expect(
        find.text(
          'There is an address and a password in it. 4 people will be able '
          'to read it.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Cancel').last);
      expect(join.roleIds, ['lead', 'builder']);
      await tapOn(tester, button('Save'));
      await tapOn(tester, button('Open it'));
      expect(join.roleIds, isNull);
    });

    testDesktop('that the same goes for a whole game', (tester) async {
      factorio.roleIds = ['lead'];
      join.roleIds = null;
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Factorio'));
      await tapOn(tester, find.text('Who can see it'));
      await tapOn(tester, find.text('Everyone on this server'));
      await tapOn(tester, button('Save'));
      expect(find.text('Open "Factorio" for everyone?'), findsOneWidget);
      expect(factorio.roleIds, ['lead']);
      await tapOn(tester, button('Open it'));
      expect(factorio.roleIds, isNull);
    });

    testDesktop('that streamer mode has to cover each time', (tester) async {
      await openGame(tester);
      Future<void> stream(StreamerModeUse use) async {
        StreamerMode.setUse(it.settings, use);
        await tester.pumpAndSettle();
      }

      await stream(StreamerModeUse.always);
      await tapOn(tester, button('Show anyway').last);
      expect(find.text(password.value), findsOneWidget);
      await stream(StreamerModeUse.never);
      expect(find.text(password.value), findsNothing);
      await stream(StreamerModeUse.always);
      expect(find.text(password.value), findsNothing);

      await edit(tester, 'How to join');
      bool isCovered() =>
          tester.widget<EditableText>(field('Password')).obscureText;
      await tapOn(tester, button('Show anyway').last);
      expect(isCovered(), isFalse);
      await stream(StreamerModeUse.never);
      await stream(StreamerModeUse.always);
      expect(isCovered(), isTrue);
    });

    testDesktop('that a look at a channel must lose nothing', (tester) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await tester.enterText(body, 'Ask Mako first.');
      await write(tester, 'Password', 'pine ash');
      await tapOn(tester, find.widgetWithText(FilterChip, 'Builder'));
      await lookAway(tester);
      expect(find.text('Ask Mako first.'), findsOneWidget);
      expect(it.sectionDrafts.saved, isNot(contains('pine ash')));
      await tapOn(tester, button('Save'));
      await tapOn(tester, button('Close it'));
      expect(join.contents.text, 'Ask Mako first.');
      expect(join.contents.fields.last.value, 'pine ash');
      expect(join.roleIds, ['lead']);
    });

    testDesktop('that it goes on saving when the person looks away', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      shelf.hold = Completer();
      await tapOn(tester, button('Save'));
      await tapOn(tester, inList('netcode'));
      shelf.hold!.complete();
      await tester.pumpAndSettle();
      expect(mods.contents.text, 'Mine');
      await tapOn(tester, inList('Game shelf'));
      expect(find.byType(SectionEditor), findsNothing);
      expect(find.text('Mine'), findsOneWidget);
      expect(it.sectionDrafts.saved, isNull);
    });

    testDesktop('that nobody can open it while it saves', (tester) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await tester.enterText(body, 'Mine');
      shelf.hold = Completer();
      await tapOn(tester, button('Save'));
      await tapOn(tester, find.text('Everyone who sees Factorio'));
      await tapOn(tester, find.widgetWithText(FilterChip, 'Moderator'));
      shelf.hold!.complete();
      await tester.pumpAndSettle();
      expect(join.contents.text, 'Mine');
      expect(join.roleIds, ['lead', 'builder']);
    });

    testDesktop('that the window must not open more while it saves', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for How to join'));
      await tapOn(tester, find.text('Who can read it'));
      await tapOn(tester, find.widgetWithText(FilterChip, 'Moderator'));
      shelf.hold = Completer();
      await tapOn(tester, button('Save'));
      await tapOn(tester, find.text('Everyone who sees Factorio'));
      shelf.hold!.complete();
      await tester.pumpAndSettle();
      expect(join.roleIds, ['lead', 'builder', 'mod']);
    });

    for (final isKept in [false, true]) {
      testDesktop('that a text for a few needs a word before all read it, '
          '${isKept ? 'kept' : 'open'}', (tester) async {
        mods.roleIds = ['lead'];
        await openGame(tester);
        await edit(tester, 'Mods');
        await tester.enterText(body, 'For Mako');
        if (isKept) {
          await tapOn(tester, find.byTooltip('Back'));
          await tapOn(tester, button('Keep my text'));
        }
        shelf.change(
          mods,
          const SectionContents(title: 'Mods', text: 'Theirs'),
          shelf.changeBy('tess', 'Tess'),
        );
        mods.roleIds = null;
        if (isKept) {
          await change(tester);
          await edit(tester, 'Mods');
        }
        await tapOn(tester, button('Save'));
        await tapOn(tester, button('Save mine'));
        expect(mods.contents.text, 'Theirs');
        expect(
          find.textContaining('Tess opened this section to more people'),
          findsOneWidget,
        );
        expect(
          find.textContaining('4 people can read it now.'),
          findsOneWidget,
        );
        await tapOn(tester, button('Save'));
        expect(mods.contents.text, 'For Mako');
        expect(mods.roleIds, isNull);
      });
    }

    testDesktop('that a late answer brings nothing back', (tester) async {
      shelf
        ..canEdit = false
        ..held = {'lead'};
      await openShelf(tester);
      final shelves = it.session.shelves;
      final late = shelf.holdGame = Completer();
      shelves.open('s1', ShelfPlace(factorio.id));
      await tester.pump();
      shelves.open('s1', null);
      shelf
        ..holdGame = null
        ..held = const {};
      await change(tester);
      late.complete();
      await tester.pumpAndSettle();
      expect(shelves.game(factorio.id), isNull);
      await tapOn(tester, find.text('Factorio'));
      expect(shelves.game(factorio.id)!.sections.map((one) => one.title), [
        'Mods',
      ]);
    });

    testDesktop('that what was given up does not come back', (tester) async {
      await openGame(tester);
      await edit(tester, 'How to join');
      await write(tester, 'Password', 'pine ash');
      await lookAway(tester);
      await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, button('Leave'));
      await edit(tester, 'How to join');
      expect(find.text('pine ash'), findsNothing);
    });

    testDesktop('that files of a deleted section stay behind', (tester) async {
      shelf.files['list'] = const SharedFile(
        id: 'list',
        name: 'list.txt',
        size: 3,
      );
      shelf.change(
        mods,
        const SectionContents(title: 'Mods', text: 'Old', fileIds: ['list']),
        shelf.changeBy('mako', 'Mako'),
      );
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Mine');
      mods.isOff = true;
      await change(tester);
      expect(find.textContaining("Its files can't come along"), findsOneWidget);
      expect(find.text('list.txt'), findsNothing);
      await tapOn(tester, button('Save'));
      expect(factorio.sections.last.contents.text, 'Mine');
      expect(factorio.sections.last.contents.fileIds, isEmpty);
    });

    testDesktop('that windows close for someone who may not edit any more', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Mods'));
      await tapOn(tester, find.text('Who can read it'));
      await tapOn(tester, find.text('Nobody else for now'));
      // With a question above it.
      await tapOn(tester, button('Save'));
      expect(button('Close it'), findsOneWidget);
      shelf.canEdit = false;
      await change(tester);
      expect(find.text('Nobody else for now'), findsNothing);
      expect(button('Close it'), findsNothing);
      expect(find.text('Mods'), findsOneWidget);
    });

    testDesktop('that a click beside a window must not close it', (
      tester,
    ) async {
      await openGame(tester);
      await tapOn(tester, find.byTooltip('More for Factorio'));
      await tapOn(tester, find.text('Name and picture'));
      await write(tester, 'Game', 'Factorio 2');
      await tester.tapAt(const Offset(5, 400));
      await tester.pumpAndSettle();
      expect(find.text('Factorio 2'), findsOneWidget);
    });

    testDesktop('that texts go with the server', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Half a thought');
      await tester.pump(const Duration(seconds: 2));
      expect(it.sectionDrafts.saved, isNotNull);
      await it.session.sectionDrafts.keepOnly({'s1'});
      expect(it.sectionDrafts.saved, isNotNull);
      await it.session.sectionDrafts.keepOnly({'s2'});
      expect(it.sectionDrafts.saved, isNull);
    });

    testDesktop('that a timeout must not throw texts away', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Half a thought');
      await tester.pump(const Duration(seconds: 2));
      shelf.canEdit = false;
      it.api.serverList = [
        serverWith(
          hasShelf: true,
          maxFileBytes: 100000000,
          timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
        ),
      ];
      await change(tester);
      expect(find.byType(SectionEditor), findsNothing);
      expect(it.sectionDrafts.saved, contains('Half a thought'));
      shelf.canEdit = true;
      serve();
      await change(tester);
      await edit(tester, 'Mods');
      expect(find.text('Half a thought'), findsOneWidget);
    });

    testDesktop('that an error of the server must not either', (tester) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Half a thought');
      shelf.failure = const ApiException(ApiProblem.notReady, 'Not yet.');
      await change(tester);
      expect(find.text('Half a thought'), findsOneWidget);
    });

    testDesktop('that an address left open says nothing about a password', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tapOn(tester, button('Add an address'));
      await tapOn(tester, button('Leave it open'));
      await tapOn(tester, button('Add a password'));
      expect(find.textContaining('You are adding a password.'), findsOneWidget);
    });

    testDesktop('that a picture can be tried again after the name', (
      tester,
    ) async {
      await openGame(tester);
      final old = factorio.revision;
      factorio.picture = 'p';
      await change(tester);
      await tapOn(tester, find.byTooltip('More for Factorio'));
      await tapOn(tester, find.text('Name and picture'));
      await write(tester, 'Game', 'Factorio 2');
      await tapOn(tester, button('No picture'));
      shelf.pictureFailure = const ApiException(ApiProblem.offline, 'Gone.');
      await tapOn(tester, button('Save'));
      expect(
        find.textContaining('The name is saved, but not the picture.'),
        findsOneWidget,
      );
      shelf.pictureFailure = null;
      await tapOn(tester, button('Save'));
      expect(factorio.name, 'Factorio 2');
      expect(factorio.picture, isNull);
      expect(factorio.revision, old + 1);
      expect(find.text('Name and picture'), findsNothing);
    });

    testDesktop('that it has to say when a text could not be kept', (
      tester,
    ) async {
      await openGame(tester);
      await edit(tester, 'Mods');
      await tester.enterText(body, 'Half a thought');
      it.sectionDrafts.isBroken = true;
      await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, button('Keep my text'));
      expect(find.textContaining('could not keep your text'), findsOneWidget);
      expect(find.text('Half a thought'), findsOneWidget);
    });
  });

  group('the way there', () {
    testDesktop('leads from the search to a section', (tester) async {
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Search'));
      await write(tester, 'Words to find', 'sync');
      await tapOn(tester, button('Search').last);
      expect(find.text('On the game shelf'), findsOneWidget);
      expect(find.text('Factorio'), findsOneWidget);
      await tapOn(tester, find.text('Mods'));
      expect(find.text('How to join'), findsOneWidget);
    });

    testDesktop('leads from a command to a game', (tester) async {
      it
        ..watcher = FakeWatcher()
        ..settings.interface = commandLineInterface.id;
      await it.open(tester);
      final line = find.descendant(
        of: find.byType(CommandLine),
        matching: find.byType(EditableText),
      );
      await tester.enterText(line, '/games fact');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('How to join'), findsOneWidget);
    });

    testWidgets('fits on a phone, with the readers above the buttons', (
      tester,
    ) async {
      await openGame(tester, size: phone);
      expect(tester.takeException(), isNull);
      await tapOn(tester, find.byTooltip('More for Factorio'));
      await tapOn(tester, find.text('Add a section'));
      expect(find.text('4 people can read this'), findsOneWidget);
      await tapOn(tester, button('Add an address'));
      expect(find.text('1 person can read this'), findsOneWidget);
      await tapOn(tester, find.text('1 person can read this'));
      await tapOn(tester, find.text('Only these roles'));
      await tapOn(tester, find.widgetWithText(FilterChip, 'Builder'));
      await tapOn(tester, button('Done'));
      expect(find.text('Only Builder'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Back asks first, then leads to the game and the list.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapOn(tester, button('Leave'));
      expect(find.text('Mods'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Valheim'), findsOneWidget);
      expect(valheim.sections, isEmpty);
    });
  });
}
