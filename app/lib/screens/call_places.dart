import 'package:material_ui/material_ui.dart';

import '../hotkeys/hotkeys.dart';
import '../big_screen/pick.dart';
import '../guests/other_call.dart';
import '../places/people_places.dart';
import '../recording/recordings.dart';
import '../run_timer/open_run.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../sleep_timer/sleep_timer.dart';
import '../tabletop/call_table.dart';
import '../stream_log/stream_summary.dart';
import '../whispers/whispers.dart';
import 'call_bar.dart';
import 'parts.dart';
import '../ui/in_reach.dart';
import '../ui/phone_sheet.dart';

/// Leads from the windows about a call to the rest of the app.
class CallPlaces extends InheritedWidget {
  const CallPlaces({
    super.key,
    required this.session,
    required this.priority,
    required this.recordings,
    required this.whispers,
    required this.settings,
    this.people,
    required this.sleepTimer,
    required this.openRun,
    required this.hotkeys,
    required this.openCall,
    required this.openVerified,
    required this.openSound,
    required this.watch,
    required this.openWatched,
    required this.openStream,
    required this.watchTerminal,
    required this.table,
    required this.openTable,
    required this.openEvent,
    required this.openSummary,
    required this.sheet,
    this.guestCall,
    required super.child,
  });

  final Session session;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final Settings settings;
  final SleepTimer sleepTimer;

  /// The run timer of this person. Null for a guest, who has none.
  final OpenRun? openRun;

  /// Null where the system has none, as on a phone.
  final Hotkeys? hotkeys;

  /// Where this person hears the others from. Null where they can't choose it, such as for
  /// a guest.
  final PeoplePlaces? people;

  /// Null on a phone.
  final Whispers? whispers;

  /// Shows the channel of the call.
  final VoidCallback openCall;

  /// Shows everyone that the person verified.
  final VoidCallback openVerified;

  /// Shows the settings of the microphone.
  final VoidCallback openSound;

  /// Shows what someone shares in a channel, and starts to watch it if needed.
  final void Function(String channelId, String userId) watch;

  /// Shows what this person watches already.
  final VoidCallback openWatched;

  /// Shows a stream with its chat.
  final void Function(String streamId) openStream;

  /// Shows the terminal that someone shows in the call, and starts to watch it if needed.
  final void Function(String channelId, String userId) watchTerminal;

  /// Shows an event on the server on screen.
  final void Function(String eventId) openEvent;

  /// Shows how a stream of this person went.
  final void Function(StreamSummary summary) openSummary;

  /// What a phone opens above the call panel. A window that fills the screen has its own.
  final PhoneSheet sheet;

  /// The dice and turns of the call.
  final CallTable table;

  /// Shows them.
  final VoidCallback openTable;

  /// The call that this person is in as a guest somewhere else, for the bottom of a phone.
  final CallLine? guestCall;

  static CallPlaces of(BuildContext context) => maybeOf(context)!;

  static CallPlaces? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CallPlaces>();

  /// The same places for [child] on a page above the app, which [leave] closes before it
  /// opens one of them.
  CallPlaces above({
    required PhoneSheet sheet,
    required void Function(VoidCallback open) leave,
    required Widget child,
  }) => CallPlaces(
    sheet: sheet,
    session: session,
    priority: priority,
    recordings: recordings,
    whispers: whispers,
    settings: settings,
    people: people,
    sleepTimer: sleepTimer,
    openRun: openRun,
    hotkeys: hotkeys,
    table: table,
    guestCall: guestCall,
    openCall: () => leave(openCall),
    openTable: () => leave(openTable),
    openSound: () => leave(openSound),
    openVerified: () => leave(openVerified),
    watch: (channelId, userId) => leave(() => watch(channelId, userId)),
    openWatched: () => leave(openWatched),
    openStream: (id) => leave(() => openStream(id)),
    watchTerminal: (channelId, userId) =>
        leave(() => watchTerminal(channelId, userId)),
    openEvent: (id) => leave(() => openEvent(id)),
    openSummary: (summary) => leave(() => openSummary(summary)),
    child: child,
  );

  /// The same places for [child], which stands in another window.
  CallPlaces around(Widget child) =>
      above(sheet: sheet, leave: (open) => open(), child: child);

  @override
  bool updateShouldNotify(CallPlaces old) => session != old.session;
}

/// A page with work that is lost when it closes. It gives [CallPlaces.above] a way to leave
/// that asks.
abstract interface class KeepsWork {}

/// Opens a window that can use [CallPlaces], in place of the open one if [replaces]. Answers with
/// what it closes with.
///
/// With [keepsCall], the buttons of the call can still be pressed beside it, and only the
/// window itself closes it.
Future<T?> showCallWindow<T>(
  BuildContext context,
  Widget window, {
  bool replaces = false,

  /// Whether a click beside it closes it.
  bool closesBeside = true,
  bool keepsCall = false,
}) {
  final places = CallPlaces.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  void leave(VoidCallback open) {
    // What is on such a page asks first, before it closes.
    navigator.popUntil((route) => route.isFirst || route is KeepsWork);
    open();
  }

  if (replaces) navigator.pop();
  Widget build(BuildContext _) => _WindowSheet(
    builder: (sheet) => places.above(sheet: sheet, leave: leave, child: window),
  );
  if (keepsCall) {
    return navigator.push(
      InReachRoute<T>(context: navigator.context, builder: build),
    );
  }
  return showDialog<T>(
    context: navigator.context,
    barrierDismissible: closesBeside,
    builder: build,
  );
}

