import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'home_place.dart';

/// How connections get to a server in the home network.
class HomeLink {
  const HomeLink();

  /// Someone goes there from now on, until [release].
  void hold() {}

  void release() {}

  Future<Socket> connect(HomePlace place, Duration patience) =>
      Socket.connect(place.address, place.port, timeout: patience);
}

/// Goes over the Wi-Fi or a cable, never over mobile data.
///
/// When the Wi-Fi has no internet, Android sends everything that an app does over mobile data,
/// also what is meant for the home network. Dart can't choose the network of a connection, so
/// `HomeLinkChannel.kt` makes it and passes on what goes through, and everything else that the
/// app does stays as it is. That is encrypted already, because Dart speaks TLS with the server
/// itself. The two meet at a socket in a folder that only this app can open.
class PhoneLink implements HomeLink {
  const PhoneLink();

  static const _channel = MethodChannel('null9/home_link');

  /// Keeps the Wi-Fi. Android may leave one that nobody asks for.
  @override
  void hold() => _channel.invokeMethod<void>('hold').ignore();

  @override
  void release() => _channel.invokeMethod<void>('release').ignore();

  @override
  Future<Socket> connect(HomePlace place, Duration patience) async {
    final folder = await Directory.systemTemp.createTemp('home-');
    ServerSocket? door;
    try {
      final path = '${folder.path}/door';
      door = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      // Android knocks once it has a connection, and only then answers this.
      final visitor = door.first;
      visitor.ignore();
      await _channel.invokeMethod<void>('connect', {
        'address': place.address.rawAddress,
        'port': place.port,
        'patience': patience.inMilliseconds,
        'door': path,
      });
      return await visitor;
    } on PlatformException catch (error) {
      throw SocketException(
        error.message ?? 'No way over the Wi-Fi',
        address: place.address,
        port: place.port,
      );
    } finally {
      door?.close().ignore();
      folder.delete(recursive: true).ignore();
    }
  }
}
