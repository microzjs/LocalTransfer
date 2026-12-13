import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_transfer/models/device_info.dart';
import 'package:local_transfer/models/transfer_models.dart';
import 'package:local_transfer/services/discovery_service.dart';
import 'package:local_transfer/services/network_utils.dart';
import 'package:local_transfer/services/settings_service.dart';
import 'package:local_transfer/services/transfer_client.dart';
import 'package:local_transfer/services/transfer_server.dart';
import 'package:path/path.dart' as p;

class _TestSettings extends SettingsService {
  _TestSettings({
    required String id,
    required String name,
    required int portNum,
    required String savePath,
  }) {
    deviceId = id;
    alias = name;
    port = portNum;
    saveDir = savePath;
    autoAcceptMode = AutoAcceptMode.all;
    autoCopyText = true;
    trustedDeviceIds = {};
    trustedDeviceNames = {};
    isHardwareTv = false;
    forceTvMode = false;
    minimizeToTray = false;
    webTransferEnabled = true;
    deviceType = DeviceType.desktop;
    deviceModel = 'TestHost';
  }
}

void main() {
  test('NetworkUtils URL detection and DiscoveryService address parsing', () {
    expect(NetworkUtils.isLikelyUrl('https://example.com/sub?token=abc'), true);
    expect(NetworkUtils.isLikelyUrl('普通中文备忘录内容'), false);

    final p1 = DiscoveryService.parseAddressInput('192.168.100.236');
    expect(p1?.ip, '192.168.100.236');
    expect(p1?.port, 53318);

    final p2 = DiscoveryService.parseAddressInput(
      'localtransfer://connect?ip=192.168.100.236&port=54000&name=TV',
    );
    expect(p2?.ip, '192.168.100.236');
    expect(p2?.port, 54000);

    final p3 = DiscoveryService.parseAddressInput('http://192.168.100.236:53318/web');
    expect(p3?.ip, '192.168.100.236');
    expect(p3?.port, 53318);
  });

  test('End-to-end file transfer with SHA-256 verification, resume, and text', () async {
    final tempRoot = await Directory.systemTemp.createTemp('lt_test_');
    final sendDir = Directory(p.join(tempRoot.path, 'send'))..createSync();
    final recvDir = Directory(p.join(tempRoot.path, 'recv'))..createSync();

    // Create a 3.5 MB test file (exceeds 2MB chunk size to test multi-chunk streaming)
    final srcFile = File(p.join(sendDir.path, 'sample.bin'));
    final data = Uint8List(3 * 1024 * 1024 + 512 * 1024);
    for (int i = 0; i < data.length; i++) {
      data[i] = i % 251;
    }
    await srcFile.writeAsBytes(data);
    final expectedHash = sha256.convert(data).toString();

    final recvSettings = _TestSettings(
      id: 'receiver-1',
      name: '测试电视盒',
      portNum: 0, // Let OS assign free port
      savePath: recvDir.path,
    );
    final sendSettings = _TestSettings(
      id: 'sender-1',
      name: '测试电脑',
      portNum: 0,
      savePath: sendDir.path,
    );

    final notices = <ReceivedNotice>[];
    final server = TransferServer(
      settings: recvSettings,
      onRequestApproval: (_) async => true,
      onTransferUpdated: (_) {},
      onTransferRemoved: (_) {},
      onReceiveCompleted: notices.add,
      getWebShares: () => const [],
    );

    await server.start();
    final target = DeviceInfo(
      id: 'receiver-1',
      alias: '测试电视盒',
      ip: '127.0.0.1',
      port: server.activePort,
      deviceType: DeviceType.tv,
      deviceModel: 'STB',
      lastSeen: DateTime.now(),
    );

    final client = TransferClient(
      settings: sendSettings,
      onTransferUpdated: (_) {},
      onTransferRemoved: (_) {},
    );

    try {
      // 1. Pre-populate a 1 MB partial file to verify resumable transfer
      final items = await TransferClient.collectItemsFromPaths([srcFile.path]);
      expect(items.length, 1);
      final item = items.first;
      final transferKey = '${item.relativePath}|${item.size}|${item.lastModifiedMs}';
      final keyHash = sha256
          .convert(utf8.encode('${sendSettings.deviceId}_${transferKey}_${item.size}'))
          .toString()
          .substring(0, 24);
      final partDir = Directory(p.join(recvDir.path, '.lt_partial'))..createSync();
      final partFile = File(p.join(partDir.path, '$keyHash.ltpart'));
      await partFile.writeAsBytes(data.sublist(0, 1024 * 1024));

      // Send file (should resume from 1 MB and verify SHA-256)
      final fileRes = await client.sendFiles(target, items);
      expect(fileRes.ok, true, reason: fileRes.message);
      expect(notices.length, 1);
      expect(notices.first.isText, false);
      final savedFile = File(notices.first.savedPaths.first);
      expect(savedFile.existsSync(), true);
      final actualHash = sha256.convert(await savedFile.readAsBytes()).toString();
      expect(actualHash, expectedHash);

      // 2. Send text/URL
      const urlText = 'https://example.org/resource/config?id=12345';
      final textRes = await client.sendText(target, urlText);
      expect(textRes.ok, true, reason: textRes.message);
      expect(notices.length, 2);
      expect(notices.last.isText, true);
      expect(notices.last.textContent, urlText);

      // 3. Check embedded Web UI responds 200 OK
      final httpClient = HttpClient();
      final req = await httpClient.getUrl(Uri.parse('${target.baseUrl}/web'));
      final res = await req.close();
      final html = await res.transform(utf8.decoder).join();
      expect(res.statusCode, 200);
      expect(html.contains('LocalTransfer 网页互传'), true);
      httpClient.close(force: true);
    } finally {
      await server.stop();
      if (tempRoot.existsSync()) {
        await tempRoot.delete(recursive: true);
      }
    }
  });
}
