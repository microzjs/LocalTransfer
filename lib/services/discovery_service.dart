import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device_info.dart';
import 'network_utils.dart';
import 'platform_bridge.dart';
import 'settings_service.dart';

class DiscoveryService {
  static const String multicastGroup = '224.0.0.168';
  static const int discoveryPort = 53318;

  final SettingsService settings;
  final int Function() getActivePort;
  final void Function(DeviceInfo device) onDeviceDiscovered;
  final void Function() onDevicesPruned;

  RawDatagramSocket? _udpSocket;
  Timer? _announceTimer;
  Timer? _pruneTimer;
  bool _running = false;
  bool _isScanningSubnet = false;

  bool get isScanningSubnet => _isScanningSubnet;

  DiscoveryService({
    required this.settings,
    required this.getActivePort,
    required this.onDeviceDiscovered,
    required this.onDevicesPruned,
  });

  Future<void> start() async {
    if (_running) return;
    _running = true;
    await PlatformBridge.acquireMulticastLock();

    try {
      _udpSocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
        reusePort: false,
      );
      _udpSocket!.broadcastEnabled = true;
      _udpSocket!.multicastHops = 2;
      _udpSocket!.multicastLoopback = false;

      try {
        _udpSocket!.joinMulticast(InternetAddress(multicastGroup));
      } catch (_) {
        // Some interfaces may reject multicast join; broadcast still works.
      }

      _udpSocket!.listen(_handleDatagram, onError: (_) {});
    } catch (_) {
      // Fallback: try ephemeral UDP socket for sending announcements
      try {
        _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        _udpSocket!.broadcastEnabled = true;
        _udpSocket!.listen(_handleDatagram, onError: (_) {});
      } catch (_) {}
    }

