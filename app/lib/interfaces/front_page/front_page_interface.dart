import 'package:material_ui/material_ui.dart';

import '../title_trims.dart';
import '../app_interface.dart';
import 'front_page_view.dart';
import 'paper.dart';

final frontPageInterface = AppInterface(
  id: 'front_page',
  name: 'Front page',
  about:
      'Your channels as a newspaper, with the newest message as the '
      'headline.',
  picture: (_) => const _Picture(),
  build: (_, host) => FrontPageView(host: host),
  phone: PhoneInterface(
    build: (_, host) => FrontPageView(host: host, isPhone: true),
    // Light on dark in both editions, as on a computer.
    call: (_) => Paper.night.palette,
    page: (settings) => Paper.of(settings).palette,
  ),
  pages: Paper.pages.of,
  dayAndNight: 'a morning and an evening paper',
  trim: paperTrim,
  fonts: const [headlineFont, labelFont],
);

/// The page from far away.
class _Picture extends StatelessWidget {
  const _Picture();

  static const _paper = Paper.day;

  Widget _lines(int count) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 4,
    children: [
      for (var n = 0; n < count; n++)
        ColoredBox(color: _paper.faded, child: const SizedBox(height: 2)),
    ],
  );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ColoredBox(
      color: _paper.sheet,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            ColoredBox(color: _paper.ink, child: const SizedBox(height: 10)),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 5,
                      children: [
                        const ColoredBox(
                          color: Paper.stamp,
                          child: SizedBox(height: 9),
                        ),
                        _lines(4),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 5,
                      children: [
                        ColoredBox(
                          color: _paper.ink,
                          child: const SizedBox(height: 14),
                        ),
                        _lines(5),
                      ],
                    ),
                  ),
                  Expanded(child: _lines(7)),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
