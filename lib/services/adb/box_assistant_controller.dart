import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network_utils.dart';
import 'adb_client.dart';
import 'adb_crypto.dart';
import 'apk_inspector.dart';
import 'app_catalog.dart';

class SavedBoxDevice {
  final String ip;
  final int port;
  final String name;
  final String model;
  final String androidVersion;
  final List<String> abis;

  const SavedBoxDevice({
    required this.ip,
    this.port = 5555,
    required this.name,
    this.model = '',
    this.androidVersion = '',
    this.abis = const [],
  });

  String get address => '$ip:$port';

  SavedBoxDevice copyWith({
    String? ip,
    int? port,
    String? name,
    String? model,
    String? androidVersion,
    List<String>? abis,
  }) {
    return SavedBoxDevice(
      ip: ip ?? this.ip,
      port: port ?? this.port,
      name: name ?? this.name,
      model: model ?? this.model,
      androidVersion: androidVersion ?? this.androidVersion,
      abis: abis ?? this.abis,
    );
  }

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'port': port,
        'name': name,
        'model': model,
        'androidVersion': androidVersion,
        'abis': abis,
      };

  factory SavedBoxDevice.fromJson(Map<String, dynamic> json) {
    return SavedBoxDevice(
      ip: json['ip'] as String,
      port: (json['port'] as num?)?.toInt() ?? 5555,
      name: (json['name'] as String?) ?? (json['ip'] as String),
      model: (json['model'] as String?) ?? '',
      androidVersion: (json['androidVersion'] as String?) ?? '',
      abis: (json['abis'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }
}

class BoxAppEntry {
  final String packageName;
  final bool isSystem;
  final bool isDisabled;
  final AppCatalogEntry catalog;

  const BoxAppEntry({
    required this.packageName,
    required this.isSystem,
    required this.isDisabled,
    required this.catalog,
  });
}

class BoxNetworkFixInfo {
  final String currentDate;
  final String timezone;
  final String ntpServer;
  final String captiveMode;
  final String captiveHttpsUrl;

  const BoxNetworkFixInfo({
    required this.currentDate,
    required this.timezone,
    required this.ntpServer,
    required this.captiveMode,
    required this.captiveHttpsUrl,
  });
}

class BoxInstallTaskState {
  final String fileName;
  final int index;
  final int total;
  final double progress;
  final String stage;

  const BoxInstallTaskState({
    required this.fileName,
    required this.index,
    required this.total,
    required this.progress,
    required this.stage,
  });
}

class BoxAssistantController extends ChangeNotifier {
  static const _kSavedBoxesKey = 'lt_saved_adb_boxes_v1';
  static const _kAdbImeId = 'com.android.adbkeyboard/.AdbIME';
  static const _kAdbImePkg = 'com.android.adbkeyboard';

  final AdbTcpClient _adb = AdbTcpClient();
  AdbKeyPair? _keyPair;

  List<SavedBoxDevice> savedBoxes = [];
  SavedBoxDevice? activeBox;

  bool isConnecting = false;
  bool awaitingTvAuth = false;
  bool isScanning = false;
  double scanProgress = 0.0;
  String? lastError;

  // Live connected box telemetry
  String boxModel = '';
  String boxAndroidVersion = '';
  List<String> boxAbis = [];
  String boxStorageInfo = '';
  String boxMemInfo = '';

  // Feature 2: Install state
  BoxInstallTaskState? installState;

  // Feature 4: Text input / ADBKeyBoard state
  bool adbKeyboardActive = false;
  String? _previousImeId;

  // Feature 5: Installed apps
  bool loadingApps = false;
  List<BoxAppEntry> installedApps = [];

  // Feature 6: NTP & Captive Portal status
  BoxNetworkFixInfo? networkFixInfo;
  bool loadingNetworkFix = false;

  // Feature 7: Screenshot
  bool capturingScreenshot = false;
  Uint8List? lastScreenshotBytes;

  bool get isConnected => _adb.isConnected && activeBox != null;

  Future<void> init() async {
    await _loadSavedBoxes();
  }

  Future<void> _loadSavedBoxes() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kSavedBoxesKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        savedBoxes = list
            .map((e) => SavedBoxDevice.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _persistSavedBoxes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kSavedBoxesKey,
      jsonEncode(savedBoxes.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> upsertSavedBox(SavedBoxDevice box) async {
    final idx = savedBoxes.indexWhere(
      (b) => b.ip == box.ip && b.port == box.port,
    );
    if (idx >= 0) {
      savedBoxes[idx] = box;
    } else {
      savedBoxes.insert(0, box);
    }
    await _persistSavedBoxes();
    notifyListeners();
  }

  Future<void> renameSavedBox(SavedBoxDevice box, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final updated = box.copyWith(name: trimmed);
    await upsertSavedBox(updated);
    if (activeBox?.address == box.address) {
      activeBox = updated;
      notifyListeners();
    }
  }

  Future<void> removeSavedBox(SavedBoxDevice box) async {
    if (activeBox?.address == box.address) {
      await disconnect();
    }
    savedBoxes.removeWhere((b) => b.ip == box.ip && b.port == box.port);
    await _persistSavedBoxes();
    notifyListeners();
  }

  /// Feature 1: Scan LAN `/24` for open ADB TCP port 5555
  Future<List<String>> scanLanForBoxes(String localIp, {int port = 5555}) async {
    if (isScanning) return const [];
    final prefix = NetworkUtils.getSubnetPrefix(localIp);
    if (prefix == null) return const [];

    isScanning = true;
    scanProgress = 0.0;
    notifyListeners();

    final found = <String>[];
    int scanned = 0;
    const total = 254;
    const batchSize = 36;

    try {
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
            try {
              final sock = await Socket.connect(
                ip,
                port,
                timeout: const Duration(milliseconds: 450),
              );
              sock.destroy();
              found.add(ip);
            } catch (_) {}
            scanned++;
          }());
        }
        await Future.wait(futures);
        scanProgress = scanned / total;
        notifyListeners();
      }

      for (final ip in found) {
        final exists = savedBoxes.any((b) => b.ip == ip && b.port == port);
        if (!exists) {
          savedBoxes.insert(
            0,
            SavedBoxDevice(ip: ip, port: port, name: '电视盒 ($ip)'),
          );
        }
      }
      if (found.isNotEmpty) {
        await _persistSavedBoxes();
      }
    } finally {
      isScanning = false;
      scanProgress = 0.0;
      notifyListeners();
    }
    return found;
  }

  /// Connect via pure-Dart TCP ADB to [ip]:[port]
  Future<({bool ok, String message})> connect(String ip, {int port = 5555}) async {
    isConnecting = true;
    awaitingTvAuth = false;
    lastError = null;
    notifyListeners();

    try {
      _keyPair ??= await AdbKeyPair.loadOrGenerate();
      await _adb.connect(
        ip,
        port,
        keyPair: _keyPair!,
        onAwaitingDeviceAuth: () {
          awaitingTvAuth = true;
          notifyListeners();
        },
      );

      awaitingTvAuth = false;
      await _refreshBoxProperties();

      final existing = savedBoxes
          .where((b) => b.ip == ip && b.port == port)
          .firstOrNull;
      final device = SavedBoxDevice(
        ip: ip,
        port: port,
        name: existing != null && !existing.name.startsWith('电视盒 (')
            ? existing.name
            : (boxModel.isNotEmpty ? boxModel : '电视盒 ($ip)'),
        model: boxModel,
        androidVersion: boxAndroidVersion,
        abis: boxAbis,
      );
      activeBox = device;
      await upsertSavedBox(device);
      await _checkAdbKeyboardStatus();

      return (ok: true, message: '已连接 ${device.name}');
    } catch (e) {
      lastError = '$e';
      activeBox = null;
      return (ok: false, message: '连接失败：$e');
    } finally {
      isConnecting = false;
      awaitingTvAuth = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    await _adb.disconnect();
    activeBox = null;
    adbKeyboardActive = false;
    installedApps = [];
    networkFixInfo = null;
    notifyListeners();
  }

  Future<void> _refreshBoxProperties() async {
    final raw = await _adb.runShell(
      'echo "MODEL=\$(getprop ro.product.model)"; '
      'echo "REL=\$(getprop ro.build.version.release)"; '
      'echo "ABIS=\$(getprop ro.product.cpu.abilist)"; '
      'echo "ABI=\$(getprop ro.product.cpu.abi)"; '
      'echo "DF=\$(df -h /data | tail -n 1)"; '
      'echo "MEM=\$(cat /proc/meminfo | head -n 3 | tr "\\n" ";")"',
    );
    String abiPrimary = '';
    List<String> abiList = [];
    for (final line in raw.split('\n')) {
      if (line.startsWith('MODEL=')) boxModel = line.substring(6).trim();
      if (line.startsWith('REL=')) boxAndroidVersion = line.substring(4).trim();
      if (line.startsWith('ABI=')) abiPrimary = line.substring(4).trim();
      if (line.startsWith('ABIS=')) {
        abiList = line
            .substring(5)
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      if (line.startsWith('DF=')) {
        final cols = line.substring(3).trim().split(RegExp(r'\s+'));
        if (cols.length >= 5) {
          boxStorageInfo = '已用 ${cols[2]} / 总计 ${cols[1]} (剩余 ${cols[3]})';
        }
      }
      if (line.startsWith('MEM=')) {
        final totalMatch = RegExp(r'MemTotal:\s+(\d+)').firstMatch(line);
        final availMatch = RegExp(r'MemAvailable:\s+(\d+)').firstMatch(line);
        if (totalMatch != null && availMatch != null) {
          final totMb = (int.parse(totalMatch.group(1)!) / 1024).round();
          final availMb = (int.parse(availMatch.group(1)!) / 1024).round();
          boxMemInfo = '可用 $availMb MB / $totMb MB';
        }
      }
    }
    boxAbis = abiList.isNotEmpty
        ? abiList
        : (abiPrimary.isNotEmpty ? [abiPrimary] : []);
  }

  /// Feature 2: Inspect packages against connected box ABI before installing
  Future<List<PackageInspection>> inspectPackages(List<String> filePaths) async {
    final results = <PackageInspection>[];
    for (final fp in filePaths) {
      results.add(await ApkInspector.inspect(fp, boxAbis));
    }
    return results;
  }

  /// Feature 2: Batch silent install `.apk` / `.xapk` / `.apkm` via ADB
  Future<List<({String fileName, bool ok, String detail})>> installPackages(
    List<String> filePaths,
  ) async {
    if (!isConnected) {
      return [
        (fileName: '', ok: false, detail: '未连接到电视盒'),
      ];
    }

    final results = <({String fileName, bool ok, String detail})>[];
    for (int i = 0; i < filePaths.length; i++) {
      final path = filePaths[i];
      final fileName = p.basename(path);
      final ext = p.extension(path).toLowerCase();

      try {
        if (ext == '.xapk' || ext == '.apkm') {
          final res = await _installSplitArchive(path, i + 1, filePaths.length);
          results.add((fileName: fileName, ok: res.ok, detail: res.detail));
        } else {
          final res = await _installSingleApk(path, i + 1, filePaths.length);
          results.add((fileName: fileName, ok: res.ok, detail: res.detail));
        }
      } catch (e) {
        results.add((fileName: fileName, ok: false, detail: '异常：$e'));
      }
    }

    installState = null;
    notifyListeners();
    return results;
  }

  Future<({bool ok, String detail})> _installSingleApk(
    String apkPath,
    int index,
    int total,
  ) async {
    final file = File(apkPath);
    final fileName = p.basename(apkPath);
    const remoteTmp = '/data/local/tmp/lt_install.apk';

    installState = BoxInstallTaskState(
      fileName: fileName,
      index: index,
      total: total,
      progress: 0,
      stage: '正在推送安装包...',
    );
    notifyListeners();

    await _adb.pushFile(
      file,
      remoteTmp,
      onProgress: (sent, tot) {
        installState = BoxInstallTaskState(
          fileName: fileName,
          index: index,
          total: total,
          progress: tot > 0 ? sent / tot : 0,
          stage: '正在推送安装包 (${(tot > 0 ? (sent * 100 / tot) : 0).toStringAsFixed(0)}%)',
        );
        notifyListeners();
      },
    );

    installState = BoxInstallTaskState(
      fileName: fileName,
      index: index,
      total: total,
      progress: 1.0,
      stage: '正在静默安装到盒子...',
    );
    notifyListeners();

    final out = await _adb.runShell(
      'pm install -r -d "$remoteTmp"; rc=\$?; rm -f "$remoteTmp"; echo "EXIT=\$rc"',
      timeout: const Duration(minutes: 3),
    );
    final ok = out.contains('Success') || out.contains('EXIT=0');
    return (ok: ok, detail: ok ? '安装成功' : out.trim());
  }

  Future<({bool ok, String detail})> _installSplitArchive(
    String archivePath,
    int index,
    int total,
  ) async {
    final fileName = p.basename(archivePath);
    installState = BoxInstallTaskState(
      fileName: fileName,
      index: index,
      total: total,
      progress: 0,
      stage: '正在解包并匹配盒子架构分包...',
    );
    notifyListeners();

    final tmpBase = await getTemporaryDirectory();
    final workDir = Directory(
      p.join(tmpBase.path, 'lt_xapk_${DateTime.now().millisecondsSinceEpoch}'),
    );

    try {
      final splits = await ApkInspector.extractMatchingSplits(
        archivePath,
        workDir,
        boxAbis,
      );
      if (splits.isEmpty) {
        return (ok: false, detail: '压缩包内未找到可用的 APK 分包');
      }

      if (splits.length == 1) {
        return await _installSingleApk(splits.first.path, index, total);
      }

      final createOut = await _adb.runShell('pm install-create -r -d');
      final m = RegExp(r'\[(\d+)\]').firstMatch(createOut);
      if (m == null) {
        return (ok: false, detail: '创建安装会话失败：$createOut');
      }
      final sessionId = m.group(1)!;
      final remotePaths = <String>[];

      try {
        for (int sIdx = 0; sIdx < splits.length; sIdx++) {
          final sf = splits[sIdx];
          final sz = await sf.length();
          final remotePath = '/data/local/tmp/lt_sp_$sIdx.apk';
          remotePaths.add(remotePath);

          await _adb.pushFile(
            sf,
            remotePath,
            onProgress: (sent, tot) {
              final overall = (sIdx + (tot > 0 ? sent / tot : 1)) / splits.length;
              installState = BoxInstallTaskState(
                fileName: fileName,
                index: index,
                total: total,
                progress: overall,
                stage: '推送分包 ${sIdx + 1}/${splits.length}...',
              );
              notifyListeners();
            },
          );

          final writeOut = await _adb.runShell(
            'pm install-write -S $sz $sessionId split_$sIdx.apk "$remotePath"',
            timeout: const Duration(minutes: 2),
          );
          if (!writeOut.contains('Success')) {
            await _adb.runShell('pm install-abandon $sessionId');
            return (ok: false, detail: '写入分包失败：$writeOut');
          }
        }

        installState = BoxInstallTaskState(
          fileName: fileName,
          index: index,
          total: total,
          progress: 1.0,
          stage: '正在提交分包安装...',
        );
        notifyListeners();

        final commitOut = await _adb.runShell(
          'pm install-commit $sessionId',
          timeout: const Duration(minutes: 3),
        );
        final ok = commitOut.contains('Success');
        return (ok: ok, detail: ok ? '安装成功（共 ${splits.length} 个分包）' : commitOut.trim());
      } finally {
        if (remotePaths.isNotEmpty) {
          final quoted = remotePaths.map((e) => '"$e"').join(' ');
          await _adb.runShell('rm -f $quoted').catchError((_) => '');
        }
      }
    } finally {
      if (workDir.existsSync()) {
        await workDir.delete(recursive: true).catchError((_) => workDir);
      }
    }
  }

  /// Feature 3: Virtual Remote Control
  Future<void> sendKeyEvent(int keyCode) async {
    if (!isConnected) return;
    try {
      await _adb.runShell('input keyevent $keyCode', timeout: const Duration(seconds: 6));
    } catch (_) {}
  }

  /// Feature 4: Direct text / URL input to TV focused text box (+ offline ADBKeyBoard)
  Future<void> _checkAdbKeyboardStatus() async {
    try {
      final cur = (await _adb.runShell('settings get secure default_input_method')).trim();
      adbKeyboardActive = cur == _kAdbImeId;
      if (!adbKeyboardActive && cur.isNotEmpty && cur != 'null') {
        _previousImeId = cur;
      }
    } catch (_) {}
  }

  Future<({bool ok, String message})> enableAdbKeyboard() async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    try {
      final cur = (await _adb.runShell('settings get secure default_input_method')).trim();
      if (cur.isNotEmpty && cur != 'null' && cur != _kAdbImeId) {
        _previousImeId = cur;
      }

      final pkgCheck = await _adb.runShell('pm path $_kAdbImePkg');
      if (!pkgCheck.contains('package:')) {
        final byteData = await rootBundle.load('assets/ADBKeyboard.apk');
        final bytes = byteData.buffer.asUint8List();
        const remoteApk = '/data/local/tmp/ADBKeyboard.apk';
        await _adb.pushBytes(bytes, remoteApk);
        final inst = await _adb.runShell(
          'pm install -r "$remoteApk"; rm -f "$remoteApk"',
          timeout: const Duration(seconds: 45),
        );
        if (!inst.contains('Success')) {
          return (ok: false, message: '安装内置输入法失败：$inst');
        }
      }

      await _adb.runShell('ime enable $_kAdbImeId && ime set $_kAdbImeId');
      adbKeyboardActive = true;
      notifyListeners();
      return (ok: true, message: '已启用 ADBKeyBoard，支持直接发送中文与长文本');
    } catch (e) {
      return (ok: false, message: '启用失败：$e');
    }
  }

  Future<({bool ok, String message})> restoreOriginalIme() async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    try {
      String? target = _previousImeId;
      if (target == null || target.isEmpty || target == _kAdbImeId) {
        final listOut = await _adb.runShell('ime list -s');
        for (final line in listOut.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isNotEmpty && trimmed != _kAdbImeId) {
            target = trimmed;
            break;
          }
        }
      }
      if (target != null && target.isNotEmpty) {
        await _adb.runShell('ime set "$target"');
      }
      adbKeyboardActive = false;
      notifyListeners();
      return (ok: true, message: '已恢复电视原输入法');
    } catch (e) {
      return (ok: false, message: '恢复失败：$e');
    }
  }

  /// Send text / URL directly into the TV's currently focused input field.
  /// [action]: null (none), 'enter', 'search', 'done'
  Future<({bool ok, String message})> sendTextToTv(
    String text, {
    String? action,
  }) async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    try {
      final hasNonAscii = text.codeUnits.any((c) => c > 126 || c < 32);

      if (text.isNotEmpty) {
        if (hasNonAscii || adbKeyboardActive) {
          if (!adbKeyboardActive) {
            final en = await enableAdbKeyboard();
            if (!en.ok) return en;
          }
          final b64 = base64Encode(utf8.encode(text));
          await _adb.runShell("am broadcast -a ADB_INPUT_B64 --es msg '$b64'");
        } else {
          // Pure printable ASCII (URLs, tokens, English): fast direct `input text`
          final escaped = _escapeForInputText(text);
          await _adb.runShell('input text "$escaped"');
        }
      }

      if (action == 'search') {
        if (adbKeyboardActive) {
          await _adb.runShell('am broadcast -a ADB_EDITOR_CODE --ei code 3');
        } else {
          await _adb.runShell('input keyevent 84');
        }
      } else if (action == 'done') {
        if (adbKeyboardActive) {
          await _adb.runShell('am broadcast -a ADB_EDITOR_CODE --ei code 6');
        } else {
          await _adb.runShell('input keyevent 66');
        }
      } else if (action == 'enter') {
        await _adb.runShell('input keyevent 66');
      }

      return (ok: true, message: '已发送到电视输入框');
    } catch (e) {
      return (ok: false, message: '发送失败：$e');
    }
  }

  Future<void> clearTvInputBox() async {
    if (!isConnected) return;
    if (adbKeyboardActive) {
      await _adb.runShell('am broadcast -a ADB_CLEAR_TEXT');
    } else {
      // Fallback: move to end and send repeated backspace or select-all + del
      await _adb.runShell('input keyevent 123 && input keyevent --longpress 67');
    }
  }

  String _escapeForInputText(String input) {
    final sb = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      if (ch == ' ') {
        sb.write('%s');
      } else if (r'\"$`&|;()<>?*[]!~#'.contains(ch) || ch == "'") {
        sb.write('\\$ch');
      } else {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  /// Feature 5: App Manager
  Future<void> refreshInstalledApps() async {
    if (!isConnected) return;
    loadingApps = true;
    notifyListeners();

    try {
      final thirdOut = await _adb.runShell('pm list packages -3');
      final sysOut = await _adb.runShell('pm list packages -s');
      final disOut = await _adb.runShell('pm list packages -d');

      Set<String> parsePkgs(String raw) => raw
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.startsWith('package:'))
          .map((l) => l.substring(8).trim())
          .where((p) => p.isNotEmpty)
          .toSet();

      final third = parsePkgs(thirdOut);
      final sys = parsePkgs(sysOut);
      final disabled = parsePkgs(disOut);

      final list = <BoxAppEntry>[
        ...third.map((pkg) => BoxAppEntry(
              packageName: pkg,
              isSystem: false,
              isDisabled: disabled.contains(pkg),
              catalog: AppCatalog.lookup(pkg, isSystem: false),
            )),
        ...sys.where((pkg) => !third.contains(pkg)).map((pkg) => BoxAppEntry(
              packageName: pkg,
              isSystem: true,
              isDisabled: disabled.contains(pkg),
              catalog: AppCatalog.lookup(pkg, isSystem: true),
            )),
      ];
      list.sort((a, b) {
        final orderA = _levelSortOrder(a.catalog.level);
        final orderB = _levelSortOrder(b.catalog.level);
        if (orderA != orderB) return orderA.compareTo(orderB);
        return a.packageName.compareTo(b.packageName);
      });
      installedApps = list;
    } finally {
      loadingApps = false;
      notifyListeners();
    }
  }

  Future<String> launchApp(String pkg) async {
    if (!isConnected) return '未连接';
    final out = await _adb.runShell(
      'monkey -p "$pkg" -c android.intent.category.LEANBACK_LAUNCHER 1 2>/dev/null '
      '|| monkey -p "$pkg" -c android.intent.category.LAUNCHER 1',
    );
    return out.contains('Events injected') ? '已启动 $pkg' : '已发送启动指令';
  }

  Future<String> forceStopApp(String pkg) async {
    if (!isConnected) return '未连接';
    await _adb.runShell('am force-stop "$pkg"');
    return '已强制停止 $pkg';
  }

  Future<String> clearAppData(String pkg) async {
    if (!isConnected) return '未连接';
    final out = await _adb.runShell('pm clear "$pkg"');
    return out.contains('Success') ? '已清除 $pkg 数据' : out.trim();
  }

  Future<({bool ok, String message})> uninstallApp(String pkg) async {
    if (!isConnected) return (ok: false, message: '未连接');
    final out = await _adb.runShell('pm uninstall "$pkg"');
    final ok = out.contains('Success');
    if (ok) {
      installedApps.removeWhere((e) => e.packageName == pkg);
      notifyListeners();
    }
    return (ok: ok, message: ok ? '已卸载 $pkg' : '卸载失败：${out.trim()}');
  }

  Future<({bool ok, String message})> setAppEnabled(String pkg, bool enable) async {
    if (!isConnected) return (ok: false, message: '未连接');
    final cmd = enable ? 'pm enable "$pkg"' : 'pm disable-user --user 0 "$pkg"';
    final out = await _adb.runShell(cmd);
    final ok = out.contains('new state');
    if (ok) {
      await refreshInstalledApps();
    }
    return (
      ok: ok,
      message: ok ? (enable ? '已恢复启用 $pkg' : '已禁用冻结 $pkg') : out.trim(),
    );
  }

  /// Batch freeze or restore multiple packages (Canta-style batch debloat)
  Future<({int succeeded, int failed})> batchSetAppsEnabled(
    List<String> packages,
    bool enable,
  ) async {
    if (!isConnected || packages.isEmpty) return (succeeded: 0, failed: 0);
    int okCount = 0;
    int failCount = 0;
    for (final pkg in packages) {
      final cmd = enable ? 'pm enable "$pkg"' : 'pm disable-user --user 0 "$pkg"';
      try {
        final out = await _adb.runShell(cmd);
        if (out.contains('new state')) {
          okCount++;
        } else {
          failCount++;
        }
      } catch (_) {
        failCount++;
      }
    }
    await refreshInstalledApps();
    return (succeeded: okCount, failed: failCount);
  }

  static int _levelSortOrder(RemovalLevel level) {
    switch (level) {
      case RemovalLevel.recommended:
        return 0;
      case RemovalLevel.advanced:
        return 1;
      case RemovalLevel.unlisted:
        return 2;
      case RemovalLevel.expert:
        return 3;
      case RemovalLevel.unsafe:
        return 4;
    }
  }

  /// Feature 6: One-Click NTP & Captive Portal Fix (for Google TV boxes in China)
  Future<void> refreshNetworkFixStatus() async {
    if (!isConnected) return;
    loadingNetworkFix = true;
    notifyListeners();

    try {
      final out = await _adb.runShell(
        'echo "DATE=\$(date "+%Y-%m-%d %H:%M:%S")"; '
        'echo "TZ=\$(getprop persist.sys.timezone)"; '
        'echo "NTP=\$(settings get global ntp_server)"; '
        'echo "CMODE=\$(settings get global captive_portal_mode)"; '
        'echo "CHTTPS=\$(settings get global captive_portal_https_url)"',
      );
      String dt = '', tz = '', ntp = '', cmode = '', chttps = '';
      for (final line in out.split('\n')) {
        if (line.startsWith('DATE=')) dt = line.substring(5).trim();
        if (line.startsWith('TZ=')) tz = line.substring(3).trim();
        if (line.startsWith('NTP=')) ntp = line.substring(4).trim();
        if (line.startsWith('CMODE=')) cmode = line.substring(6).trim();
        if (line.startsWith('CHTTPS=')) chttps = line.substring(7).trim();
      }
      networkFixInfo = BoxNetworkFixInfo(
        currentDate: dt,
        timezone: tz.isEmpty ? '未读取' : tz,
        ntpServer: (ntp.isEmpty || ntp == 'null') ? '系统默认' : ntp,
        captiveMode: (cmode.isEmpty || cmode == 'null') ? '默认 (1)' : cmode,
        captiveHttpsUrl: (chttps.isEmpty || chttps == 'null') ? '系统默认' : chttps,
      );
    } finally {
      loadingNetworkFix = false;
      notifyListeners();
    }
  }

  Future<({bool ok, String message})> applyChinaNtpAndCaptiveFix({
    String ntpServer = 'ntp.aliyun.com',
    String captiveUrl = 'https://connect.rom.miui.com/generate_204',
    bool disableCaptiveMode = false,
  }) async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    try {
      final cmds = <String>[
        'settings put global ntp_server "$ntpServer"',
      ];
      if (disableCaptiveMode) {
        cmds.add('settings put global captive_portal_mode 0');
      } else {
        cmds.add('settings put global captive_portal_mode 1');
        cmds.add('settings put global captive_portal_https_url "$captiveUrl"');
        cmds.add(
          'settings put global captive_portal_http_url "${captiveUrl.replaceFirst('https://', 'http://')}"',
        );
      }
      await _adb.runShell(cmds.join(' && '));
      await refreshNetworkFixStatus();
      return (ok: true, message: '已应用国内 NTP 与网络叹号修复（重启盒子或重连 Wi-Fi 立即生效）');
    } catch (e) {
      return (ok: false, message: '设置失败：$e');
    }
  }

  Future<({bool ok, String message})> resetNetworkFixToDefault() async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    try {
      await _adb.runShell(
        'settings delete global ntp_server; '
        'settings delete global captive_portal_mode; '
        'settings delete global captive_portal_https_url; '
        'settings delete global captive_portal_http_url',
      );
      await refreshNetworkFixStatus();
      return (ok: true, message: '已恢复系统默认 NTP 与网络检测配置');
    } catch (e) {
      return (ok: false, message: '恢复失败：$e');
    }
  }

  /// Feature 7: One-Click Screenshot (raw lossless PNG via ADB `exec:screencap -p`)
  Future<({bool ok, String message})> captureScreenshot() async {
    if (!isConnected) return (ok: false, message: '未连接到电视盒');
    capturingScreenshot = true;
    notifyListeners();

    try {
      final bytes = await _adb.runExecBytes('screencap -p');
      if (bytes.length < 8 ||
          bytes[0] != 0x89 ||
          bytes[1] != 0x50 ||
          bytes[2] != 0x4E ||
          bytes[3] != 0x47) {
        return (ok: false, message: '截屏数据异常（收到 ${bytes.length} 字节）');
      }
      lastScreenshotBytes = bytes;
      return (ok: true, message: '截屏成功');
    } catch (e) {
      return (ok: false, message: '截屏失败：$e');
    } finally {
      capturingScreenshot = false;
      notifyListeners();
    }
  }

  Future<({bool ok, String pathOrError})> saveScreenshot(String saveDir) async {
    final bytes = lastScreenshotBytes;
    if (bytes == null || bytes.isEmpty) {
      return (ok: false, pathOrError: '请先截取电视画面');
    }
    try {
      await Directory(saveDir).create(recursive: true);
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '')
          .replaceAll('-', '')
          .split('.')
          .first;
      final outPath = p.join(saveDir, 'TV_Screenshot_$ts.png');
      await File(outPath).writeAsBytes(bytes);
      return (ok: true, pathOrError: outPath);
    } catch (e) {
      return (ok: false, pathOrError: '保存失败：$e');
    }
  }

  @override
  void dispose() {
    _adb.disconnect();
    super.dispose();
  }
}
