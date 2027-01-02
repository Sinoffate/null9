import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'cost.dart';
import 'cost_words.dart';
import 'money.dart';

/// What the windows share that send something to the server. What was typed stays when that
/// does not work out.
mixin SendsCosts<T extends StatefulWidget> on State<T> {
  bool isBusy = false;
  ApiException? problem;

  /// Closes the window with the answer once [send] worked.
  Future<void> send(Future<Object?> Function() send) async {
    if (isBusy) return;
    setState(() {
      isBusy = true;
      problem = null;
    });
    try {
      final answer = await send();
      if (mounted) return Navigator.pop(context, answer);
    } on ApiException catch (error) {
      if (mounted) problem = error;
    }
    if (mounted) setState(() => isBusy = false);
  }

  void typed() => setState(() => problem = null);

  /// What the button says that sends it.
  String orAgain(String text) =>
      problem?.problem == ApiProblem.offline ? 'Try again' : text;

  Widget get cancel => OutlinedButton(
    onPressed: isBusy ? null : () => Navigator.pop(context),
    child: const Text('Cancel'),
  );

  /// Says that it did not work out, and why.
  Widget? notDone(String title) => switch (problem) {
    final problem? => Semantics(
      container: true,
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          const Icon(Icons.warning_amber_rounded, size: 22),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  costProblem(problem),
                  style: TextStyle(fontSize: 15, color: context.palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    null => null,
  };
}

/// A field with its label above it.
class Labelled extends StatelessWidget {
  const Labelled(this.label, {super.key, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      Semantics(label: label, child: child),
    ],
  );
}

/// Two fields beside each other, or below each other where there is no room.
class SideBySide extends StatelessWidget {
  const SideBySide(this.wide, this.narrow, {super.key});

  final Widget wide;
  final Widget narrow;

  @override
  Widget build(BuildContext context) =>
      hasLargeText(context) || MediaQuery.sizeOf(context).width < 360
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [wide, narrow],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Expanded(flex: 2, child: wide),
            Expanded(child: narrow),
          ],
        );
}

/// A line of text with an icon, about what happens with a list.
class CostFact extends StatelessWidget {
  const CostFact(this.icon, this.text, {super.key, this.size = 15});

  final IconData icon;
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(icon, size: 16, color: context.palette.muted),
      ),
      Expanded(
        child: Text(
          text,
          style: TextStyle(
            fontSize: size,
            height: 1.35,
            color: context.palette.muted,
          ),
        ),
      ),
    ],
  );
}

/// A line of text to press.
class LinkButton extends StatelessWidget {
  const LinkButton(this.text, {super.key, required this.onPressed});

  final String text;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(48, 40),
    ),
    onPressed: onPressed,
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 16,
        decoration: TextDecoration.underline,
      ),
    ),
  );
}

/// A field for an amount, with its currency in front.
class MoneyField extends StatelessWidget {
  const MoneyField({
    super.key,
    required this.label,
    required this.controller,
    required this.currency,
    required this.isEnabled,
    required this.onChanged,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController controller;
  final String currency;
  final bool isEnabled;
  final VoidCallback onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: TextField(
      controller: controller,
      autofocus: autofocus,
      enabled: isEnabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
        LengthLimitingTextInputFormatter(14),
      ],
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        prefixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
          child: Text(
            signOf(currency).trim(),
            style: const TextStyle(fontSize: 16),
          ),
        ),
        prefixIconConstraints: const BoxConstraints(),
        hintText: plainMoney(0, currency),
      ),
    ),
  );
}

/// What to say about something typed that is no amount.
class NoMoney extends StatelessWidget {
  const NoMoney(this.currency, {super.key});

  final String currency;

  @override
  Widget build(BuildContext context) => Problem(
    'Type an amount such as '
    '${plainMoney(1250, currency)}, up to '
    '${money(mostMoney, currency)}.',
  );
}

/// Someone beside a box to tick.
class PersonBox extends StatelessWidget {
  const PersonBox({
    super.key,
    required this.id,
    required this.name,
    required this.isOn,
    required this.onChanged,
    this.isOwn = false,
    this.end,
  });

