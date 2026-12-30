import 'dart:io';
import 'dart:typed_data';

/// Where the content of shared files comes from.
abstract interface class FileSource {
  /// The content of a shared file. Fails when it is larger than [limit] bytes, because all
  /// of it is held in memory.
  Future<Uint8List> readFile(String fileId, {required int limit});

  /// Writes a shared file to [target], however large it is. [onProgress] hears how many
  /// bytes have arrived.
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  });
}
