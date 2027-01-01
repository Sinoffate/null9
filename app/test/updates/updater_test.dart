import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/updater.dart';

import '../fake_call_service.dart';
import '../fake_releases.dart';
import '../fake_updates.dart';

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

  test('waits until a call ends', () async {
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
}
