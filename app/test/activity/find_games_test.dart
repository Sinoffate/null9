import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/activity/running_programs.dart';

void main() {
  late Directory folder;
  setUp(() {
    final made = Directory.systemTemp.createTempSync('games');
    folder = Directory(made.resolveSymbolicLinksSync());
  });
  tearDown(() => folder.deleteSync(recursive: true));

  String makeFolder(String path) => (Directory(
    '${folder.path}/$path',
  )..createSync(recursive: true)).resolveSymbolicLinksSync();
  void write(String path, String text) =>
      File('${folder.path}/$path').writeAsStringSync(text);

  /// As Steam writes paths.
  String quoted(String path) => path.replaceAll(r'\', r'\\');

  void addSteamGame(String library, String id, String name, String place) =>
      write('$library/steamapps/appmanifest_$id.acf', '''
"AppState"
{
	"appid"		"$id"
	"name"		"$name"
	"installdir"		"$place"
	"UserConfig"
	{
		"language"		"english"
	}
}
''');

  test('finds the games in every library of Steam', () {
    final hills = makeFolder('steam/steamapps/common/Hills');
    final trains = makeFolder('disk/steamapps/common/Tiny Trains');
    makeFolder('steam/steamapps/common/Proton 10.0');
    write('steam/steamapps/libraryfolders.vdf', '''
"libraryfolders"
{
	"0" { "path"		"${quoted('${folder.path}/steam')}" }
	"1" { "path"		"${quoted('${folder.path}/disk')}" }
	"2" { "path"		"${quoted('${folder.path}/unplugged')}" }
}
''');
    addSteamGame('steam', '1', r'Hollow \"Hills\"™', 'Hills');
    addSteamGame('disk', '2', 'Tiny Trains', 'Tiny Trains');
    addSteamGame('steam', '3', 'Proton 10.0', 'Proton 10.0');
    addSteamGame('steam', '4', 'Not here', 'Gone');
    // Would make every program there count as this game.
    addSteamGame('steam', '5', 'Everything', '..');
    addSteamGame('steam', '6', 'Everything', '');
    write('steam/steamapps/appmanifest_7.acf', 'broken "');

    expect(
      gamesOfSteam('${folder.path}/steam'),
      unorderedEquals([
        Game.inFolder('Hollow "Hills"™', hills, steamApp: 1),
        Game.inFolder('Tiny Trains', trains, steamApp: 2),
      ]),
    );
    expect(gamesOfSteam('${folder.path}/nowhere'), isEmpty);
    expect(steamGamesIn(['${folder.path}/steam', '${folder.path}/steam']), [
      (number: 1, name: 'Hollow "Hills"™'),
      (number: 2, name: 'Tiny Trains'),
    ]);
  });

  test('finds the games of the Epic launcher', () {
    final kart = makeFolder('epic/Kart');
    void add(String file, Map<String, Object?> about) =>
        write('epic/$file.item', jsonEncode(about));
    add('a', {
      'DisplayName': 'Kart',
      'InstallLocation': kart,
      'AppCategories': ['public', 'games'],
    });
    add('b', {
      'DisplayName': 'An engine',
      'InstallLocation': kart,
      'AppCategories': ['public', 'engines'],
    });
    add('c', {
      'DisplayName': 'Top',
      'InstallLocation': Directory(kart).uri.resolve('/').toFilePath(),
    });
    add('d', {'DisplayName': 3});
    write('epic/e.item', '{');
    expect(gamesOfEpic('${folder.path}/epic'), [Game.inFolder('Kart', kart)]);
  });

  test('knows which game a program belongs to', () {
    const hills = Game.inFolder('Hills', '/games/Hills');
    const own = Game.program('Own', '/games/Hills/tools/own');
    const games = [hills, own];
    expect(gameAt('/games/Hills/bin/hills', games, onWindows: false), hills);
    expect(gameAt('/games/Hills/tools/own', games, onWindows: false), own);
    expect(gameAt('/games/Hills 2/hills', games, onWindows: false), isNull);
    expect(gameAt('/games/hills/bin/hills', games, onWindows: false), isNull);
    expect(
      gameAt(r'c:\GAMES\hills\a.exe', const [
        Game.inFolder('Hills', r'C:\Games\Hills'),
      ], onWindows: true),
      const Game.inFolder('Hills', r'C:\Games\Hills'),
    );
  });

  test('sees this program among those that run', () {
    final own = findRunningPrograms()[pid]!;
    expect(
      File(own).resolveSymbolicLinksSync().toLowerCase(),
      File(Platform.resolvedExecutable)
          .resolveSymbolicLinksSync()
          .toLowerCase(),
    );
    // Whatever is installed here, looking must work.
    expect(findInstalledGames, returnsNormally);
    expect(findSteamGames, returnsNormally);
  });

  test('sees the Windows game that Wine runs', () {
    void run(int id, String program, List<String> line) {
      makeFolder('proc/$id');
      Link('${folder.path}/proc/$id/exe').createSync(program);
      write('proc/$id/cmdline', line.map((part) => '$part\u0000').join());
    }

    makeFolder('proc/self');
    makeFolder('proc/7');
    run(1, '/usr/bin/bash', ['bash']);
    run(2, '/proton/bin/wine64-preloader', [r'Z:\games\Hills\hills.exe', '-x']);
    run(3, '/proton/bin/wine64', [r'C:\windows\system32\services.exe']);
    run(4, '/proton/bin/wineserver', ['/proton/bin/wineserver']);
    expect(linuxPrograms('${folder.path}/proc'), {
      1: '/usr/bin/bash',
      2: '/games/Hills/hills.exe',
      3: '/proton/bin/wine64',
      4: '/proton/bin/wineserver',
    });
  }, skip: !Platform.isLinux);
}
