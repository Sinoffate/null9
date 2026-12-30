import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../activity/windows_system.dart';
import 'microphone_access.dart';

/// Whether [error], from opening a camera, means that the system does not let Null9 use one.
bool isCameraBlocked(Object error) =>
    '$error'.contains('NotAllowedError') ||
    Platform.isWindows && isBlockedByWindows(readUserRegistry);

/// Whether the person turned cameras off in the settings of Windows, for every app or for
/// those that are not from its store. Windows only says that opening one failed.
bool isBlockedByWindows(String? Function(String key, String name) read) {
  const all =
      r'Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager'
      r'\ConsentStore\webcam';
  return [all, '$all\\NonPackaged'].any((key) => read(key, 'Value') == 'Deny');
}

/// Whether the system has a page to allow the camera, which [openCameraSettings] opens.
bool get hasCameraSettings => Platform.isWindows || Platform.isAndroid;

Future<bool> openCameraSettings() => Platform.isAndroid
    // The page about this app has all its permissions.
    ? const AndroidMicrophoneAccess().openSettings()
    : launchUrl(Uri.parse('ms-settings:privacy-webcam'));
