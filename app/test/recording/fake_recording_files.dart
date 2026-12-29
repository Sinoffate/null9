import 'package:null9/recording/recording_files.dart';

/// Folders that are not there.
class FakeRecordingFiles implements RecordingFiles {
  @override
  String? usualFolder = '/home/ann/Music/Null9';
  String? picked;
  int? free;
  bool isBroken = false;

  @override
  Future<String?> pickFolder() async => picked;

  @override
  int? freeSpace(String folder) => free;

  @override
  Future<String> newFile(String folder, DateTime now) async =>
      isBroken ? throw const RecordingFolderException() : '$folder/new.flac';
}
