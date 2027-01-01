import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/services.dart';

import 'findings.dart';

/// How this device gets to the internet. Null when the system does not say.
Future<Network?> networkNow() async {
  try {
    final system = ConnectivityPlatform.instance;
    return networkOf(
      await system.checkConnectivity().timeout(const Duration(seconds: 1)),
    );
  } on TimeoutException {
    return null;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// The system uses a cable before Wi-Fi, and Wi-Fi before mobile data.
Network? networkOf(List<ConnectivityResult> found) =>
    found.contains(ConnectivityResult.ethernet)
    ? Network.cable
    : found.contains(ConnectivityResult.wifi)
    ? Network.wifi
    : found.contains(ConnectivityResult.mobile)
    ? Network.mobile
    : null;

/// What to call the system in a copied result. The full text of the system could name the
/// computer or whoever built its kernel, so it is left out.
String systemInWords([String? name, String? version]) =>
    switch (name ?? Platform.operatingSystem) {
      'windows' => switch (RegExp(r'Build (\d+)')
          .firstMatch(version ?? Platform.operatingSystemVersion)) {
        final match? when int.parse(match[1]!) >= 22000 => 'Windows 11',
        _? => 'Windows 10',
        null => 'Windows',
      },
      'android' => 'Android',
      'linux' => 'Linux',
      _ => 'Another system',
    };
