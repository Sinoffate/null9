import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/person_menu.dart';
import '../state/call_volumes.dart';
import '../state/session.dart';
import '../stream_details/person_connection.dart';
import '../theme/palette.dart';
import 'menu_gestures.dart';

/// What can be done about someone else in the call in [channel], and how loud they are,
/// behind a right click or a long press.
class CallerMenu extends StatefulWidget {
  /// On [child]. With [opensOnTap], a click on it does the same.
  const CallerMenu({
    super.key,
    required this.session,
    required this.userId,
    required this.channel,
    required this.volumes,
    this.before = const [],
    this.opensOnTap = false,
    required Widget this.child,
  }) : builder = null;

  /// On what [builder] makes, which places a button for the same menu.
  const CallerMenu.withButton({
    super.key,
    required this.session,
    required this.userId,
    required this.channel,
    required this.volumes,
    required Widget Function(Widget button) this.builder,
    this.before = const [],
  }) : child = null,
       opensOnTap = false;

  final Session session;
  final String userId;
  final Channel channel;
  final CallVolumes volumes;

  /// More entries, above the others.
  final List<Widget> before;
  final bool opensOnTap;
  final Widget? child;
  final Widget Function(Widget button)? builder;

  @override
  State<CallerMenu> createState() => _CallerMenuState();
}

class _CallerMenuState extends State<CallerMenu> {
  final _controller = MenuController();
  final _anchor = GlobalKey();

  void _openAt(Offset position) {
    final box = _anchor.currentContext!.findRenderObject()! as RenderBox;
    _controller.open(position: box.globalToLocal(position));
  }

  @override
  Widget build(BuildContext context) {
    final menu = PersonMenu(
      key: _anchor,
      session: widget.session,
      userId: widget.userId,
      call: widget.channel,
      controller: _controller,
      before: [
        // It is about the server on screen.
        if (widget.session.seesConnections &&
            widget.session.channelHere(widget.channel.id) != null)
          PersonConnection(
            session: widget.session,
            channelId: widget.channel.id,
            userId: widget.userId,
          ),
        ...widget.before,
        PersonVolume(
          volumes: widget.volumes,
          userId: widget.userId,
          name: widget.session.nameIn(widget.channel.id, widget.userId),
        ),
      ],
      child: widget.child,
    );
    return MenuGestures(
      onOpen: _openAt,
      onTap: widget.opensOnTap ? _openAt : null,
      child:
          widget.builder?.call(menu) ??
          // Screen readers find an open menu below the nearest container.
          Semantics(container: true, child: menu),
    );
  }
}

/// How loud someone is for this person alone, as an entry of a menu.
class PersonVolume extends StatefulWidget {
  const PersonVolume({
    super.key,
    required this.volumes,
    required this.userId,
    required this.name,
  });

  final CallVolumes volumes;
  final String userId;
  final String name;

  @override
  State<PersonVolume> createState() => _PersonVolumeState();
}

class _PersonVolumeState extends State<PersonVolume> {
  static String _inWords(double volume) => '${(volume * 100).round()}%';

  void _change(double volume) =>
      setState(() => widget.volumes.change(widget.userId, volume));

  void _keep() => widget.volumes.keep(widget.userId);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final volume = widget.volumes.of(widget.userId);
    final style = TextStyle(fontSize: 15, color: palette.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 0),
      child: SizedBox(
        width: 240,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The slider says both.
            ExcludeSemantics(
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Text(
                      'Volume for you',
                      style: style.copyWith(color: palette.text),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text(_inWords(volume), style: style),
                  ),
                ],
              ),
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: MergeSemantics(
                    child: Semantics(
                      label: 'Volume of ${widget.name}, for you',
                      child: SliderTheme(
                        data: const SliderThemeData(
                          trackHeight: 4,
                          thumbShape: RoundSliderThumbShape(
                            enabledThumbRadius: 8,
                          ),
                          overlayShape: RoundSliderOverlayShape(
                            overlayRadius: 16,
                          ),
                          // Dots for its steps would only be noise.
                          tickMarkShape: RoundSliderTickMarkShape(
                            tickMarkRadius: 0,
                          ),
                          // In line with the words above.
                          padding: EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: Slider(
                          value: volume,
                          max: CallVolumes.loudest,
                          divisions: 20,
                          semanticFormatterCallback: _inWords,
                          onChanged: _change,
                          onChangeEnd: (_) => _keep(),
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Back to normal volume',
                  iconSize: 20,
                  color: palette.muted,
                  onPressed: volume == 1
                      ? null
                      : () {
                          _change(1);
                          _keep();
                        },
                  icon: const Icon(Icons.restart_alt),
                ),
              ],
            ),
            ListenableBuilder(
              listenable: widget.volumes.changes,
              builder: (context, _) => switch (widget.volumes.everyone) {
                1 => const SizedBox.shrink(),
                final everyone => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    everyone == 0
                        ? 'The game that runs turns everyone off.'
                        : 'The game that runs turns everyone down to '
                              '${_inWords(everyone)}.',
                    style: style,
                  ),
                ),
              },
            ),
          ],
        ),
      ),
    );
  }
}
