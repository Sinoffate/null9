import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the licence page has the notices of the Rust code', () async {
    // The app's own, because the one for widget tests leaves out all notices.
    WidgetsFlutterBinding.ensureInitialized();
    final entries = await LicenseRegistry.licenses.toList();
    String notices(String package) => entries
        .where((entry) => entry.packages.contains(package))
        .expand((entry) => entry.paragraphs)
        .map((paragraph) => paragraph.text)
        .join(' ');

    expect(notices('openmls'), contains('OpenMLS Authors'));
    expect(notices('hpke-rs'), contains('https://crates.io/crates/hpke-rs/'));
    expect(notices('tract-core'), contains('Permission is hereby granted'));
    expect(
      notices('Rust standard library'),
      contains('The Rust Project Contributors'),
    );
    // Those of the Dart packages are still there.
    expect(
      notices('DeepFilterNet') + notices('voice_cleaner'),
      contains('Hendrik Schr'),
    );
    expect(notices('livekit_client'), isNotEmpty);
  });
}