    await announceNow();
    _announceTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => announceNow(),
    );
    _pruneTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => onDevicesPruned(),
    );
  }

  Future<void> stop() async {
    _running = false;
    _announceTimer?.cancel();
    _announceTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _udpSocket?.close();
    _udpSocket = null;
    await PlatformBridge.releaseMulticastLock();
  }

  Future<void> announceNow({bool requestReply = true}) async {
    if (_udpSocket == null) return;
    final payload = utf8.encode(jsonEncode({
      'magic': 'LocalTransfer',
      'id': settings.deviceId,
      'alias': settings.alias,
      'port': getActivePort(),
      'deviceType': settings.deviceType.name,
      'deviceModel': settings.deviceModel,
      'protocolVersion': '1.0',
      'announce': requestReply,
    }));

    try {
      _udpSocket!.send(payload, InternetAddress(multicastGroup), discoveryPort);
    } catch (_) {}

    try {
      _udpSocket!.send(
        payload,
        InternetAddress('255.255.255.255'),
        discoveryPort,
      );
    } catch (_) {}

    final interfaces = await NetworkUtils.getLocalIpv4Interfaces();
    for (final iface in interfaces) {
      final bcast = NetworkUtils.getBroadcastIp(iface.ip);
      if (bcast != null) {
        try {
          _udpSocket!.send(payload, InternetAddress(bcast), discoveryPort);
        } catch (_) {}
      }
    }
  }

  void _handleDatagram(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final datagram = _udpSocket?.receive();
    if (datagram == null) return;
    try {
      final text = utf8.decode(datagram.data);
      final map = jsonDecode(text);
      if (map is! Map<String, dynamic>) return;
      if (map['magic'] != 'LocalTransfer') return;
      final id = map['id'] as String?;
      if (id == null || id.isEmpty || id == settings.deviceId) return;

      final senderIp = datagram.address.address;
      final device = DeviceInfo.fromJson(map, fallbackIp: senderIp);
      onDeviceDiscovered(device);

      if (map['announce'] == true) {
        _replyUnicast(senderIp, datagram.port);
      }
    } catch (_) {}
  }

  void _replyUnicast(String targetIp, int targetPort) {
    if (_udpSocket == null) return;
    final payload = utf8.encode(jsonEncode({
      'magic': 'LocalTransfer',
      'id': settings.deviceId,
      'alias': settings.alias,
      'port': getActivePort(),
      'deviceType': settings.deviceType.name,
      'deviceModel': settings.deviceModel,
      'protocolVersion': '1.0',
      'announce': false,
    }));
    try {
      _udpSocket!.send(payload, InternetAddress(targetIp), targetPort);
      if (targetPort != discoveryPort) {
        _udpSocket!.send(payload, InternetAddress(targetIp), discoveryPort);
      }
    } catch (_) {}
  }

  /// Probe a specific IP:port over HTTP `/api/v1/info`
  Future<DeviceInfo?> probeHost(
    String ip, {
    int? port,
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    final targetPort = port ?? settings.port;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client
          .getUrl(Uri.parse('http://$ip:$targetPort/api/v1/info'))
          .timeout(timeout);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final map = jsonDecode(body);
      if (map is! Map<String, dynamic>) return null;
      if (map['magic'] != 'LocalTransfer') return null;
      final id = map['id'] as String?;
      if (id == null || id.isEmpty || id == settings.deviceId) return null;
      final device = DeviceInfo.fromJson(map, fallbackIp: ip).copyWith(
        ip: ip,
        port: targetPort,
      );
      onDeviceDiscovered(device);
      return device;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Fast concurrent `/24` LAN subnet scan fallback when routers block multicast
  Future<int> scanLanSubnet({
    required String localIp,
    int? targetPort,
    void Function(int scanned, int total)? onProgress,
  }) async {
    if (_isScanningSubnet) return 0;
    final prefix = NetworkUtils.getSubnetPrefix(localIp);
    if (prefix == null) return 0;

    _isScanningSubnet = true;
    int found = 0;
    const total = 254;
    int scanned = 0;
    const batchSize = 36;

    try {
      await announceNow();
      for (int start = 1; start <= 254; start += batchSize) {
        final end = (start + batchSize - 1).clamp(1, 254);
        final futures = <Future<void>>[];
        for (int host = start; host <= end; host++) {
          final ip = '$prefix.$host';
          if (ip == localIp) {
            scanned++;
            continue;
          }
          futures.add(() async {
            final dev = await probeHost(
              ip,
              port: targetPort ?? settings.port,
              timeout: const Duration(milliseconds: 550),
            );
            if (dev != null) found++;
            scanned++;
          }());
        }
        await Future.wait(futures);
        onProgress?.call(scanned, total);
      }
    } finally {
      _isScanningSubnet = false;
    }
    return found;
  }

  /// Parse QR connect URI:
  /// - `localtransfer://connect?ip=192.168.1.5&port=53318`
  /// - `http://192.168.1.5:53318/...`
  /// - `192.168.1.5` or `192.168.1.5:53318`
  static ({String ip, int port})? parseAddressInput(
    String raw, {
    int defaultPort = 53318,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('localtransfer://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null) {
        final qIp = uri.queryParameters['ip'];
        final qPort = int.tryParse(uri.queryParameters['port'] ?? '');
        if (qIp != null && NetworkUtils.isValidIpv4(qIp)) {
          return (ip: qIp, port: qPort ?? defaultPort);
        }
        if (NetworkUtils.isValidIpv4(uri.host)) {
          return (
            ip: uri.host,
            port: uri.hasPort ? uri.port : defaultPort,
          );
        }
      }
    }

    if (trimmed.contains(':')) {
      final parts = trimmed.split(':');
      if (parts.length == 2 && NetworkUtils.isValidIpv4(parts[0])) {
        final p = int.tryParse(parts[1]);
        if (p != null && p >= 1 && p <= 65535) {
          return (ip: parts[0], port: p);
        }
      }
    }

    if (NetworkUtils.isValidIpv4(trimmed)) {
      return (ip: trimmed, port: defaultPort);
    }
    return null;
  }
}
