import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Microsoft's numbers for a person's folders.
const _numbers = [
  'B4BFCC3A-DB2C-424C-B029-7FE99A87C641', // Desktop
  'FDD39AD0-238F-46AF-ADB4-6C85480369C7', // Documents
  '374DE290-123F-4565-9164-39C4925E467B', // Downloads
  '4BD8D571-6D19-48D3-BE97-422220080E43', // Music
  '33E28130-4E1E-4676-835A-98395C3BC3BB', // Pictures
  '18989B1D-99B5-455B-841C-AB7C74E4DDFC', // Videos
  '4C5C32FF-BB9D-43B0-B5B4-2D72E54EAAA4', // Saved Games
  '3EB685DB-65F9-4CF6-A03A-E3EF65729F3D', // AppData\Roaming
  'F1B32785-6FBA-4FCF-9D55-7B8E7F157091', // AppData\Local
];

/// Where Documents, Desktop and so on really are. OneDrive's backup moves them, and people can
/// move them to another drive.
List<String> windowsFolders() => using((arena) {
  final find = DynamicLibrary.open('shell32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Uint32, IntPtr, Pointer<Pointer<Utf16>>),
        int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Utf16>>)
      >('SHGetKnownFolderPath');
  final free = DynamicLibrary.open('ole32.dll')
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('CoTaskMemFree');
  final id = arena<Uint8>(16);
  final path = arena<Pointer<Utf16>>();
  final folders = <String>[];
  for (final number in _numbers) {
    final digits = number.replaceAll('-', '');
    for (final (i, place) in _places.indexed) {
      id[place] = int.parse(digits.substring(i * 2, i * 2 + 2), radix: 16);
    }
    path.value = nullptr;
    if (find(id, 0, 0, path) == 0) folders.add(path.value.toDartString());
    free(path.value.cast());
  }
  return folders;
});

/// The first three groups of such a number are written with their highest byte first, and
/// stored the other way round.
const _places = [3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15];
