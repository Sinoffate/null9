import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../message_body/markup.dart' show withoutHiddenControls;
import '../message_body/web_link.dart';

/// What browsers are told about each page: nothing runs, and nothing comes from outside. It is
/// the second barrier. The first is that only [Html] writes into a page. The app puts the hash
/// of [_style] in place of STYLE. `tests/saved-pages/` tries this rule with browsers.
const pageRule =
    "default-src 'none'; img-src 'self'; media-src 'self'; "
    "style-src 'sha256-STYLE'; base-uri 'none'; form-action 'none'";

/// The only elements in a page. Never add one that loads or runs something: Firefox lets a
/// page run a script from its own folder whatever [pageRule] says.
enum Tag {
  main,
  nav,
  h1,
  h2,
  p,
  div,
  span,
  strong,
  em,
  code,
  pre,
  blockquote, //
  ul,
  ol,
  li,
  details,
  summary,
}

const _escapes = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#39;',
};

/// Part of a page. Nothing else can make one, so no text gets into a page as it was typed.
extension type const Html._(String code) {
  static const nothing = Html._('');

  /// [text] as text, whatever is in it.
  Html.text(String text) : code = _escaped(text);

  Html.tag(
    Tag tag,
    List<Html> children, {
    String? className,
    String? id,

    /// The number of an item in a list.
    int? value,

    /// For what people typed, which may be in a language that reads from the right.
    bool isTyped = false,
  }) : code =
           '<${tag.name}'
           '${isTyped ? ' dir="auto"' : ''}'
           '${_attribute('class', className)}'
           '${_attribute('id', id)}'
           '${_attribute('value', value)}'
           '>${children.join()}</${tag.name}>';

  /// Leads to a page on the web, without telling it where from. For anything but a plain web
  /// address, only the [children] are left.
  Html.link(Uri uri, List<Html> children)
    : code = parseWebLink('$uri') == null
          ? children.join()
          : '<a${_attribute('href', '$uri')} rel="noopener noreferrer">'
                '${children.join()}</a>';

  /// Leads to a file of the copy, or to a [part] of a page of it.
  Html.local(String address, List<Html> children, {String? part})
    : code =
          '<a${_attribute('href', part == null ? address : '$address#$part')}>'
          '${children.join()}</a>';

  /// Shows the picture at an address of [localAddress].
  Html.picture(
    String address, {
    required String name,
    required int width,
    required int height,
  }) : code =
           '<img${_attribute('src', address)}${_attribute('alt', name)}'
           '${_attribute('width', width)}${_attribute('height', height)}'
           ' loading="lazy">';

  /// Plays the file at an address of [localAddress].
  Html.player(String address, {required bool isVideo})
    : code =
          '<${isVideo ? 'video' : 'audio'} controls preload="none"'
          '${_attribute('src', address)}></${isVideo ? 'video' : 'audio'}>';

  static String _attribute(String name, Object? value) =>
      value == null ? '' : ' $name="${_escaped('$value')}"';

  static String _escaped(String text) =>
      withoutHiddenControls(text)
          .toWellFormed()
          .replaceAllMapped(RegExp('[&<>"\']'), (one) => _escapes[one[0]]!);
}

extension on String {
  /// With a sign in place of each half of a character, which no file can hold.
  String toWellFormed() => String.fromCharCodes([
    for (final rune in runes) rune >= 0xD800 && rune <= 0xDFFF ? 0xFFFD : rune,
  ]);
}

/// The address of a file in a [folder] of the copy, for a page beside that folder.
String localAddress(String folder, String name) =>
    '$folder/${Uri.encodeComponent(name).replaceAll("'", '%27')}';

/// A whole page. It looks light or dark like the system.
String pageOf({required String title, required List<Html> body}) =>
    '<!doctype html><html lang="en"><head><meta charset="utf-8">'
    '<meta http-equiv="Content-Security-Policy" content="$_rule">'
    '<meta name="referrer" content="no-referrer">'
    '<meta name="viewport" content="width=device-width">'
    '<title>${Html.text(title).code}</title><style>$_style</style></head>'
    '<body>${Html.tag(Tag.main, body).code}</body></html>\n';

final _rule = pageRule.replaceFirst(
  'STYLE',
  base64.encode(sha256.convert(utf8.encode(_style)).bytes),
);

const _style = '''
:root{color-scheme:light dark;--back:#fff;--text:#122022;--quiet:#4a5b5d;--link:#0b5a8f;--line:#c9d0d2;--box:#eff3f4}
@media(prefers-color-scheme:dark){:root{--back:#122022;--text:#e8efee;--quiet:#a5b3b3;--link:#9fd4ff;--line:#3a4a4b;--box:#1d2d2e}}
body{margin:0;background:var(--back);color:var(--text);font:17px/1.5 system-ui,sans-serif}
main{max-width:820px;margin:0 auto;padding:24px 16px 64px}
h1{font-size:28px;margin:0 0 16px}
h2{font-size:19px;margin:32px 0 16px;padding-bottom:6px;border-bottom:1px solid var(--line)}
p{margin:4px 0;white-space:pre-wrap;overflow-wrap:anywhere}
a{color:var(--link)}
nav{display:flex;flex-wrap:wrap;gap:4px 18px;margin-bottom:24px}
nav a:first-child{margin-right:auto}
.quiet{color:var(--quiet);font-size:15px}
.message{margin:0 0 18px;overflow-wrap:anywhere}
.message:target{outline:2px solid var(--link);outline-offset:6px}
.row{display:flex;justify-content:space-between;gap:16px;padding:10px 0;border-bottom:1px solid var(--line);overflow-wrap:anywhere}
.box{background:var(--box);border-radius:10px;padding:14px 16px;margin-top:20px}
.thread{margin:8px 0 0;padding-left:16px;border-left:2px solid var(--line)}
summary{cursor:pointer;color:var(--link)}
.thread .message{margin:14px 0}
img,video{display:block;max-width:100%;max-height:360px;width:auto;height:auto;border-radius:8px;margin:6px 0 2px}
audio{display:block;margin:6px 0 2px;max-width:100%}
pre{background:var(--box);border-radius:8px;padding:10px 12px;overflow-x:auto}
code{font-family:ui-monospace,monospace;font-size:15px}
blockquote{margin:6px 0;padding-left:12px;border-left:3px solid var(--line)}
ul,ol{margin:4px 0;padding-left:26px}
''';
