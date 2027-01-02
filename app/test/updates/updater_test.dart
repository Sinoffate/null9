import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/start/call_return.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/updater.dart';

import '../fake_call_service.dart';
import '../fake_releases.dart';
import '../fake_updates.dart';

class _FakeReturn implements CallReturn {
  _FakeReturn(this.calls, this.log);

  final FakeCallService calls;
  final List<String> log;
  Exception? joinError;

  @override
  bool isPossible = true;
  @override
  bool endsMore = false;

  @override
  Future<void> keep() async => log.add(
    calls.state.value.phase == CallPhase.idle
        ? 'keep nothing'
        : 'keep ${calls.state.value.isMuted ? 'muted' : 'open'}',
  );

  @override
  void forget() => log.add('forget');

  @override
  Future<void> leave() async {
    log.add('leave');
    calls.state.value = const CallState();
  }

  @override
  Future<void> comeBack() async {
    log.add('come back');
    if (joinError case final error?) throw error;
  }
}

void main() {
  late FakeCallService calls;
  late FakeReleases releases;
  late FakeDownload download;
  late FakeInstaller installer;
  late int quits;
  late Updater updater;

  setUp(() {
    calls = FakeCallService();
    releases = FakeReleases()..versions = ['9.0.0'];
    download = FakeDownload();
    installer = FakeInstaller();
    quits = 0;
    updater = Updater(
      installed: const AppVersion(0, 2, 0),
      download: download,
      installer: installer,
      calls: calls.state,
      quit: () async => quits++,
      source: releases,
    );
  });

  test('downloads, and installs only after a second press', () async {
    expect(releases.checks, 0);
    await updater.download();
    expect(updater.phase, UpdatePhase.ready);
    expect(updater.version, const AppVersion(9, 0, 0));
    expect(download.asked, [const AppVersion(9, 0, 0)]);
    expect((installer.installs, quits), (0, 0));
    await updater.restart();
    expect((installer.installs, quits), (1, 1));
  });

  test('says which version comes back before it goes', () async {
    final said = <String>[];
    updater = Updater(
      installed: const AppVersion(0, 2, 0),
      download: download,
      installer: installer,
      calls: calls.state,
      quit: () async => said.add('quits'),
      beforeRestart: (version) => said.add('$version'),
      source: releases,
    );
    await updater.download();
    expect(said, isEmpty);
    await updater.restart();
    expect(said, ['9.0.0', 'quits']);
  });

  test('passes on what the person chose', () async {
    await updater.download();
    expect((releases.withTests, download.backTo), (false, null));
    await updater.restart();
    updater.phase = UpdatePhase.idle;
    const oldest = AppVersion(0, 1, 0);
    await updater.download(withTests: true, backTo: oldest);
    expect((releases.withTests, download.backTo), (true, oldest));
  });

  test('waits until a call ends that it can not come back to', () async {
    await updater.download();
    calls.state.value = const CallState(phase: CallPhase.reconnecting);
    expect(updater.isInCall, isTrue);
    await updater.restart();
    expect((installer.installs, quits), (0, 0));
    var told = 0;
    updater.addListener(() => told++);
    calls.state.value = const CallState();
    expect(told, 1);
    await updater.restart();
    expect((installer.installs, quits), (1, 1));
  });

  test('does not cut off a call that started while it installed', () async {
    installer.onInstall = () =>
        calls.state.value = const CallState(phase: CallPhase.inCall);
    await updater.download();
    await updater.restart();
    expect((installer.starts, quits), (0, 0));
    expect(updater.phase, UpdatePhase.ready);
    installer.onInstall = null;
    calls.state.value = const CallState();
    await updater.restart();
    expect((installer.starts, quits), (1, 1));
  });

  test('gets out of any other error too', () async {
    installer.error = const FileSystemException();
    download.update.deleteError = const FileSystemException();
    await updater.download();
    await updater.restart();
    expect(updater.phase, UpdatePhase.idle);
    expect(updater.problem, contains('could not be installed'));
  });

  test('says why a download failed, and can try again', () async {
    download.error = const UpdateException('Not signed.');
    await updater.download();
    expect((updater.phase, updater.problem), (UpdatePhase.idle, 'Not signed.'));
    releases.fails = true;
    await updater.download();
    expect(updater.problem, 'No connection.');
    releases.fails = false;
    download.error = null;
    await updater.download();
    expect((updater.phase, updater.problem), (UpdatePhase.ready, null));
  });

  test('keeps the file when the person says no to Android', () async {
    installer.isAllowed = false;
    await updater.download();
    await updater.restart();
    expect((updater.phase, updater.problem), (UpdatePhase.ready, null));
    expect((quits, download.update.isDeleted), (0, false));
    installer.isAllowed = true;
    await updater.restart();
    expect((installer.installs, quits), (2, 1));
  });

  test('stays open and deletes the file when installing fails', () async {
    installer.error = const UpdateException('No libsecret.');
    await updater.download();
    await updater.restart();
    expect(quits, 0);
    expect(download.update.isDeleted, isTrue);
    expect(
      (updater.phase, updater.problem),
      (UpdatePhase.idle, 'No libsecret.'),
    );
  });

  group('during a call', () {
    late List<String> log;
    late _FakeReturn back;

    setUp(() async {
      log = [];
      back = _FakeReturn(calls, log);
      installer
        ..onInstall = (() => log.add('install'))
        ..onStart = () => log.add('start');
      updater = Updater(
        installed: const AppVersion(0, 2, 0),
        download: download,
        installer: installer,
        calls: calls.state,
        quit: () async => log.add('quit'),
        callReturn: back,
        source: releases,
      );
      calls.state.value = const CallState(phase: CallPhase.inCall);
      await updater.download();
    });

    test('leaves it as late as possible, and only once it is kept', () async {
      expect(log, isEmpty, reason: 'the download changes nothing');
      await updater.restart();
      expect(log, ['install', 'keep open', 'leave', 'start', 'quit']);
    });

    test('keeps what the person changed while it installed', () async {
      installer.onInstall = () => calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
      );
      await updater.restart();
      expect(log.first, 'keep muted');
    });

    test('waits if it can not come back to it', () async {
      back.isPossible = false;
      expect(updater.canRestart, isFalse);
      await updater.restart();
      expect(log, isEmpty);
    });

    test('stays in it when the update can not be unpacked', () async {
      installer.error = const UpdateException('No libsecret.');
      await updater.restart();
      expect(log, ['forget']);
      expect(calls.state.value.phase, CallPhase.inCall);
    });

    test('joins it again when the new version does not start', () async {
      installer.startError = const UpdateException('Not started.');
      await updater.restart();
      expect(log.sublist(3), ['start', 'forget', 'come back']);
      expect(updater.problem, 'Not started.');
    });

    test('says so if that fails too', () async {
      installer.startError = const UpdateException('Not started.');
      back.joinError = const ApiException(ApiProblem.offline, 'No answer.');
      await updater.restart();
      await pumpEventQueue();
      expect(updater.problem, contains('could not join it again. No answer.'));
    });

    test('goes on while Android asks', () async {
      installer.system = UpdateSystem.android;
      installer.onStart = () {
        log.add('start');
        calls.state.value = const CallState(
          phase: CallPhase.inCall,
          isMuted: true,
        );
        calls.state.value = const CallState();
      };
      installer.isAllowed = false;
      await updater.restart();
      expect(log, [
        'install',
        'keep open',
        'start',
        'keep muted',
        'keep nothing',
        'forget',
      ]);
      log.clear();
      calls.state.value = const CallState(phase: CallPhase.inCall);
      expect(log, isEmpty, reason: 'the person said no');
    });
  });
}