/// Gives a window a [PhoneSheet]. "Back" closes that first.
class _WindowSheet extends StatefulWidget {
  const _WindowSheet({required this.builder});

  final Widget Function(PhoneSheet sheet) builder;

  @override
  State<_WindowSheet> createState() => _WindowSheetState();
}

class _WindowSheetState extends State<_WindowSheet> {
  final _sheet = PhoneSheet();

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sheet,
    builder: (_, child) => PopScope(
      canPop: !_sheet.isOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _sheet.close();
      },
      child: child!,
    ),
    child: widget.builder(_sheet),
  );
}

/// A window about the call. On a phone it fills the screen, above the call's buttons.
class CallWindow extends StatelessWidget {
  const CallWindow({
    super.key,
    required this.title,
    this.children = const [],
    this.list,
    this.close,
    this.before,
    this.actions = const [],
    this.width = 480,
  });

  final String title;
  final List<Widget> children;

  /// Something long that scrolls by itself, in place of [children].
  final Widget? list;

  /// What the button that only closes this is called. A phone has the arrow for it.
  final String? close;

  /// A button that stands apart from [actions].
  final Widget? before;

  /// The one to press is the last.
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final heading = Semantics(
      header: true,
      child: Text(title, style: windowTitle(context)),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: children,
    );
    if (MediaQuery.sizeOf(context).width < phoneWidth) {
      final buttons = [...actions.reversed, ?before];
      final all = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: buttons,
      );
      // Large text and the keyboard need the room for what is above.
      final isTyping = MediaQuery.viewInsetsOf(context).bottom > 0;
      final scrolls = hasLargeText(context) || isTyping;
      return Dialog.fullscreen(
        backgroundColor: palette.main,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: PhoneSheetPlace(
                  sheet: CallPlaces.of(context).sheet,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 20, 0),
                        child: Row(
                          spacing: 8,
                          children: [
                            IconButton(
                              tooltip: 'Back',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back),
                            ),
                            Expanded(child: heading),
                          ],
                        ),
                      ),
                      Expanded(
                        child: switch (list) {
                          final list? => Padding(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                            child: list,
                          ),
                          null => ListView(
                            padding: const EdgeInsets.all(20),
                            children: [
                              body,
                              if (scrolls && buttons.isNotEmpty) ...[
                                const SizedBox(height: 24),
                                all,
                              ],
                            ],
                          ),
                        },
                      ),
                      if ((!scrolls || list != null) && buttons.isNotEmpty)
                        Padding(padding: const EdgeInsets.all(20), child: all),
                    ],
                  ),
                ),
              ),
              CallBarBelow(isTyping: isTyping),
            ],
          ),
        ),
      );
    }
    final right = [
      if (close case final close?)
        Careful(
          child: OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: Text(close),
          ),
        ),
      ...actions,
    ];
    // Behind another window, its edges would look like part of that one.
    final width = LargeForm.of(context) ? 700.0 : this.width;
    return Visibility.maintain(
      visible: ModalRoute.isCurrentOf(context) ?? true,
      child: AlertDialog(
        scrollable: list == null,
        title: Row(
          spacing: 12,
          children: [
            Expanded(child: heading),
            if (close == null || !LargeForm.of(context))
              CloseButtonOf(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
              ),
          ],
        ),
        content: SizedBox(
          width: width,
          height: list == null ? null : 760,
          child: list ?? body,
        ),
        actions: before == null && right.isEmpty
            ? null
            : [
                SizedBox(
                  width: width,
                  child: Wrap(
                    alignment: before == null
                        ? WrapAlignment.end
                        : WrapAlignment.spaceBetween,
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      ?before,
                      Wrap(spacing: 10, runSpacing: 10, children: right),
                    ],
                  ),
                ),
              ],
      ),
    );
  }
}

/// The call's buttons, for the bottom of a window that fills the screen. Needs [CallPlaces].
class CallBarBelow extends StatelessWidget {
  const CallBarBelow({super.key, this.isTyping = false, this.isLow = false});

  /// See [CallBar]. A [Dialog] hides the keyboard from what is in it, so ask above it.
  final bool isTyping;
  final bool isLow;

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final bar = ListenableBuilder(
      listenable: places.session,
      builder: (_, _) => CallBar(
        session: places.session,
        priority: places.priority,
        recordings: places.recordings,
        settings: places.settings,
        whispers: places.whispers,
        onOpen: places.openCall,
        onWatch: places.openWatched,
        isPhone: true,
        isTyping: isTyping,
        isLow: isLow,
        isCallOpen: false,
      ),
    );
    final guestCall = places.guestCall;
    if (guestCall == null) return bar;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bar,
        guestCall(context, isTyping: isTyping || isLow),
      ],
    );
  }
}

/// Text with some of it in bold: [Strong] parts among plain ones.
class MixedText extends StatelessWidget {
  const MixedText(this.parts, {super.key, this.style});

  /// Each is a [String] or a [Strong].
  final List<Object> parts;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final part in parts)
          switch (part) {
            Strong(:final text) => TextSpan(
              text: text,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            _ => TextSpan(text: '$part'),
          },
      ],
    ),
    style: style ?? const TextStyle(fontSize: 16, height: 1.5),
  );
}

class Strong {
  const Strong(this.text);

  final String text;

  @override
  String toString() => text;
}
