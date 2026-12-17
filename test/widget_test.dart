import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_transfer/models/device_info.dart';
import 'package:local_transfer/models/transfer_models.dart';
import 'package:local_transfer/services/adb/adb_crypto.dart';
import 'package:local_transfer/services/adb/apk_inspector.dart';
import 'package:local_transfer/services/adb/app_catalog.dart';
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
    expect(NetworkUtils.isLikelyUrl('https://example.com/page?id=123'), true);
    expect(NetworkUtils.isLikelyUrl('普通中文备忘录内容'), false);

    final p1 = DiscoveryService.parseAddressInput('192.168.1.100');
    expect(p1?.ip, '192.168.1.100');
    expect(p1?.port, 53318);

    final p2 = DiscoveryService.parseAddressInput(
      'localtransfer://connect?ip=192.168.1.100&port=54000&name=TV',
    );
    expect(p2?.ip, '192.168.1.100');
    expect(p2?.port, 54000);

    final p3 = DiscoveryService.parseAddressInput('http://192.168.1.100:53318/web');
    expect(p3?.ip, '192.168.1.100');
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

      // 2. Send text/URL with link helper flag
      const urlText = 'https://example.org/resource/config?id=12345';
      final textRes = await client.sendText(target, urlText, openWithApp: true);
      expect(textRes.ok, true, reason: textRes.message);
      expect(notices.length, 2);
      expect(notices.last.isText, true);
      expect(notices.last.textContent, urlText);
      expect(notices.last.openWithApp, true);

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

  test('ADB RSA-2048 keygen, public key encoding, and token signing', () {
    final kp = AdbKeyPair.generateNew();
    final pubBytes = kp.encodeAdbPublicKey();
    expect(pubBytes.last, 0);
    final pubStr = utf8.decode(pubBytes.sublist(0, pubBytes.length - 1));
    expect(pubStr.contains(' localtransfer@android'), true);
    final rawStruct = base64Decode(pubStr.split(' ').first);
    expect(rawStruct.length, 524);

    final token = Uint8List.fromList(List<int>.generate(20, (i) => i + 1));
    final sig = kp.signToken(token);
    expect(sig.length, 256);

    // Mathematically verify RSA signature: sig^e mod n ends with SHA-1 DigestInfo + token
    BigInt sigInt = BigInt.zero;
    for (final b in sig) {
      sigInt = (sigInt << 8) | BigInt.from(b);
    }
    final recovered = sigInt.modPow(kp.publicExponent, kp.modulus);
    final recHex = recovered.toRadixString(16).padLeft(512, '0');
    // PKCS#1 v1.5 type 1 header + SHA-1 DigestInfo + 20-byte token
    expect(recHex.startsWith('0001ffff'), true);
    expect(recHex.contains('003021300906052b0e03021a05000414'), true);
    expect(recHex.endsWith('0102030405060708090a0b0c0d0e0f1011121314'), true);
  });

  test('APK inspector checks ADBKeyboard.apk cleanly', () async {
    final res = await ApkInspector.inspect(
      'assets/ADBKeyboard.apk',
      ['armeabi-v7a', 'armeabi'],
    );
    expect(res.compatible, true);
    expect(res.isSplitArchive, false);
  });

  test('AppCatalog returns accurate safety tiers and overlay fallback', () {
    final fb = AppCatalog.lookup('com.android.tv.feedbackconsent', isSystem: true);
    expect(fb.level, RemovalLevel.recommended);
    expect(fb.displayName.isNotEmpty, true);

    final sysui = AppCatalog.lookup('com.android.systemui', isSystem: true);
    expect(sysui.level, RemovalLevel.unsafe);
    expect(sysui.level.needsDangerConfirm, true);

    final ov = AppCatalog.lookup('com.realtek.atv.axel.overlay', isSystem: true);
    expect(ov.level, RemovalLevel.unsafe);

    final cts = AppCatalog.lookup('com.android.cts.priv.ctsshim', isSystem: true);
    expect(cts.level, RemovalLevel.recommended);
  });
}
