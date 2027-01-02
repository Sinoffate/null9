import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'guest_mark.dart';
import 'guest_visit.dart';

/// "phone" or "device", for the one that the app runs on.
String get _device =>
    defaultTargetPlatform == TargetPlatform.android ? 'phone' : 'device';

/// What to say about a pass outside of its call.
({String title, String text}) wordsAfter(
  BuildContext context,
  GuestVisit visit,
) {
  final stay = visit.stay;
  final host = stay?.madeBy ?? '';
  final gone = visit.couldNotErase
      ? "Null9 could not erase the key for it from this $_device's key store. "
            'It tries again at the next start.'
      : 'This $_device has deleted its key for it.';
  if (visit.step == VisitStep.waiting) {
    return (
      title: 'You are still a guest in ${stay!.channelName}',
      text:
          'Until ${clockText(context, stay.expiresAt)}. Your microphone will be '
          'off.',
    );
  }
  return switch (visit.end) {
    null => (title: 'Guest pass', text: ''),
    VisitEnd.expired => (
      title: 'Your pass has ended',
      text:
          'You are out of the call. $gone For a longer stay, ask $host for an '
          'invite.',
    ),
    VisitEnd.expiredMeanwhile => (
      title: 'Your pass has ended',
      text: 'That was at ${clockText(context, stay!.expiresAt)}. $gone',
    ),
    VisitEnd.ended => (
      title: 'Your pass was ended',
      text:
          "You are out of the call. The link doesn't work any more."
          '${visit.couldNotErase ? ' $gone' : ''}',
    ),
    VisitEnd.alone => (
      title: 'The call has ended for you',
      text:
          "Everyone from ${stay!.serverName} has left, and a guest can't stay "
          'alone. $gone',
    ),
    VisitEnd.left => (
      title: 'You have left the call',
      text: [
        if (visit.stillWorks ?? false)
          'The link still works. Whoever opens it first gets in.'
        else
          'Your pass is used up. To come back, ask $host for a new one.',
        if (visit.couldNotErase) gone,
      ].join(' '),
    ),
  };
}
