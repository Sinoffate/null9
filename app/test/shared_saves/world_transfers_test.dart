import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/shared_saves/save_exception.dart';
import 'package:null9/shared_saves/world_transfers.dart';
import 'package:path/path.dart' as p;

import '../fake_null9_api.dart';
import 'fake_world_api.dart';
import 'fake_world_places.dart';
import 'zip_files.dart';

const offline = ApiException.offline;

void main() {
  late FakeNull9Api api;
  late FakeWorldApi worlds;
  late FakeWorld world;
  late FakeWorldPlaces places;
  late String folder;
  late WorldTransfers it;
  var waits = 0;
  Completer<void>? hold;

  WorldTransfers start() => WorldTransfers(
    api: api,
    owner: 'voice.example.org ann',
    me: 'ann',
    places: places,
    changed: (_) {},
    pause: (_) async {
      waits++;
      await hold?.future;
    },
  );

  setUp(() {
    places = FakeWorldPlaces();
    addTearDown(places.clean);
    folder = places.folder('winter');
    api = FakeNull9Api();
    worlds = api.worlds;
    world = worlds.put('g1', 'The long winter');
    waits = 0;
    hold = null;
    it = start();
    addTearDown(() => it.dispose());
  });

  File at(String name) => File(p.join(folder, name));
  void write(String name, String text) =>
      (at(name)..createSync(recursive: true)).writeAsStringSync(text);
  Future<void> take() => it.take(worlds.of('g1').single, folder);
  void give(String text) =>
      worlds.give(world, zip([ZipEntry('level.dat', data: utf8.encode(text))]));

  /// Everything that Null9 keeps about worlds on this computer, apart from its list.
  List<String> leftovers() => [
    for (final one in places.state.listSync())
      if (p.extension(one.path) != '.json') p.basename(one.path),
  ];

  test('taking a world unpacks its save into the folder', () async {
    give('one');
    await take();
    expect(at('level.dat').readAsStringSync(), 'one');
    expect(it.isHere(worlds.of('g1').single), isTrue);
    expect(it.folderOf(world.id), folder);
    expect(it.workOn(world.id), isNull);
    expect(it.problemOf(world.id), isNull);
    expect(leftovers(), isEmpty);
    expect(await it.hasChanged(world.id), isFalse);
  });

  test('a save from someone new is asked about, and then known', () async {
    give('one');
    expect(it.trusts(worlds.of('g1').single), isFalse);
    await take();
    await it.giveBackAsItWas(world.id);
    expect(it.trusts(worlds.of('g1').single), isTrue);
    worlds.give(world, zip([ZipEntry('a')]), by: 'mako', name: 'Mako');
    expect(it.trusts(worlds.of('g1').single), isFalse);
  });

  test('giving it back sends the folder as the newest save', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    expect(await it.hasChanged(world.id), isTrue);
    await it.giveBack(world.id, words: 'Bridge is done');
    expect(world.taken, isNull);
    expect(world.saves, hasLength(2));
    expect(world.saves.first.words, 'Bridge is done');
    expect(world.saves.first.buildsOn, world.saves.last.id);
    expect(it.isHere(worlds.of('g1').single), isFalse);
    expect(leftovers(), isEmpty);
    // And someone else gets it.
    folder = places.folder('other');
    await take();
    expect(at('level.dat').readAsStringSync(), 'two');
  });

  test('whoever starts a world gives the first save', () async {
    write('level.dat', 'mine');
    await take();
    expect(at('level.dat').readAsStringSync(), 'mine');
    expect(await it.hasChanged(world.id), isTrue);
    await it.giveBack(world.id, words: '');
    expect(world.saves.single.madeBy, 'ann');
  });

  test('someone else was faster', () async {
    give('one');
    final seen = worlds.of('g1').single;
    worlds.takenBy(world, 'tess', 'Tess');
    await it.take(seen, folder);
    expect(it.problemOf(world.id)!.trouble, WorldTrouble.faster);
    expect(at('level.dat').existsSync(), isFalse);
    expect(it.isHere(worlds.of('g1').single), isFalse);
  });

  test('a save that is refused changes nothing and frees the world', () async {
    write('level.dat', 'mine');
    worlds.give(world, zip([ZipEntry('../escape')]));
    await take();
    final problem = it.problemOf(world.id)!;
    expect(problem.trouble, WorldTrouble.saveRefused);
    expect(problem.reason, SaveProblem.leadsElsewhere);
    expect(problem.save!.madeByName, 'Tess');
    expect(at('level.dat').readAsStringSync(), 'mine');
    expect(world.taken, isNull);
    expect(leftovers(), isEmpty);
  });

  test('a damaged save is not unpacked, and can be loaded again', () async {
    give('one');
    final right = api.contents[world.saves.single.fileId]!;
    api.contents[world.saves.single.fileId] = [...right]..[40] ^= 1;
    await take();
    expect(it.problemOf(world.id)!.trouble, WorldTrouble.damaged);
    expect(at('level.dat').existsSync(), isFalse);
    expect(world.taken, isNotNull);
    api.contents[world.saves.single.fileId] = right;
    await it.tryAgain(world.id);
    expect(it.problemOf(world.id), isNull);
    expect(at('level.dat').readAsStringSync(), 'one');
  });

  test('without enough space nobody takes it', () async {
    give('one');
    places.free = 3;
    await take();
    final problem = it.problemOf(world.id)!;
    expect(problem.trouble, WorldTrouble.noSpace);
    expect(problem.free, 3);
    expect(world.taken, isNull);
  });

  test('a lost connection is waited out, both ways', () async {
    give('one');
    api.beforeContent = offlineTimes(2);
    await take();
    expect(waits, 2);
    write('level.dat', 'two');
    worlds.failure = ('announce', offline);
    await it.giveBack(world.id, words: '');
    expect(waits, 3);
    expect(world.saves, hasLength(2));
  });

  test('an answer that got lost does not make it a failure', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    worlds
      ..failure = ('give back', offline)
      ..isLost = true;
    await it.giveBack(world.id, words: '');
    expect(it.problemOf(world.id), isNull);
    expect(world.saves, hasLength(2));
    expect(it.isHere(worlds.of('g1').single), isFalse);
  });

  test('cancelling while it loads gives it back', () async {
    give('one');
    api.beforeContent = offlineTimes(99);
    hold = Completer();
    final taking = take();
    while (waits == 0) {
      await pumpEventQueue();
    }
    expect(it.workOn(world.id)!.isWaiting, isTrue);
    api.beforeContent = null;
    unawaited(it.cancel(world.id));
    hold!.complete();
    await taking;
    expect(world.taken, isNull);
    expect(at('level.dat').existsSync(), isFalse);
    expect(it.workOn(world.id), isNull);
  });

  test('cancelling while it goes away keeps the world', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    api.onUpload = () async => unawaited(it.cancel(world.id));
    await it.giveBack(world.id, words: '');
    expect(it.isHere(worlds.of('g1').single), isTrue);
    expect(world.saves, hasLength(1));
    expect(it.workOn(world.id), isNull);
    expect(leftovers(), isEmpty);
  });

  test('after a restart it goes on with taking', () async {
    give('one');
    api.beforeContent = offlineTimes(99);
    hold = Completer();
    unawaited(take());
    while (waits == 0) {
      await pumpEventQueue();
    }
    it.dispose();
    hold!.complete();
    await pumpEventQueue();
    expect(world.taken, isNotNull);

    api.beforeContent = null;
    it = start();
    await it.goOn();
    expect(at('level.dat').readAsStringSync(), 'one');
    expect(it.isHere(worlds.of('g1').single), isTrue);
  });

  test('after a restart it gives back what it had packed', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    worlds.failure = ('announce', offline);
    hold = Completer();
    unawaited(it.giveBack(world.id, words: 'Done'));
    while (waits == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    it.dispose();
    hold!.complete();
    await pumpEventQueue();
    // The person went on playing.
    write('level.dat', 'three');
    it = start();
    await it.goOn();
    expect(world.saves.first.words, 'Done');
    expect(world.taken, isNull);
    folder = places.folder('other');
    await take();
    expect(at('level.dat').readAsStringSync(), 'two');
  });

  test('after a restart it sees that the world was given back', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    worlds
      ..failure = ('give back', offline)
      ..isLost = true;
    hold = Completer();
    unawaited(it.giveBack(world.id, words: ''));
    while (waits == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    it.dispose();
    hold!.complete();
    await pumpEventQueue();
    it = start();
    await it.goOn();
    expect(it.problemOf(world.id), isNull);
    expect(world.saves, hasLength(2));
  });

  test('a newer save from someone new is not taken unseen', () async {
    give('one');
    final seen = worlds.of('g1').single;
    worlds.give(world, zip([ZipEntry('a')]), by: 'mako', name: 'Mako');
    await it.take(seen, folder);
    expect(it.problemOf(world.id)!.trouble, WorldTrouble.newerSave);
    expect(world.taken, isNull);
    expect(at('a').existsSync(), isFalse);
  });

  test('a released world can become a copy', () async {
    give('one');
    await take();
    final base = world.saves.single.id;
    write('level.dat', 'two');
    world
      ..taken = null
      ..released = (byName: 'Vee', at: DateTime.now());
    await it.giveBack(world.id, words: '');
    expect(it.problemOf(world.id)!.trouble, WorldTrouble.released);
    expect(world.saves, hasLength(1));
    await it.keepCopy(world.id, words: 'Mine');
    expect(world.copies.single.buildsOn, base);
    expect(world.released, isNull);
    expect(it.problemOf(world.id), isNull);
  });

  test('what is too large for the server stays here', () async {
    give('one');
    await take();
    write('level.dat', 'two');
    worlds.mostBytes = 10;
    await it.giveBack(world.id, words: '');
    final problem = it.problemOf(world.id)!;
    expect(problem.trouble, WorldTrouble.tooLargeForServer);
    expect(problem.size, greaterThan(10));
    expect(it.isHere(worlds.of('g1').single), isTrue);
    await it.giveBackAsItWas(world.id);
    expect(world.taken, isNull);
    expect(it.problemOf(world.id), isNull);
  });

  test('a folder that is gone is said, and sends nothing', () async {
    give('one');
    await take();
    expect(it.isFolderGone(world.id), isFalse);
    Directory(folder).renameSync('$folder-old');
    expect(it.isFolderGone(world.id), isTrue);
    await it.giveBack(world.id, words: '');
    expect(it.problemOf(world.id)!.trouble, WorldTrouble.folderGone);
    await it.useFolder(world.id, '$folder-old');
    await it.giveBack(world.id, words: '');
    expect(world.saves, hasLength(2));
  });

  test('a link that leads out is named, and nothing goes', () async {
    give('one');
    await take();
    Link(p.join(folder, 'out')).createSync('/etc/hostname');
    await it.giveBack(world.id, words: '');
    final problem = it.problemOf(world.id)!;
    expect(problem.trouble, WorldTrouble.cantSend);
    expect(problem.reason, SaveProblem.leadsElsewhere);
    expect(problem.name, 'out');
    expect(api.log.where((line) => line.startsWith('announce')), isEmpty);
  });

  test('each account has its own worlds on this computer', () async {
    give('one');
    await take();
    final other = WorldTransfers(
      api: api,
      owner: 'voice.example.org tess',
      me: 'tess',
      places: places,
      changed: (_) {},
    );
    addTearDown(other.dispose);
    await other.goOn();
    expect(other.folderOf(world.id), isNull);
    // Whoever reads that file learns no names of worlds or people.
    final text = places.state
        .listSync()
        .whereType<File>()
        .map((file) => file.readAsStringSync())
        .join();
    expect(text, isNot(contains('long winter')));
  });

  test('a save can go somewhere else, and its files be listed', () async {
    give('one');
    final save = world.saves.single;
    expect((await it.filesOf(save)).single.path, 'level.dat');
    final parent = places.folder('..');
    final made = await it.saveElsewhere(
      save,
      name: 'The long/winter: 2',
      parent: parent,
    );
    expect(p.dirname(made), p.normalize(parent));
    expect(File(p.join(made, 'level.dat')).readAsStringSync(), 'one');
    expect(leftovers(), isEmpty);
  });
}

/// Fails that often before it works.
void Function() offlineTimes(int times) {
  var left = times;
  return () {
    if (left-- > 0) throw offline;
  };
}