  final String id;
  final String name;
  final bool isOn;

  /// Whether this is the person who looks at it.
  final bool isOwn;

  /// Null while it can't be changed.
  final ValueChanged<bool>? onChanged;
  final String? end;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    controlAffinity: ListTileControlAffinity.leading,
    shape: RoundedRectangleBorder(borderRadius: context.palette.corners),
    value: isOn,
    onChanged: switch (onChanged) {
      final change? => (isOn) => change(isOn!),
      null => null,
    },
    title: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            PersonPicture(id: id, name: name, size: 26, takesFocus: false),
            Flexible(
              child: Text(
                isOwn ? 'You' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        if (end case final end?)
          Text(end, style: const TextStyle(fontSize: 16)),
      ],
    ),
  );
}

/// Chooses people who can see a channel and are not on a list yet.
class PeopleToAsk extends StatefulWidget {
  const PeopleToAsk({
    super.key,
    required this.session,
    required this.channel,
    required this.leftOut,
    required this.chosen,
    required this.onChosen,
  });

  final Session session;
  final Channel channel;

  /// Those who are on the list or were asked, and this person.
  final Set<String> leftOut;
  final Set<String> chosen;

  /// Null while nobody can be chosen.
  final ValueChanged<Set<String>>? onChosen;

  @override
  State<PeopleToAsk> createState() => _PeopleToAskState();
}

class _PeopleToAskState extends State<PeopleToAsk> {
  final _search = TextEditingController();

  /// From this many people on, there is a field to look for a name.
  static const _many = 8;

  @override
  void initState() {
    super.initState();
    widget.session.channelPeople.show(widget.channel.id);
  }

  @override
  void dispose() {
    widget.session.channelPeople.hide(widget.channel.id);
    _search.dispose();
    super.dispose();
  }

  void _set(String id, {required bool isOn}) => widget.onChosen!(
    isOn ? {...widget.chosen, id} : ({...widget.chosen}..remove(id)),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.session.channelPeople, _search]),
    builder: (context, _) {
      final session = widget.session;
      final seers = session.channelPeople.of(widget.channel.id);
      final small = TextStyle(fontSize: 15, color: context.palette.muted);
      if (seers == null) {
        return Text(
          session.channelPeople.hasFailed(widget.channel.id)
              ? 'The others could not be loaded.'
              : 'Loading the others…',
          style: small,
        );
      }
      final all = [
        for (final member in session.members)
          if (seers.contains(member.id) && !widget.leftOut.contains(member.id))
            member,
      ];
      final wanted = _search.text.trim().toLowerCase();
      final found = [
        for (final member in all)
          if (member.displayName.toLowerCase().contains(wanted) ||
              member.username.toLowerCase().contains(wanted))
            member,
      ];
      final isFull = widget.leftOut.length + widget.chosen.length >= mostOnList;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (all.length >= _many)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Semantics(
                label: 'Look for a name',
                child: TextField(
                  controller: _search,
                  decoration: const InputDecoration(
                    hintText: 'Look for a name',
                    isDense: true,
                    suffixIcon: Icon(Icons.search, size: 18),
                  ),
                ),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final member in found)
                    PersonBox(
                      key: ValueKey(member.id),
                      id: member.id,
                      name: member.displayName,
                      isOn: widget.chosen.contains(member.id),
                      onChanged:
                          widget.onChosen == null ||
                              (isFull && !widget.chosen.contains(member.id))
                          ? null
                          : (isOn) => _set(member.id, isOn: isOn),
                    ),
                ],
              ),
            ),
          ),
          if (found.isEmpty)
            Text(
              wanted.isEmpty
                  ? 'Nobody else can see ${widget.channel.name}.'
                  : 'Nobody who can see ${widget.channel.name} has this name.',
              style: small,
            )
          else if (isFull)
            Text('A list has at most $mostOnList people.', style: small)
          else
            Text(
              'Someone who is not here can\'t see ${widget.channel.name}.',
              style: small,
            ),
        ],
      );
    },
  );
}
