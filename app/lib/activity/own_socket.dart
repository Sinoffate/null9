import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

/// A socket called [name] in [folder], for programs of this person only. Null while another
/// program has it, or if other people can get into the folder. Only on Linux.
Future<ServerSocket?> bindOwnSocket(String folder, String name) async {
  final place = InternetAddress(
    '$folder/$name',
    type: InternetAddressType.unix,
  );
  try {
    return await _isFree(folder, place)
        ? await ServerSocket.bind(place, 0)
        : null;
  } on IOException {
    // Another program was quicker, or the folder is gone.
    return null;
  }
}

/// Takes away what a program left behind when it crashed, but nothing that is in use.
Future<bool> _isFree(String folder, InternetAddress place) async {
  // Other users of the computer must not be able to reach either end.
  const forOthers = 0x3F;
  if ((await FileStat.stat(folder)).mode & forOthers != 0) return false;
  final kind = await FileSystemEntity.type(place.address, followLinks: false);
  if (kind == FileSystemEntityType.notFound) return true;
  if (kind != FileSystemEntityType.unixDomainSock) return false;
  try {
    final other = await Socket.connect(place, 0);
    other.destroy();
    return false;
  } on SocketException catch (error) {
    const refused = 111;
    if (error.osError?.errorCode != refused) return false;
    await File(place.address).delete();
    return true;
  }
}

/// Closes [door], and leaves no file behind.
Future<void> closeOwnSocket(ServerSocket door) async {
  final path = door.address.address;
  await door.close();
  try {
    await File(path).delete();
  } on FileSystemException {
    // Closing it removed it.
  }
}

/// Who is at the other end of [socket], as the system knows it. Null if it doesn't say.
({int process, int user})? peerOf(Socket socket) {
  const socketLevel = 1, peer = 17, bytes = 12;
  try {
    final answer = ByteData.sublistView(
      socket.getRawOption(RawSocketOption(socketLevel, peer, Uint8List(bytes))),
    );
    final process = answer.getInt32(0, Endian.host);
    final user = answer.getUint32(4, Endian.host);
    return process > 0 ? (process: process, user: user) : null;
  } on SocketException {
    return null;
  }
}

/// The user of the computer who runs this.
final int ownUser = DynamicLibrary.process()
    .lookupFunction<Uint32 Function(), int Function()>('getuid')();
