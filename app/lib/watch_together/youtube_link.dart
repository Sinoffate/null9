import 'shared_video.dart';

/// A video, and where someone wants it to start.
typedef YoutubeVideo = ({String id, Duration start});

const _hosts = {
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'music.youtube.com',
  'youtube-nocookie.com',
  'www.youtube-nocookie.com',
};

/// Reads the address of a video at YouTube, as people copy it. Null if it is none. It contacts
/// nobody, and nothing but the id and the time goes on from here.
YoutubeVideo? readYoutubeLink(String text) {
  final typed = text.trim();
  final address = Uri.tryParse(
    typed.contains('://') ? typed : 'https://$typed',
  );
  if (address == null || !{'https', 'http'}.contains(address.scheme)) {
    return null;
  }
  final Map<String, String> query;
  final List<String> path;
  try {
    query = address.queryParameters;
    path = address.pathSegments;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  final id = switch ((address.host, path)) {
    ('youtu.be', [final id, ...]) => id,
    (final host, ['watch' || 'watch/', ...]) when _hosts.contains(host) =>
      query['v'],
    (final host, ['shorts' || 'live' || 'embed', final id, ...])
        when _hosts.contains(host) =>
      id,
    _ => null,
  };
  if (id == null || !isYoutubeId(id)) return null;
  return (id: id, start: _time(query['t'] ?? query['start'] ?? ''));
}

final _parts = RegExp(r'^(?:(\d{1,5})h)?(?:(\d{1,5})m)?(?:(\d{1,5})s?)?$');

/// "95", "95s" or "1h2m3s". Anything else is the beginning.
Duration _time(String text) {
  final parts = _parts.firstMatch(text);
  if (parts == null) return Duration.zero;
  int part(int at) => int.parse(parts[at] ?? '0');
  final time = Duration(hours: part(1), minutes: part(2), seconds: part(3));
  return time > SharedVideo.latest ? Duration.zero : time;
}

/// The page of a video at YouTube, at a moment of it.
Uri youtubePage(String id, Duration at) => Uri.https(
  'www.youtube.com',
  '/watch',
  {'v': id, if (at.inSeconds > 0) 't': '${at.inSeconds}s'},
);
