import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/transfer_models.dart';

class IncomingSharePayload {
  final String? text;
  final List<String> filePaths;

  const IncomingSharePayload({this.text, this.filePaths = const []});

  bool get isEmpty =>
      (text == null || text!.trim().isEmpty) && filePaths.isEmpty;
}

class PlatformBridge {
  static const String fallbackAppVersion = '1.3.2';
  static const MethodChannel _channel = MethodChannel('com.localtransfer/native');

  static Future<String> getAppVersion() async {
    if (Platform.isAndroid) {
      try {
        final v = await _channel.invokeMethod<String>('getAppVersion');
        if (v != null && v.trim().isNotEmpty) return v.trim();
      } catch (_) {}
    }
    return fallbackAppVersion;
  }

  static void setShareIntentHandler(
    void Function(IncomingSharePayload payload) onShare,
  ) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareReceived' && call.arguments is Map) {
        final map = Map<String, dynamic>.from(call.arguments as Map);
        final payload = _parseShareMap(map);
        if (!payload.isEmpty) {
          onShare(payload);
        }
      }
    });
  }

  static Future<IncomingSharePayload?> consumeInitialAndroidShare() async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<dynamic>('getInitialShare');
      if (res is Map) {
        final payload = _parseShareMap(Map<String, dynamic>.from(res));
        return payload.isEmpty ? null : payload;
      }
    } catch (_) {}
    return null;
  }

  static IncomingSharePayload _parseShareMap(Map<String, dynamic> map) {
    final text = map['text'] as String?;
    final rawPaths = map['filePaths'] as List<dynamic>? ?? const [];
    final paths = rawPaths.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    return IncomingSharePayload(text: text, filePaths: paths);
  }

  static Future<bool> isAndroidTv() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('isAndroidTv') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isAndroidTablet() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('isAndroidTablet') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String> getDeviceModel() async {
    if (Platform.isWindows) {
      return 'Windows';
    }
    if (Platform.isAndroid) {
      try {
        final model = await _channel.invokeMethod<String>('getDeviceModel');
        if (model != null && model.trim().isNotEmpty) return model.trim();
      } catch (_) {}
    }
    return Platform.operatingSystem;
  }

  static Future<String?> getAndroidDownloadDir() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getDownloadDir');
    } catch (_) {
      return null;
    }
  }

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('acquireMulticastLock');
    } catch (_) {}
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('releaseMulticastLock');
    } catch (_) {}
  }

  /// Returns: 'ok', 'permission_requested', or an error message string.
  static Future<String> installApk(String filePath) async {
    if (!Platform.isAndroid) return '仅支持安卓设备安装 APK';
    try {
      final result = await _channel.invokeMethod<String>(
        'installApk',
        {'path': filePath},
      );
      return result ?? 'ok';
    } catch (e) {
      return '无法唤起安装：$e';
    }
  }

  static Future<void> openFileOrFolder(String path, {bool isFolder = false}) async {
    if (Platform.isWindows) {
      if (isFolder) {
        await Process.start('explorer.exe', [path], mode: ProcessStartMode.detached);
      } else {
        await Process.start('explorer.exe', ['/select,', path], mode: ProcessStartMode.detached);
      }
      return;
    }
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('openFile', {'path': path});
      } catch (_) {}
    }
  }

  static Future<List<LinkHelperApp>> queryLinkHelperApps(String url) async {
    if (!Platform.isAndroid || url.trim().isEmpty) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'queryLinkHelperApps',
        {'url': url.trim()},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((m) => LinkHelperApp(
                label: (m['label'] ?? '').toString(),
                packageName: (m['packageName'] ?? '').toString(),
                activityName: (m['activityName'] ?? '').toString(),
                uri: (m['uri'] ?? '').toString(),
              ))
          .where((a) => a.packageName.isNotEmpty && a.uri.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> launchLinkHelperApp(LinkHelperApp app) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'launchLinkHelperApp',
            {
              'packageName': app.packageName,
              'activityName': app.activityName,
              'uri': app.uri,
            },
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static String? getWindowsSendToShortcutPath() {
    if (!Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    return p.join(
      appData,
      'Microsoft',
      'Windows',
      'SendTo',
      'LocalTransfer.lnk',
    );
  }

  static bool isWindowsSendToInstalled() {
    final shortcut = getWindowsSendToShortcutPath();
    if (shortcut == null) return false;
    return File(shortcut).existsSync();
  }

  static Future<bool> setWindowsSendToEnabled(bool enable) async {
    if (!Platform.isWindows) return false;
    final shortcut = getWindowsSendToShortcutPath();
    if (shortcut == null) return false;
    if (!enable) {
      final f = File(shortcut);
      if (f.existsSync()) {
        await f.delete();
      }
      return true;
    }
    final exePath = Platform.resolvedExecutable;
    final workDir = p.dirname(exePath);
    final escapedShortcut = shortcut.replaceAll("'", "''");
    final escapedExe = exePath.replaceAll("'", "''");
    final escapedWorkDir = workDir.replaceAll("'", "''");
    final script =
        "\$ws = New-Object -ComObject WScript.Shell; "
        "\$s = \$ws.CreateShortcut('$escapedShortcut'); "
        "\$s.TargetPath = '$escapedExe'; "
        "\$s.WorkingDirectory = '$escapedWorkDir'; "
        "\$s.Description = '使用 LocalTransfer 发送到局域网设备'; "
        "\$s.Save();";
    final result = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-Command', script],
    );
    return result.exitCode == 0;
  }
}
