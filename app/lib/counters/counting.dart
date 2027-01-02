import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import 'counter_words.dart';

/// Counts for a widget with a [counter], and has a screen reader say the number that came of
/// an own press. What others count is not read out.
mixin Counting<T extends StatefulWidget> on State<T> {
  Session get session;
  Counter get counter;

  /// The number before an own press whose result has not come yet.
  int? _before;

  /// Answers with what went wrong, or null.
  Future<String?> press(CounterStep step) async {
    _before = counter.number;
    try {
      await session.counters.count(counter.id, step);
      return null;
    } on ApiException catch (error) {
      _before = null;
      if (step == CounterStep.undo && error.problem == ApiProblem.conflict) {
        return '';
      }
      return counterProblem(
        error,
        what: step == CounterStep.undo ? 'Not undone' : 'Not counted',
      );
    }
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_before == null || _before == counter.number) return;
    _before = null;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        '${counter.number}',
        Directionality.of(context),
      ),
    );
  }
}
