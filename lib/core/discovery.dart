import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'identity.dart';
import 'names.dart';
import 'network.dart';

const discoveryPort = 47821;
final _group = InternetAddress('239.255.77.77');

/// A device heard on the network. Nothing in it is trusted: connections are
/// always verified against the certificate fingerprint.
class FoundDevice {
  FoundDevice(this.fingerprint);

  final String fingerprint;
  String name = '?';
  String platform = '';
  int port = 0;

  /// When each address was last heard.
  final addresses = <String, DateTime>{};

  List<Endpoint> get endpoints => [
    for (final host in addresses.keys) (host: host, port: port),
  ];
}

/// Finds devices with UDP multicast, plus broadcast for hotspots that do not
/// forward multicast.
class Discovery extends ChangeNotifier {
  Discovery({
    required this.fingerprint,
    required this.platform,
    required this.name,
    required this.port,
    this.interval = const Duration(seconds: 3),
    this.udpPort = discoveryPort,
  });

  static const _maxDevices = 200;

  final String fingerprint;
  final String platform;
  final String Function() name;
  final int Function() port;
  final Duration interval;
  final int udpPort;

  final _devices = <String, FoundDevice>{};
  RawDatagramSocket? _socket;
  Timer? _timer;
  List<InternetAddress> _local = const [];
  bool _running = false;
  bool _ticking = false;

  List<FoundDevice> get devices => List.unmodifiable(_devices.values);
  FoundDevice? operator [](String fingerprint) => _devices[fingerprint];
  bool get running => _running;

  bool heardFrom(String host) =>
      _devices.values.any((d) => d.addresses.containsKey(host));

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _timer = Timer.periodic(interval, (_) => _tick());
    await _tick(query: true);
  }

  void stop() {
    _running = false;
    _timer?.cancel();
    _socket?.close();
    _socket = null;
    _local = const [];
    if (_devices.isNotEmpty) {
      _devices.clear();
      notifyListeners();
    }
  }

  /// Rebuilds the socket, for example after the network changed.
  Future<void> refresh() async {
    if (!_running) return;
    _socket?.close();
    _socket = null;
    await _tick(query: true);
  }

  Future<void> _tick({bool query = false}) async {
    if (_ticking || !_running) return;
    _ticking = true;
    try {
      final local = await localAddresses();
      final changed = !setEquals(
        local.map((a) => a.address).toSet(),
        _local.map((a) => a.address).toSet(),
      );
      _local = local;
      if (_socket == null || changed) {
        await _open();
        query = true;
      }
      _announce(query);
    } on SocketException {
      // No usable network right now; the next tick tries again.
      _socket?.close();
      _socket = null;
    } finally {
      _ticking = false;
    }
    _expire();
  }

  Future<void> _open() async {
    _socket?.close();
    _socket = null;
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      udpPort,
      reuseAddress: true,
    );
    if (!_running) {
      socket.close();
      return;
    }
    socket
      ..broadcastEnabled = true
      ..multicastHops = 1;
    for (final interface in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      try {
        socket.joinMulticast(_group, interface);
      } on OSError {
        // Some virtual adapters do not support multicast.
      } on SocketException {
        // Same as above; the exception type differs per platform.
      }
    }
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket.receive()) != null) {
          _receive(datagram!);
        }
      },
      onError: (_) {
        if (_socket == socket) _socket = null;
        socket.close();
      },
    );
    _socket = socket;
  }

  Uint8List _message(bool query) => utf8.encode(
    jsonEncode({
      'a': 'landrop',
      'v': 1,
      'f': fingerprint,
      'n': name(),
      'p': platform,
      't': port(),
      'q': query,
    }),
  );

  void _announce(bool query) {
    final socket = _socket;
    if (socket == null) return;
    final data = _message(query);
    for (final address in _local) {
      try {
        socket.setRawOption(
          RawSocketOption(
            RawSocketOption.levelIPv4,
            RawSocketOption.IPv4MulticastInterface,
            address.rawAddress,
          ),
        );
        socket.send(data, _group, udpPort);
      } on SocketException {
        // The interface may have just disappeared.
      }
      try {
        final raw = address.rawAddress;
        socket.send(
          data,
          InternetAddress('${raw[0]}.${raw[1]}.${raw[2]}.255'),
          udpPort,
        );
      } on SocketException {
        // Broadcast is only a fallback.
      }
    }
  }

  void _receive(Datagram datagram) {
    if (datagram.data.length > 2048) return;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(datagram.data));
    } on FormatException {
      return;
    }
    if (json is! Map || json['a'] != 'landrop' || json['v'] != 1) return;
    final fp = json['f'];
    final port = json['t'];
    if (!isFingerprint(fp) || fp == fingerprint) return;
    if (port is! int || port < 1 || port > 65535) return;
    if (!_devices.containsKey(fp) && _devices.length >= _maxDevices) return;

    final device = _devices.putIfAbsent(fp as String, () => FoundDevice(fp));
    final name = safeDeviceName(json['n']);
    final platform = json['p'] == 'windows' ? 'windows' : 'android';
    final host = datagram.address.address;
    final changed =
        device.name != name ||
        device.platform != platform ||
        device.port != port ||
        !device.addresses.containsKey(host);
    device
      ..name = name
      ..platform = platform
      ..port = port
      ..addresses[host] = DateTime.now();
    if (changed) notifyListeners();
    if (json['q'] == true) {
      try {
        _socket?.send(_message(false), datagram.address, udpPort);
      } on SocketException {
        // The periodic announcement reaches the device later.
      }
    }
  }

  void _expire() {
    final limit = DateTime.now().subtract(interval * 4);
    var changed = false;
    for (final device in _devices.values) {
      final before = device.addresses.length;
      device.addresses.removeWhere((_, seen) => seen.isBefore(limit));
      changed |= device.addresses.length != before;
    }
    _devices.removeWhere((_, d) => d.addresses.isEmpty);
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
