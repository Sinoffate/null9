import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../call/call_key_library.dart';
import '../call/call_service.dart';
import '../call/keys/updates.dart';
import '../start/call_return.dart';
import '../start/start_choice.dart';
import '../state/settings.dart';
import 'release_source.dart';
import 'update_checks.dart';
import 'update_download.dart';
import 'update_installer.dart';
import 'updater.dart';

/// The updater for this device. Null where the app can't update itself: on other
/// systems, when something else installed it, or without keys to check with.
Future<Updater?> makeUpdater(
  CallService calls,
  Settings settings, {
  CallReturn? callReturn,
}) async {
  final installed = (await loadPatchNotes()).first.version;
  final installer = switch (Platform.operatingSystem) {
    'linux' => LinuxInstaller.find(installed),
    'windows' => WindowsInstaller.find(),
    'android' => const AndroidInstaller(),
    _ => null,
  };
  if (installer == null) return null;
  final keys = await loadReleaseKeys(rootBundle);
  final testKeys = await loadReleaseKeys(rootBundle, forTests: true);
  if (keys.isEmpty && testKeys.isEmpty) return null;
  final download = UpdateDownload(
    system: installer.system,
    folder: getApplicationCacheDirectory,
    downloads: testUpdates?.resolve('download/'),
    isSigned: ({required list, required signature, required isTest}) async {
      await loadCallKeyLibrary();
      return isReleaseSigned(
        publicKeys: isTest ? testKeys : keys,
        signature: signature,
        list: list,
      );
    },
  );
  unawaited(download.cleanUp());
  return Updater(
    installed: installed,
    download: download,
    installer: installer,
    calls: calls.state,
    callReturn: callReturn,
    beforeRestart: (version) => settings.restartsAs('$version'),
    quit: () => ServicesBinding.instance.exitApplication(AppExitType.required),
  );
}

/// The public keys that came with the app: the owner's own, or [forTests] the one that
/// GitHub signs test versions with. Decision 0009 says why they must never mix.
Future<List<String>> loadReleaseKeys(
  AssetBundle bundle, {
  bool forTests = false,
}) async {
  final files = await AssetManifest.loadFromAssetBundle(bundle);
  final names = files.listAssets();
  return [
    for (final name in forTests ? const ['test'] : const ['main', 'backup'])
      if (names.contains('release-keys/$name.pub'))
        await bundle.loadString('release-keys/$name.pub', cache: false),
  ];
}
