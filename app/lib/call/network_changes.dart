import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';

/// Which kind of network this device went to. [other] is one that the system doesn't name.
enum NetworkKind { wifi, ethernet, mobile, other }

/// Says when this device has gone over to another network, so that nothing waits for an old
/// connection to fail.
///
/// Android and Windows name their network. Linux mostly says only that there is one, so there
/// this looks for one that went away.
abstract interface class NetworkChanges {
  factory NetworkChanges.ofThisSystem() => Platform.isLinux
      ? SeenNetworks()
      : NamedNetworks(ConnectivityPlatform.instance);

  /// Fires once there is a new network to use, and never while there is none.
  Stream<NetworkKind> get changes;

  /// Whether someone would notice a gap now. Without it, Linux isn't looked at.
  set isUrgent(bool isUrgent);
  void dispose();
}

/// Goes by the kind of network that the system names.
class NamedNetworks implements NetworkChanges {
  NamedNetworks(ConnectivityPlatform system) {
    _names = system.onConnectivityChanged.listen(_look, onError: (_) {});
  }

  final _changes = StreamController<NetworkKind>.broadcast(sync: true);
  late final StreamSubscription<void> _names;

  /// Null until the system has said something.
  NetworkKind? _kind;
  bool _wasOffline = false;

  @override
  Stream<NetworkKind> get changes => _changes.stream;

  @override
  set isUrgent(bool isUrgent) {}

  void _look(List<ConnectivityResult> found) {
    final kind = _kindOf(found);
    if (kind == null) {
      _wasOffline = true;
      return;
    }
    final hasChanged = _wasOffline || _kind != null && kind != _kind;
    _kind = kind;
    _wasOffline = false;
    if (hasChanged) _changes.add(kind);
  }

  /// Null without a network. With several, the system uses them in this order.
  static NetworkKind? _kindOf(List<ConnectivityResult> found) =>
      found.contains(ConnectivityResult.ethernet)
      ? NetworkKind.ethernet
      : found.contains(ConnectivityResult.wifi)
      ? NetworkKind.wifi
      : found.contains(ConnectivityResult.mobile)
      ? NetworkKind.mobile
      : found.every((one) => one == ConnectivityResult.none)
      ? null
      : NetworkKind.other;

  @override
  void dispose() {
    unawaited(_names.cancel());
    unawaited(_changes.close());
  }
}

/// Goes by the addresses that this device has in its networks.
class SeenNetworks implements NetworkChanges {
  SeenNetworks({
    Future<List<NetworkInterface>> Function()? list,
    this._isCut = _hasNoSignal,
    @visibleForTesting this.every = const Duration(milliseconds: 500),
  }) : _list = list ?? NetworkInterface.list;

  final Duration every;
  final Future<List<NetworkInterface>> Function() _list;

  /// Whether a network with this name is switched off or unplugged. It can keep its address.
  final bool Function(String name) _isCut;

  static bool _hasNoSignal(String name) {
    try {
      return const {'down', 'lowerlayerdown'}.contains(
        File('/sys/class/net/$name/operstate').readAsStringSync().trim(),
      );
    } on FileSystemException {
      return false;
    }
  }

  final _changes = StreamController<NetworkKind>.broadcast(sync: true);
  Timer? _looks;

  /// Null until the first look.
  Set<String>? _networks;

  /// Those that went away. Coming back to one counts as a change too.
  final _lost = <String>{};
  bool _isLooking = false;

  @override
  Stream<NetworkKind> get changes => _changes.stream;

  @override
  set isUrgent(bool isUrgent) {
    if (isUrgent == (_looks != null)) return;
    _looks?.cancel();
    _looks = null;
    _networks = null;
    _lost.clear();
    if (!isUrgent) return;
    _looks = Timer.periodic(every, (_) => unawaited(_look()));
    unawaited(_look());
  }

  Future<void> _look() async {
    if (_isLooking) return;
    _isLooking = true;
    final looks = _looks;
    try {
      final now = networksOf([
        for (final one in await _list())
          if (!_isCut(one.name)) one,
      ]);
      if (looks != _looks || looks == null) return;
      _compare(now);
    } on OSError {
      // It may work the next time.
    } on SocketException {
      // The same.
    } finally {
      _isLooking = false;
    }
  }

  void _compare(Set<String> now) {
    final before = _networks;
    _networks = now;
    if (before == null) return;
    final gone = before.difference(now);
    final isBack = now.any(_lost.contains);
    _lost
      ..addAll(gone)
      ..removeAll(now);
    final isNew = before.isEmpty || gone.isNotEmpty || isBack;
    if (now.isNotEmpty && isNew) _changes.add(NetworkKind.other);
  }

  /// One entry for each network that leads out of this device.
  @visibleForTesting
  static Set<String> networksOf(List<NetworkInterface> found) => {
    for (final one in found)
      if (!_virtual.hasMatch(one.name)) ...[
        for (final address in one.addresses)
          if (!address.isLoopback && !address.isLinkLocal)
            // The second kind changes by itself every day.
            address.type == InternetAddressType.IPv4
                ? '${one.name} ${address.address}'
                : one.name,
      ],
  };

  /// Networks between programs on this computer. A VPN is none of them, because the call may
  /// go through it.
  static final _virtual = RegExp(
    r'^(docker|podman|cni|veth|br-|virbr|lxcbr|lxdbr|vboxnet|vmnet|vEthernet|VMware'
    r'|VirtualBox)',
  );

  @override
  void dispose() {
    _looks?.cancel();
    _looks = null;
    unawaited(_changes.close());
  }
}

/// Whether [host] is a name or an address that only works at home. The app must not say so
/// without being sure, so anything unclear is a no.
Future<bool> isOnlyAtHome(
  String host, {
  Future<List<InternetAddress>> Function(String host) look =
      InternetAddress.lookup,
}) async {
  final address = InternetAddress.tryParse(host);
  if (address != null) return _isPrivate(address);
  if (RegExp(r'\.(local|lan|home\.arpa)\.?$').hasMatch(host)) return true;
  try {
    final found = await look(host).timeout(const Duration(seconds: 3));
    return found.isNotEmpty && found.every(_isPrivate);
  } on SocketException {
    return false;
  } on TimeoutException {
    return false;
  }
}

bool _isPrivate(InternetAddress address) {
  final bytes = address.rawAddress;
  return switch (address.type) {
    InternetAddressType.IPv4 =>
      bytes[0] == 10 ||
          bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32 ||
          bytes[0] == 192 && bytes[1] == 168,
    InternetAddressType.IPv6 => bytes[0] & 0xfe == 0xfc,
    _ => false,
  };
}
