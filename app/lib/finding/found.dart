import 'package:flutter/foundation.dart';

import '../help/answers.dart';
import '../permissions/navigation.dart';
import '../screens/settings_view.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'app_settings.dart';
import 'finder.dart';
import 'mark.dart';
import 'server_settings_words.dart';
import 'setting.dart';

/// What the search of the settings can show, as it is here and now.
class Found extends Findable {
  const Found(
    super.name, {
    super.words,
    required this.place,
    required this.open,
    this.isPage = false,
    this.isAnswer = false,
  }) : whyNot = null,
       isDevice = false;

  const Found.missing(
    super.name, {
    super.words,
    required this.place,
    required String this.whyNot,
    required this.isDevice,
  }) : open = null,
       isPage = false,
       isAnswer = false;

  /// The page it is on, or the group of an answer.
  final String place;
  final bool isPage;

  /// Whether it is an answer of the help.
  final bool isAnswer;

  /// Null for what can't be used here.
  final VoidCallback? open;

  /// Why it can't.
  final String? whyNot;

  /// Whether that is because of this device.
  final bool isDevice;
}

/// What fits [query], under the headings of the results. Of settings and help, the one with
/// the best result comes first.
List<(String, List<Found>)> findUnder(String query, List<Found> all) {
  final found = bestFor(
    query,
    all,
    also: (one) => one.isPage || one.isAnswer ? '' : one.place,
  );
  final here = {
    for (final one in found)
      if (one.open != null) one.name,
  };
  final missing = <Found>[];
  for (final one in found) {
    // One of the pages with it is there.
    if (one.open == null && here.add(one.name)) missing.add(one);
  }
  final there = [...found.where((one) => one.open != null)];
  final settings = ('Settings', [...there.where((one) => !one.isAnswer)]);
  final help = ('Help', [...there.where((one) => one.isAnswer)]);
  return [
    ...there.firstOrNull?.isAnswer ?? false
        ? [help, settings]
        : [settings, help],
    (
      missing.every((one) => one.isDevice) ? 'Not on this device' : 'Not here',
      missing,
    ),
  ].where((group) => group.$2.isNotEmpty).toList();
}

/// The answers in [groups].
List<Found> foundInHelp(
  List<(HelpGroup, List<HelpAnswer>)> groups,
  void Function(HelpAnswer answer) open,
) => [
  for (final (group, answers) in groups)
    for (final answer in answers)
      Found(
        answer.name,
        words: answer.words,
        place: group.title,
        isAnswer: true,
        open: () => open(answer),
      ),
];

/// Everything in Null9's own settings.
List<Found> foundInApp({
  required Settings settings,
  required String? serverName,
  required bool Function(SettingsPage page) isThere,
  required void Function(SettingsPage page, [SettingMark? mark]) open,
}) {
  (String, bool)? whyNot(On on, From from) {
    if (!on.isHere) return (on.reason, true);
    final needed = switch (from) {
      From.next when !settings.triesNext => 'Try what is coming in 0.5.0',
      From.later when !settings.triesLater => 'Try what comes after 0.5.0',
      _ => null,
    };
    return needed == null
        ? null
        : ('Turn on "$needed" under "${updatesPage.title}".', false);
  }

  final all = <Found>[];
  for (final part in appPages) {
    final title = part.page.title;
    final isPageThere = isThere(part.page);
    final whyNoPage = isPageThere
        ? null
        : whyNot(part.on, part.from) ??
              (part.needsServer && serverName != null
                  ? ('$serverName needs an update first.', false)
                  : null);
    void add(
      String name,
      String words,
      (String, bool)? why,
      VoidCallback open, {
      bool isPage = false,
    }) {
      if (why case (final reason, final isDevice)) {
        // Only test versions have the switches, so nothing else speaks of them.
        if (!isDevice && !settings.isTestVersion) return;
        all.add(
          Found.missing(
            name,
            words: words,
            place: title,
            whyNot: reason,
            isDevice: isDevice,
          ),
        );
      } else if (isPageThere) {
        all.add(
          Found(name, words: words, place: title, open: open, isPage: isPage),
        );
      }
    }

    add(title, part.words, whyNoPage, () => open(part.page), isPage: true);
    for (final setting in part.settings) {
      add(
        setting.name,
        setting.words,
        whyNoPage ?? whyNot(setting.on, setting.from),
        () => open(part.page, SettingMark(setting, part.settings)),
      );
    }
  }
  // Pages first, where they fit as well as a setting.
  return [
    ...all.where((one) => one.isPage),
    ...all.where((one) => !one.isPage),
  ];
}

/// Everything in the settings of the open server that the person may change. Nothing hints at
/// the rest.
List<Found> foundOnServer({
  required Session session,
  required void Function(ServerPlace place, [SettingMark? mark]) open,
}) {
  final parts = [
    for (final part in serverParts)
      if (session.mayOpen(part.place)) part,
  ];
  return [
    for (final part in parts)
      Found(
        session.titleOf(part.place),
        words: part.words,
        place: session.titleOf(part.place),
        isPage: true,
        open: () => open(part.place),
      ),
    for (final part in parts)
      for (final setting in part.settings)
        if (setting.may(session))
          Found(
            setting.name,
            words: setting.words,
            place: session.titleOf(part.place),
            open: () => open(part.place, SettingMark(setting, part.settings)),
          ),
  ];
}
