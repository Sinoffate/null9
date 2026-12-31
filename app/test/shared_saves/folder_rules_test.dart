import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/shared_saves/folder_rules.dart';
import 'package:null9/shared_saves/windows_folders.dart';
import 'package:path/path.dart' as p;

void main() {
  group('on Linux', () {
    final rules = FolderRules.linux(
      environment: {'HOME': '/home/ann'},
      own: ['/home/ann/.local/share/app.null9'],
      drives: ['/', '/home', '/run/media/ann/Disk', '/games'],
      named: ['/home/ann/Dokumente'],
    );

    test('takes the folder of a world', () {
      for (final folder in [
        '/home/ann/.minecraft/saves/winter',
        '/home/ann/.factorio/saves',
        '/home/ann/.local/share/Terraria/Worlds',
        '/home/ann/.config/unity3d/Studio/Game',
        '/home/ann/Dokumente/My Games/Game',
        '/run/media/ann/Disk/saves/winter',
        '/games/winter',
        '/opt/factorio/saves',
        '/srv/worlds/winter',
        '/usrland/winter',
      ]) {
        expect(rules.allows(folder), isTrue, reason: folder);
      }
    });

    test('refuses drives, home folders, and folders of the system', () {
      for (final folder in [
        '/',
        '/home',
        '/home/ann',
        '/home/ann/',
        '/home/ann/../ann',
        '/home/ann/.config',
        '/home/ann/.local',
        '/home/ann/.local/share',
        '/home/ann/Documents',
        '/home/ann/Dokumente',
        '/run/media/ann/Disk',
        '/run/media/ann',
        '/games',
        '/usr/share/game',
        '/etc',
        '/etc/game',
        '/proc/self',
        '/dev/shm',
        '/tmp',
        '/opt',
        '/srv',
        '/mnt',
      ]) {
        expect(rules.allows(folder), isFalse, reason: folder);
      }
    });

    test('refuses where keys and Null9 itself are', () {
      for (final folder in [
        '/home/ann/.ssh',
        '/home/ann/.ssh/old',
        '/home/ann/.gnupg/private-keys-v1.d',
        '/home/ann/.local/share/app.null9',
        '/home/ann/.local/share/app.null9/pictures',
        '/home/ann/.config/autostart',
        '/home/ann/.config/systemd/user',
        '/home/ann/.local/bin',
        '/home/ann/.config/google-chrome/Default',
        '/home/ann/.config/chromium',
      ]) {
        expect(rules.allows(folder), isFalse, reason: folder);
      }
    });

    test('refuses what it put aside itself, and paths without a start', () {
      expect(
        rules.allows('/home/ann/saves/Put aside by Null9/winter 2026'),
        isFalse,
      );
      expect(rules.allows('saves/winter'), isFalse);
      expect(rules.allows(''), isFalse);
    });

    test('takes a home that is inside a folder of the system', () {
      final silverblue = FolderRules.linux(
        environment: {'HOME': '/var/home/ann'},
      );
      expect(silverblue.allows('/var/home/ann/saves/winter'), isTrue);
      expect(silverblue.allows('/var/home/ann'), isFalse);
      expect(silverblue.allows('/var/lib/game'), isFalse);
    });

    /// As the system resolves links, with [from] being one to [to].
    String Function(String) link(String from, String to) =>
        (path) => path == from || path.startsWith('$from/')
        ? to + path.substring(from.length)
        : path;

    test('knows a home folder by both names when it goes through a link', () {
      final rules = FolderRules.linux(
        environment: {'HOME': '/home/ann'},
        own: ['/home/ann/null9'],
        named: ['/home/ann/Dokumente'],
        real: link('/home/ann', '/data/ann'),
      );
      for (final home in ['/home/ann', '/data/ann']) {
        for (final name in [
          '',
          '/Documents',
          '/Dokumente',
          '/.ssh/old',
          '/null9/pictures',
        ]) {
          expect(rules.allows('$home$name'), isFalse, reason: '$home$name');
        }
        expect(rules.allows('$home/saves/winter'), isTrue);
      }
      expect(rules.allows('/data'), isFalse);
    });

    test('takes saves where all homes go through a link into /var', () {
      final rules = FolderRules.linux(
        environment: {'HOME': '/home/ann'},
        real: link('/home', '/var/home'),
      );
      expect(rules.allows('/home/ann/saves/winter'), isTrue);
      expect(rules.allows('/var/home/ann/saves/winter'), isTrue);
      expect(rules.allows('/var/home/ann/Documents'), isFalse);
      expect(rules.allows('/var/home'), isFalse);
      expect(rules.allows('/var/lib/game'), isFalse);
    });

    test('takes nothing when it does not know the home folder', () {
      expect(
        FolderRules.linux(environment: {}).allows('/srv/worlds/winter'),
        isFalse,
      );
    });
  });

  group('on Windows', () {
    final rules = FolderRules.windows(
      environment: {
        'USERPROFILE': r'C:\Users\Ann',
        'SystemRoot': r'C:\WINDOWS',
        'ProgramFiles': r'C:\Program Files',
        'ProgramFiles(x86)': r'C:\Program Files (x86)',
        'ProgramData': r'C:\ProgramData',
        'OneDrive': r'D:\Cloud',
        'OneDriveCommercial': r'C:\Users\Ann\OneDrive - Work',
      },
      named: [r'E:\Dokumente'],
      own: [r'C:\Users\Ann\AppData\Roaming\nullHybrid\Null9'],
    );

    test('takes the folder of a world', () {
      for (final folder in [
        r'C:\Users\Ann\AppData\Roaming\.minecraft\saves\winter',
        r'C:\Users\Ann\AppData\LocalLow\Studio\Game',
        r'C:\Users\Ann\Documents\My Games\Game',
        r'C:\Program Files (x86)\Steam\userdata\1\2\remote',
        r'D:\Saves\winter',
        r'D:\Cloud\Documents\My Games\Game',
        r'E:\Dokumente\My Games\Game',
        r'\\nas\games\winter',
      ]) {
        expect(rules.allows(folder), isTrue, reason: folder);
      }
    });

    test('refuses drives, home folders, and folders of the system', () {
      for (final folder in [
        r'C:\',
        'C:',
        r'd:\',
        r'\\nas\games',
        r'\\nas\games\',
        r'C:\Users',
        r'c:\users\ANN',
        r'C:\Users\Ann\Documents',
        r'C:\Users\Ann\Saved Games',
        r'C:\Users\Ann\AppData',
        r'C:\Users\Ann\AppData\Roaming',
        r'C:\Windows',
        r'C:\Windows\System32\config',
        r'C:\Program Files',
        r'C:\ProgramData',
        r'D:\Cloud',
        r'D:\Cloud\Documents',
        r'D:\Cloud\Desktop',
        r'C:\Users\Ann\OneDrive\Documents',
        r'C:\Users\Ann\OneDrive\Pictures',
        r'C:\Users\Ann\OneDrive - Work\Desktop',
        r'E:\Dokumente',
        r'C:\Users\Ann\AppData\Local\Google\Chrome\User Data',
        r'C:\Users\Ann\.ssh',
        r'C:\Users\Ann\AppData\Roaming\nullHybrid\Null9\data',
        r'\winter',
      ]) {
        expect(rules.allows(folder), isFalse, reason: folder);
      }
    });
  });

  test('reads the drives that Linux lists', () {
    expect(
      mountsIn(
        '/dev/sda1 / ext4 rw 0 0\n'
        r'/dev/sdb1 /media/My\040Disk vfat rw 0 0'
        '\n\nbroken\n',
      ),
      ['/', '/media/My Disk'],
    );
  });

  test('asks Windows where someone moved their folders', () {
    final folders = windowsFolders();
    final home = Platform.environment['USERPROFILE']!;
    for (final name in [
      'Desktop',
      'Documents',
      'Downloads',
      'Music',
      'Pictures',
      'Videos',
      'Saved Games',
      r'AppData\Roaming',
      r'AppData\Local',
    ]) {
      expect(folders, contains(equalsIgnoringCase('$home\\$name')));
    }
    final rules = FolderRules.ofThisComputer(own: const []);
    for (final folder in folders) {
      expect(rules.allows(folder), isFalse, reason: folder);
    }
  }, testOn: 'windows');

  test('knows this computer', () {
    final rules = FolderRules.ofThisComputer(own: const []);
    final folder = Directory.systemTemp.createTempSync('null9-test');
    addTearDown(() => folder.deleteSync());
    expect(rules.allows(folder.resolveSymbolicLinksSync()), isTrue);
    expect(rules.allows(p.rootPrefix(p.current)), isFalse);
    final home =
        Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME']!;
    expect(rules.allows(home), isFalse);
  });
}
