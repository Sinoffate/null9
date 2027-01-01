import 'package:flutter/foundation.dart';

import '../message_body/web_link.dart';
import '../own_login/models.dart';
import 'models.dart';

/// Control characters, those that turn text around, and those without a picture. The
/// server's own list is in `server/src/text.rs`.
final hiddenCharacters = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5'
  r'\u180B-\u180F\u200B\u200E\u200F\u2028-\u202E\u2060-\u206F\u2800\u3164'
  r'\uFE00-\uFE0D\uFEFF\uFFA0\uFFF0-\uFFFC\u{13430}-\u{13442}\u{16FE4}'
  r'\u{1BCA0}-\u{1BCA3}\u{1D159}\u{1D173}-\u{1D17A}\u{E0000}-\u{E0FFF}]',
  unicode: true,
);

/// Who runs a server and what they ask of people, in their own words.
///
/// The server checks these too, but a changed one could send anything. What can't be
/// shown honestly counts as missing, and nothing is shortened: half an address can look
/// like a working one.
@immutable
class HostInfo {
  const HostInfo({
    this.name,
    this.contact,
    this.youngestAge,
    this.privacy,
    this.needsSetup = false,
    this.loginService,
  });

  /// Reads the server's answer, whatever it is.
  factory HostInfo.read(Object? answer) {
    if (answer is! Json) return nothing;
    return HostInfo(
      name: _line(answer['host_name'], 60),
      contact: _line(answer['host_contact'], 200),
      youngestAge: switch (answer['youngest_age']) {
        final int age when age >= 1 && age <= 99 => age,
        _ => null,
      },
      privacy: switch (_line(answer['privacy_url'], 500)) {
        final address? => switch (parseWebLink(address)) {
          final link? when link.isScheme('https') => link,
          _ => null,
        },
        null => null,
      },
      needsSetup: answer['needs_setup'] == true,
      loginService: LoginService.read(answer['login_service']),
    );
  }

  /// A server that does not say.
  static const nothing = HostInfo();

  final String? name;
  final String? contact;

  /// Never filled in when the server gives none. The app states it, and asks nobody for
  /// their age.
  final int? youngestAge;

  /// Always `https`.
  final Uri? privacy;

  /// Whether nobody has an account there yet, so that whoever has its setup code can make
  /// the first.
  final bool needsSetup;

  /// Where people can sign in with the login that they have for everything there. Null from a
  /// server without one, or an older one.
  final LoginService? loginService;

  bool get saysNothing =>
      name == null && contact == null && youngestAge == null && privacy == null;

  static String? _line(Object? value, int longest) {
    if (value is! String) return null;
    final line = value.trim();
    final isFine =
        line.isNotEmpty &&
        line.runes.length <= longest &&
        !hiddenCharacters.hasMatch(line);
    return isFine ? line : null;
  }
}
