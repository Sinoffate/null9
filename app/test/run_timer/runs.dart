import 'package:null9/run_timer/run.dart';

Duration ms(int milliseconds) => Duration(milliseconds: milliseconds);

/// The run of the drawings.
Run lanternRoad() => Run(
  id: 'lantern',
  name: 'Lantern Road, any order',
  splits: const [
    'The harbor',
    'The long bridge',
    'The empty town',
    'The ferry',
    'The hill',
    'The last lamp',
  ],
  bests: [
    for (final best in const [
      255400,
      586600,
      902000,
      1300600,
      1635200,
      2038700,
    ])
      ms(best),
  ],
);

/// When the splits of a good try were done.
const goodTry = [252300, 588000, 895200, 1290000, 1623900, 2021900];
