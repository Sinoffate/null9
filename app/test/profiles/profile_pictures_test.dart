import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/profiles/profile_pictures.dart';

import '../fake_null9_api.dart';
import 'drawings.dart';

/// Answers when the test says so.
class _SlowApi extends FakeNull9Api {
  final List<(String, Completer<Uint8List>)> asked = [];

  @override
  Future<Uint8List> readPicture(String pictureId) {
    final answer = Completer<Uint8List>();
    asked.add((pictureId, answer));
    return answer.future;
  }
}

void main() {
  test('loads a picture once, for everyone who wants it', () async {
    final api = FakeNull9Api()..pictures['a'] = stillPicture;
    final pictures = ProfilePictures(api);
    final all = await Future.wait([pictures.load('a'), pictures.load('a')]);
    expect(all.first, stillPicture);
    await pictures.load('a');
    expect(api.log, ['picture a']);
  });

  test('refuses a file that is no such picture, and may ask again', () async {
    final api = FakeNull9Api()..pictures['a'] = Uint8List(20);
    final pictures = ProfilePictures(api);
    await expectLater(pictures.load('a'), throwsException);
    api.pictures['a'] = stillPicture;
    expect(await pictures.load('a'), stillPicture);
  });

  test('loads only a few at a time', () {
    fakeAsync((time) {
      final api = _SlowApi();
      final pictures = ProfilePictures(api);
      for (var i = 0; i < 6; i++) {
        pictures.load('$i').ignore();
      }
      time.flushMicrotasks();
      expect(api.asked, hasLength(4));
      api.asked.first.$2.completeError(
        const ApiException(ApiProblem.notFound, 'Not found.'),
      );
      time.flushMicrotasks();
      expect(api.asked, hasLength(5));
    });
  });

  test('tries again after the connection was gone, but not for ever', () {
    fakeAsync((time) {
      final api = FakeNull9Api()..failure = ApiException.offline;
      Object? problem;
      ProfilePictures(api)
          .load('a')
          .then<void>(
            (_) {},
            onError: (Object e) {
              problem = e;
            },
          );
      time.elapse(const Duration(seconds: 1));
      expect(api.log, hasLength(1));
      time.elapse(const Duration(hours: 1));
      expect(api.log, hasLength(6));
      expect(problem, ApiException.offline);
    });
  });
}
