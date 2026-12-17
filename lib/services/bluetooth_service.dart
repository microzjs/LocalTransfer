import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

class PairedBtDevice {
  final String name;
  final String address;
  final bool bonded;

  const PairedBtDevice({
    required this.name,
    required this.address,
    this.bonded = true,
  });

  PairedBtDevice copyWith({String? name, String? address, bool? bonded}) {
    return PairedBtDevice(
      name: name ?? this.name,
      address: address ?? this.address,
      bonded: bonded ?? this.bonded,
    );
  }
}

class LocalBluetoothInfo {
  final bool enabled;
  final String name;
  final bool discoverable;

  const LocalBluetoothInfo({
    required this.enabled,
    required this.name,
    required this.discoverable,
  });
}

class BluetoothTransferService {
  static const MethodChannel _channel = MethodChannel('com.localtransfer/bluetooth');

  bool isListening = false;

  void setCallbacks({
    required void Function(String senderName, String text, bool openWithApp) onTextReceived,
    required void Function(String senderName, String savedPath, String fileName)
        onFileReceived,
    required void Function(
      String direction,
      String fileName,
      int sent,
      int total,
    ) onProgress,
    required void Function(PairedBtDevice device) onDeviceFound,
    required void Function() onDiscoveryFinished,
    required void Function(PairedBtDevice device) onBondStateChanged,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onBtDiscoveryFinished') {
        onDiscoveryFinished();
        return;
      }
      if (call.arguments is! Map) return;
      final map = Map<String, dynamic>.from(call.arguments as Map);
      switch (call.method) {
        case 'onBtTextReceived':
          onTextReceived(
            (map['senderName'] as String?) ?? '蓝牙设备',
            (map['text'] as String?) ?? '',
            (map['openWithApp'] as bool?) ?? false,
          );
          break;
        case 'onBtFileReceived':
          onFileReceived(
            (map['senderName'] as String?) ?? '蓝牙设备',
            (map['savedPath'] as String?) ?? '',
            (map['fileName'] as String?) ?? '',
          );
          break;
        case 'onBtProgress':
          onProgress(
            (map['direction'] as String?) ?? 'send',
            (map['fileName'] as String?) ?? '',
            (map['sent'] as num?)?.toInt() ?? 0,
            (map['total'] as num?)?.toInt() ?? 0,
          );
          break;
        case 'onBtDeviceFound':
          final addr = (map['address'] ?? '').toString();
          if (addr.isNotEmpty) {
            onDeviceFound(PairedBtDevice(
              name: (map['name'] ?? addr).toString(),
              address: addr,
              bonded: (map['bonded'] as bool?) ?? false,
            ));
          }
          break;
        case 'onBtBondStateChanged':
          final addr = (map['address'] ?? '').toString();
          if (addr.isNotEmpty) {
            onBondStateChanged(PairedBtDevice(
              name: (map['name'] ?? addr).toString(),
              address: addr,
              bonded: (map['bonded'] as bool?) ?? false,
            ));
          }
          break;
      }
    });
  }

  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<LocalBluetoothInfo> getLocalBluetoothInfo() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getLocalBluetoothInfo',
      );
      if (raw != null) {
        return LocalBluetoothInfo(
          enabled: (raw['enabled'] as bool?) ?? false,
          name: (raw['name'] ?? '').toString(),
          discoverable: (raw['discoverable'] as bool?) ?? false,
        );
      }
    } catch (_) {}
    return const LocalBluetoothInfo(enabled: false, name: '', discoverable: false);
  }

  Future<bool> requestPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> makeDiscoverable({int durationSeconds = 300}) async {
    try {
      return await _channel.invokeMethod<bool>(
            'makeDiscoverable',
            {'duration': durationSeconds},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startDiscovery() async {
    try {
      return await _channel.invokeMethod<bool>('startDiscovery') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopDiscovery() async {
    try {
      await _channel.invokeMethod('stopDiscovery');
    } catch (_) {}
  }

  Future<bool> pairDevice(String address) async {
    try {
      return await _channel.invokeMethod<bool>(
            'pairDevice',
            {'address': address},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openBluetoothSettings() async {
    try {
      await _channel.invokeMethod('openBluetoothSettings');
    } catch (_) {}
  }

  Future<List<PairedBtDevice>> getPairedDevices() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getPairedDevices');
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((m) => PairedBtDevice(
                name: (m['name'] ?? '').toString(),
                address: (m['address'] ?? '').toString(),
                bonded: (m['bonded'] as bool?) ?? true,
              ))
          .where((d) => d.address.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> startServer(String saveDir) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
            'startServer',
            {'saveDir': saveDir},
          ) ??
          false;
      isListening = ok;
      return ok;
    } catch (_) {
      isListening = false;
      return false;
    }
  }

  Future<void> stopServer() async {
    isListening = false;
    try {
      await _channel.invokeMethod('stopServer');
    } catch (_) {}
  }

  Future<({bool ok, String message})> sendText({
    required String address,
    required String senderName,
    required String text,
    bool openWithApp = false,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('sendText', {
        'address': address,
        'senderName': senderName,
        'text': text,
        'openWithApp': openWithApp,
      });
      final ok = (res?['ok'] as bool?) ?? false;
      final msg = (res?['message'] as String?) ?? (ok ? '蓝牙发送成功' : '蓝牙发送失败');
      return (ok: ok, message: msg);
    } catch (e) {
      return (ok: false, message: '蓝牙发送失败：$e');
    }
  }

  Future<({bool ok, String message})> sendFile({
    required String address,
    required String senderName,
    required String filePath,
    required String fileName,
  }) async {
    try {
      final file = File(filePath);
      if (!file.existsSync()) return (ok: false, message: '文件不存在');
      final digest = await sha256.bind(file.openRead()).first;
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('sendFile', {
        'address': address,
        'senderName': senderName,
        'filePath': filePath,
        'fileName': fileName,
        'sha256': digest.toString(),
      });
      final ok = (res?['ok'] as bool?) ?? false;
      final msg = (res?['message'] as String?) ?? (ok ? '蓝牙发送成功' : '蓝牙发送失败');
      return (ok: ok, message: msg);
    } catch (e) {
      return (ok: false, message: '蓝牙发送失败：$e');
    }
  }
}
