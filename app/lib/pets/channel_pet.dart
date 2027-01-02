import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../interfaces/app_interface.dart';
import '../permissions/ranks.dart';
import '../screens/call_places.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'pet_card.dart';
import 'pet_drawing.dart';
import 'pet_picture.dart';

/// The pet of a voice channel, on the page of that channel. Takes no room if there is none,
/// or if this person does not want to see it.
class ChannelPet extends StatelessWidget {
  const ChannelPet({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final settings = CallPlaces.of(context).settings;
    return ListenableBuilder(
      listenable: Listenable.merge([session, settings]),
      builder: (context, _) {
        final pet = session.channelOf(channel.id)?.pet;
        if (pet == null ||
            !session.triesLater ||
            !settings.showsPets ||
            // They have creatures of their own.
            chosenInterface(settings) != null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, box) => box.maxHeight == 0
              ? const SizedBox.shrink()
              : _StandingPet(
                  pet: pet,
                  people: session.callers(channel.id).keys.toSet(),
                  isInCall: session.callChannel?.id == channel.id,
                  hasRoomBeside: box.maxWidth >= 420,
                  onPressed: () => unawaited(
                    showPetCard(context, session, settings, channel.id),
                  ),
                ),
        );
      },
    );
  }
}

class _StandingPet extends StatefulWidget {
  const _StandingPet({
    required this.pet,
    required this.people,
    required this.isInCall,
    required this.hasRoomBeside,
    required this.onPressed,
  });

  final Pet pet;

  /// Who is in the channel, by their ids.
  final Set<String> people;

  /// Whether this person is, which the server may not have said yet.
  final bool isInCall;

  /// Whether what it says has room beside it, and not only in place of its name.
  final bool hasRoomBeside;
  final VoidCallback onPressed;

  @override
  State<_StandingPet> createState() => _StandingPetState();
}

class _StandingPetState extends State<_StandingPet>
    with WidgetsBindingObserver {
  /// Runs while it looks up.
  Timer? _look;

  /// What it says about a game night, while it looks up.
  String? _news;

  bool get _isAwake => widget.people.isNotEmpty || widget.isInCall;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(_StandingPet old) {
    super.didUpdateWidget(old);
    final before = old.pet, now = widget.pet;
    if (now.kind != before.kind || now.gameNights < before.gameNights) {
      // Another one.
      return _rest();
    }
    if (now.gameNights > before.gameNights) {
      final hasGrown = petStage(now.gameNights) > petStage(before.gameNights);
      _lookUp(
        const Duration(seconds: 10),
        news:
            'Game night ${now.gameNights}'
            '${hasGrown ? '. ${now.name} has grown' : ''}',
      );
    } else if (_news == null &&
        widget.people.difference(old.people).isNotEmpty) {
      _lookUp(const Duration(seconds: 2));
    }
  }

  /// Only while someone can see it. Does not build it again by itself.
  void _lookUp(Duration time, {String? news}) {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _look?.cancel();
    _news = news;
    _look = Timer(time, () => setState(_rest));
  }

  void _rest() {
    _look?.cancel();
    _look = null;
    _news = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _look != null) setState(_rest);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _look?.cancel();
    super.dispose();
  }

  void _press() {
    if (_news == null) setState(() => _lookUp(const Duration(seconds: 2)));
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pet = widget.pet;
    final pose = _look != null
        ? PetPose.up
        : _isAwake
        ? PetPose.awake
        : PetPose.asleep;
    final news = _news;
    Widget words(String text, {bool isBold = false, int lines = 1}) =>
        Container(
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          child: Text(
            text,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              color: palette.text,
              fontWeight: isBold ? FontWeight.bold : null,
            ),
          ),
        );
    final isBeside = news != null && widget.hasRoomBeside;
    final isPhone = Theme.of(context).platform == TargetPlatform.android;
    // It shrinks before its name does, when text is large.
    final animal = Semantics(
      button: true,
      label:
          '${pet.name}, a pet, ${pose == PetPose.asleep ? 'asleep' : 'awake'}'
          '${news == null || isBeside ? '' : '. $news'}',
      onTap: _press,
      child: ExcludeSemantics(
        child: InkWell(
          borderRadius: palette.corners,
          onTap: _press,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180, minWidth: 48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SizedBox(
                    width: isPhone && _isAwake ? 110 : 145,
                    child: Center(
                      heightFactor: 1,
                      child: PetPicture(
                        kind: PetKind.of(pet) ?? PetKind.pebble,
                        stage: petStage(pet.gameNights),
                        pose: pose,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                if (news == null || isBeside)
                  words(pet.name)
                else
                  words(news, isBold: true, lines: 2),
              ],
            ),
          ),
        ),
      ),
    );
    return Material(
      type: MaterialType.transparency,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [if (isBeside) words(news, isBold: true, lines: 2), animal],
      ),
    );
  }
}
