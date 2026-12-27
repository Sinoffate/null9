import 'package:material_ui/material_ui.dart';

import '../call/stream_details.dart';
import '../call/watching.dart';
import '../screens/watch_parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'hover_panel.dart';

/// Shows how the connection of a stream does, and who watches it.
class StreamDetailsButton extends StatelessWidget {
  const StreamDetailsButton({
    super.key,
    required this.sharer,
    required this.measure,
    this.viewers,
    this.showsCount = false,
    this.colour,
    this.onHold,
  });

  /// Who shares. Null for this person.
  final String? sharer;

  /// Runs when the details open. Gives null where they can't be measured.
  final Stream<StreamDetails?>? Function() measure;

  /// Null where nobody knows who watches.
  final StreamViewers? viewers;

  /// Whether the number of viewers stands beside the icon.
  final bool showsCount;
  final Color? colour;

  /// Hears whether the details are open.
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) => HoverPanel(
    label: viewers == null
        ? 'Connection details'
        : 'Connection details and viewers',
    icon: Icons.info_outline,
    text: showsCount ? viewersInWords(viewers!.viewersNow().length) : null,
    colour: colour,
    onOpen: onHold,
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Connection(sharer: sharer, measure: measure),
        if (viewers case final viewers?) ...[
          Divider(height: 25, color: context.palette.line),
          viewers,
        ],
      ],
    ),
  );
}

const _heading = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);

/// Everyone who watches a stream, kept up to date.
class StreamViewers extends StatelessWidget {
  const StreamViewers({
    super.key,
    required this.session,
    required this.viewersNow,
  });

  final Session session;
  final List<ShareDevice> Function() viewersNow;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.calls.watching.state,
    builder: (context, _) {
      final viewers = viewersNow();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(viewersInWords(viewers.length), style: _heading),
          ),
          if (viewers.isNotEmpty)
            ViewerRows(checks: session.codeChecks, viewers: viewers),
        ],
      );
    },
  );
}

class _Connection extends StatefulWidget {
  const _Connection({required this.sharer, required this.measure});

  final String? sharer;
  final Stream<StreamDetails?>? Function() measure;

  @override
  State<_Connection> createState() => _ConnectionState();
}

class _ConnectionState extends State<_Connection> {
  late final _details = widget.measure();

  @override
  Widget build(BuildContext context) {
    final isMine = widget.sharer == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: const Text('Connection', style: _heading),
        ),
        const SizedBox(height: 6),
        if (_details == null)
          const _Words(
            'Null9 can\'t measure what you share on this system yet.',
          )
        else
          StreamBuilder(
            stream: _details,
            builder: (context, news) => switch (news.data) {
              final details? => _Numbers(
                details: details,
                sharer: widget.sharer,
              ),
              null when news.connectionState == ConnectionState.waiting =>
                const _Words('Measuring'),
              null => _Words(
                isMine
                    ? 'Nothing is sent now. Your screen is sent only while '
                          'someone watches.'
                    : 'No picture arrives now.',
              ),
            },
          ),
      ],
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.text, {this.colour});

  final String text;
  final Color? colour;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 14,
      height: 1.4,
      color: colour ?? context.palette.muted,
    ),
  );
}

class _Numbers extends StatelessWidget {
  const _Numbers({required this.details, required this.sharer});

  final StreamDetails details;
  final String? sharer;

  static String _data(int kbps) =>
      kbps < 1000 ? '$kbps kbps' : '${(kbps / 1000).toStringAsFixed(1)} Mbps';

  static String _share(double part) {
    final percent = part * 100;
    if (percent == 0) return '0%';
    return percent < 0.1
        ? 'Less than 0.1%'
        : '${percent.toStringAsFixed(percent < 10 ? 1 : 0)}%';
  }

  static String _time(Duration time) =>
      time.inMilliseconds < 1 ? 'Less than 1 ms' : '${time.inMilliseconds} ms';

  String get _advice {
    final isMine = details.isMine;
    return switch (details.trouble) {
      StreamTrouble.loss when isMine =>
        'Parts of what you send get lost on the way to the server, so the '
            'picture can stutter for everyone. A network cable often helps.',
      StreamTrouble.loss =>
        'Parts of the stream get lost on the way to you, so it can stutter. '
            'A network cable often helps.',
      StreamTrouble.slowConnection =>
        'Your connection can\'t carry more, so the picture is simpler than '
            'you chose.',
      StreamTrouble.slowDevice when isMine =>
        'This device is too busy to send all of the picture. Share fewer '
            'pictures per second, or close other programs.',
      StreamTrouble.slowDevice =>
        'This device is too busy to show every picture. Closing other '
            'programs can help.',
      StreamTrouble.delay =>
        'The way to the server and back takes long, so the picture comes late.',
      null when isMine => 'Your connection to the server looks fine.',
      null =>
        'Your connection to the server looks fine. If the picture stutters, '
            'the cause is probably on ${sharer!}\'s side.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final StreamDetails(
      :width,
      :height,
      :frameRate,
      :kbps,
      :codec,
      :usesHardware,
      :roundTrip,
      :held,
      :lost,
    ) = details;
    const unknown = 'Measuring';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Words(
          _advice,
          colour: details.trouble == null ? null : context.palette.warning,
        ),
        const SizedBox(height: 8),
        for (final (name, value) in [
          (
            'Picture size',
            width == null || height == null ? unknown : '$width × $height',
          ),
          ('Pictures per second', frameRate?.round().toString() ?? unknown),
          (
            details.isMine ? 'Data sent' : 'Data received',
            kbps == null ? unknown : _data(kbps),
          ),
          (
            'Delay to the server and back',
            roundTrip == null ? unknown : _time(roundTrip),
          ),
          if (held != null) ('Held back to play evenly', _time(held)),
          ('Lost on the way', lost == null ? unknown : _share(lost)),
          if (codec != null)
            (
              'Codec',
              switch (usesHardware) {
                true => '$codec, on graphics hardware',
                false => '$codec, on the processor',
                null => codec,
              },
            ),
        ])
          _Row(name: name, value: value),
        if (frameRate != null && frameRate < 15 && details.trouble == null) ...[
          const SizedBox(height: 6),
          const _Words('Fewer pictures are normal while little moves.'),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.name, required this.value});

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      // The value goes below the name where both don't fit, as with large text.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        children: [
          Text(
            name,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ),
  );
}
