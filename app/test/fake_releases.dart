import 'package:null9/updates/release.dart';
import 'package:null9/updates/release_source.dart';

/// Stands in for GitHub.
class FakeReleases implements ReleaseSource {
  List<String> versions = const [];
  List<Note> notes = const [];
  bool fails = false;
  int checks = 0;

  @override
  Future<List<Release>> fetch({AppVersion? downTo}) async {
    checks++;
    if (fails) throw const UpdateCheckException('No connection.');
    return [
      for (final version in versions)
        Release(version: AppVersion.tryParse(version)!, notes: notes),
    ];
  }
}
