import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/models.dart';
import '../picture_words/outgoing_words.dart';
import 'image_check.dart';
import 'photo_details.dart';

/// A file that someone added to a message, before the server has it.
class OutgoingFile {
  OutgoingFile({
    required this.name,
    required this.size,
    required this.open,
    this.isCleaned = false,
    this.gifId,
    this.pastedText,
    this.shape,
    String? pickedName,
  }) : pickedName = pickedName ?? name;

  /// What everyone who gets the message sees.
  final String name;

  /// What it is called on this device. Only the person who sends it sees this.
  final String pickedName;

  /// In bytes.
  final int size;

  /// Reads it from the start. Called again when an upload has to start over.
  final Stream<List<int>> Function() open;

  /// Whether place, time and camera were taken out of it.
  final bool isCleaned;

  /// Set for a GIF that the server keeps. It has the content already.
  final String? gifId;

  /// What it was made from, if someone pasted a long text. Null for any other file.
  final String? pastedText;

  /// How large the picture is. Null for anything else.
  final PictureShape? shape;

  /// Whether the picture stays covered until someone asks to see it.
  bool isSpoiler = false;

  /// What the server calls it, once it was announced.
  String? id;

  /// Whether the server has all of it.
  bool isUploaded = false;

  /// The words in it, for the search. Null if nobody reads them.
  OutgoingWords? words;
}

/// A file that someone picked, wherever it comes from.
typedef PickedFile = ({
  String name,
  int size,
  Stream<List<int>> Function(int? end) read,
});

/// Gets a picked file ready to send. Takes place, time and camera out of a photo when
/// [cleansPhotos] is set, and out of its name too: phones name photos after the moment
/// they were taken. If that can't be done, [askAnyway] has the person decide, and
/// this answers null if they would rather not send it.
Future<OutgoingFile?> prepareFile(
  PickedFile file, {
  required bool cleansPhotos,
  required Future<bool> Function(String name) askAnyway,
}) async {
  final ending = file.name.toLowerCase().split('.').last;
  final asItIs = OutgoingFile(
    name: file.name,
    size: file.size,
    open: () => file.read(null),
    shape: _shown.contains(ending) && file.size <= maxImageBytes
        ? readPictureShape(await _all(file.read(null)))
        : null,
  );
  if (!cleansPhotos) return asItIs;
  final start = await _all(file.read(min(file.size, 16)));
  if (!looksLikePhoto(start) && !_hasPhotoName(file.name)) return asItIs;
  if (file.size <= maxImageBytes) {
    final clean = removePhotoDetails(await _all(file.read(null)));
    if (clean != null) {
      final format = readImageFacts(clean)?.format;
      return OutgoingFile(
        name: switch (format) {
          null => 'photo',
          ImageFormat.jpeg => 'photo.jpg',
          _ => 'photo.${format.name}',
        },
        pickedName: file.name,
        size: clean.length,
        open: () => Stream.value(clean),
        isCleaned: true,
        shape: readPictureShape(clean),
      );
    }
  }
  return await askAnyway(file.name) ? asItIs : null;
}

/// The endings of pictures that the app shows.
const _shown = {'jpg', 'jpeg', 'png', 'gif', 'webp'};

Future<Uint8List> _all(Stream<List<int>> parts) async {
  final bytes = BytesBuilder(copy: false);
  await parts.forEach(bytes.add);
  return bytes.takeBytes();
}

/// Whether a file is named like a photo. This catches the kinds that [looksLikePhoto]
/// does not know.
bool _hasPhotoName(String name) =>
    _photoEndings.any(name.toLowerCase().endsWith);

const _photoEndings = [
  // Pictures.
  '.jpg', '.jpeg', '.jpe', '.jfif', '.png', '.gif', '.webp', '.tif', '.tiff',
  '.heic', '.heif', '.hif', '.avif', '.jxl', '.jp2', '.psd',
  // Raw files from cameras.
  '.dng',
  '.raw',
  '.cr2',
  '.cr3',
  '.crw',
  '.nef',
  '.nrw',
  '.arw',
  '.sr2',
  '.srf',
  '.rw2',
  '.rwl',
  '.orf',
  '.raf',
  '.pef',
  '.srw',
  '.x3f',
  '.3fr',
  '.fff',
  '.iiq',
  '.mrw', '.dcr', '.kdc', '.erf', '.mef', '.mos', '.gpr',
];

/// Whether a file starts like a kind of picture that can hold notes about where it was
/// taken. This knows more kinds than the app can show or clean.
bool looksLikePhoto(Uint8List start) {
  bool startsWith(List<int> wanted) =>
      start.length >= wanted.length &&
      Iterable<int>.generate(wanted.length)
          .every((at) => start[at] == wanted[at]);
  return startsWith(const [0xFF, 0xD8]) || // JPEG
      startsWith(const [0x89, 0x50, 0x4E, 0x47]) || // PNG
      startsWithBytes(start, 0, 'GIF8') ||
      startsWithBytes(start, 0, 'RIFF') && startsWithBytes(start, 8, 'WEBP') ||
      // TIFF, and with it most raw files from cameras.
      startsWith(const [0x49, 0x49, 0x2A, 0]) ||
      startsWith(const [0x4D, 0x4D, 0, 0x2A]) ||
      // Raw files from Panasonic, Olympus and Fujifilm.
      startsWith(const [0x49, 0x49, 0x55, 0]) ||
      startsWithBytes(start, 0, 'IIRO') ||
      startsWithBytes(start, 0, 'IIRS') ||
      startsWithBytes(start, 0, 'MMOR') ||
      startsWithBytes(start, 0, 'FUJIFILM') ||
      // JPEG XL, alone or in a box.
      startsWith(const [0xFF, 0x0A]) ||
      startsWith(const [0, 0, 0, 0x0C]) && startsWithBytes(start, 4, 'JXL ') ||
      // HEIC, which phones make, AVIF, and raw files from Canon.
      startsWithBytes(start, 4, 'ftyp') &&
          const [
            'heic',
            'heix',
            'heim',
            'heis',
            'hevc',
            'hevx',
            'mif1',
            'msf1',
            'avif',
            'avis',
            'crx ',
          ].any((brand) => startsWithBytes(start, 8, brand));
}
