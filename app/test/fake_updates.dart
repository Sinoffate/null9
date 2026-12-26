import 'dart:async';
import 'dart:io';

import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/update_installer.dart';

class FakeUpdate implements CheckedUpdate {
  bool isDeleted = false;
  Exception? deleteError;

  @override
  AppVersion get version => const AppVersion(9, 0, 0);
  @override
  File get file => throw UnimplementedError();
  @override
  Stream<List<int>> read() => const Stream.empty();
  @override
  Future<void> delete() async {
    isDeleted = true;
    if (deleteError case final error?) throw error;
  }
}

class FakeDownload implements UpdateDownload {
  final update = FakeUpdate();
  UpdateException? error;
  List<AppVersion>? asked;

  /// Holds the download back halfway until it completes.
  Completer<void>? hold;

  @override
  Future<CheckedUpdate> fetch(
    List<AppVersion> releases, {
    required AppVersion installed,
    void Function(double part)? onProgress,
  }) async {
    asked = releases;
    if (error case final error?) throw error;
    if (hold case final hold?) {
      onProgress?.call(0.5);
      await hold.future;
    }
    onProgress?.call(1);
    return update;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeInstaller implements UpdateInstaller {
  Exception? error;
  int installs = 0;
  int starts = 0;

  /// Runs while it installs.
  void Function()? onInstall;

  @override
  UpdateSystem get system => UpdateSystem.linux;

  @override
  Future<void> install(CheckedUpdate update) async {
    if (error case final error?) throw error;
    installs++;
    onInstall?.call();
  }

  @override
  Future<void> start(CheckedUpdate update) async => starts++;
}
