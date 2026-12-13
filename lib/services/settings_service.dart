import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/device_info.dart';
import '../models/transfer_models.dart';
import 'platform_bridge.dart';

class SettingsService {
  static const _kDeviceId = 'lt_device_id';
  static const _kAlias = 'lt_alias';
  static const _kPort = 'lt_port';
  static const _kSaveDir = 'lt_save_dir';
  static const _kAutoAccept = 'lt_auto_accept';
  static const _kAutoCopyText = 'lt_auto_copy_text';
  static const _kTrustedIds = 'lt_trusted_ids';
  static const _kTrustedNames = 'lt_trusted_names';
  static const _kForceTvMode = 'lt_force_tv_mode';
  static const _kMinimizeToTray = 'lt_minimize_to_tray';
  static const _kWebEnabled = 'lt_web_enabled';

  late SharedPreferences _prefs;

  late String deviceId;
  late String alias;
  late int port;
  late String saveDir;
  late AutoAcceptMode autoAcceptMode;
  late bool autoCopyText;
  late Set<String> trustedDeviceIds;
  late Map<String, String> trustedDeviceNames;
  late bool isHardwareTv;
  late bool forceTvMode;
  late bool minimizeToTray;
  late bool webTransferEnabled;
  late DeviceType deviceType;
  late String deviceModel;

  bool get isTvMode => isHardwareTv || forceTvMode;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();

    isHardwareTv = await PlatformBridge.isAndroidTv();
    deviceModel = await PlatformBridge.getDeviceModel();
    deviceType = await _detectDeviceType();

    deviceId = _prefs.getString(_kDeviceId) ?? const Uuid().v4();
    await _prefs.setString(_kDeviceId, deviceId);

    alias = _prefs.getString(_kAlias) ?? _defaultAlias();
    port = _prefs.getInt(_kPort) ?? 53318;

    final savedDir = _prefs.getString(_kSaveDir);
    if (savedDir != null && savedDir.isNotEmpty) {
      saveDir = savedDir;
    } else {
      saveDir = await _resolveDefaultSaveDir();
    }

    final savedAutoAccept = _prefs.getString(_kAutoAccept);
    if (savedAutoAccept != null) {
      autoAcceptMode = AutoAcceptMode.fromString(savedAutoAccept);
    } else {
      // TV box defaults to auto-accept all for frictionless phone->TV sending
      autoAcceptMode = isHardwareTv ? AutoAcceptMode.all : AutoAcceptMode.ask;
    }

    autoCopyText = _prefs.getBool(_kAutoCopyText) ?? isHardwareTv;
    forceTvMode = _prefs.getBool(_kForceTvMode) ?? false;
    minimizeToTray = _prefs.getBool(_kMinimizeToTray) ?? Platform.isWindows;
    webTransferEnabled = _prefs.getBool(_kWebEnabled) ?? true;

    trustedDeviceIds = (_prefs.getStringList(_kTrustedIds) ?? const []).toSet();
    trustedDeviceNames = {};
    final rawNames = _prefs.getStringList(_kTrustedNames) ?? const [];
    for (final entry in rawNames) {
      final sep = entry.indexOf('|');
      if (sep > 0) {
        trustedDeviceNames[entry.substring(0, sep)] = entry.substring(sep + 1);
      }
    }

    await Directory(saveDir).create(recursive: true).catchError((_) async {
      saveDir = await _fallbackSaveDir();
      await Directory(saveDir).create(recursive: true);
      return Directory(saveDir);
    });
  }

  Future<DeviceType> _detectDeviceType() async {
    if (Platform.isWindows) return DeviceType.desktop;
    if (isHardwareTv) return DeviceType.tv;
    final isTablet = await PlatformBridge.isAndroidTablet();
    return isTablet ? DeviceType.tablet : DeviceType.phone;
  }

  String _defaultAlias() {
    if (Platform.isWindows) {
      final host = Platform.localHostname.trim();
      return host.isNotEmpty ? host : 'Windows电脑';
    }
    if (isHardwareTv) {
      return deviceModel.isNotEmpty ? '$deviceModel (电视盒)' : '客厅电视盒';
    }
    if (deviceModel.isNotEmpty) return deviceModel;
    return deviceType == DeviceType.tablet ? '安卓平板' : '安卓手机';
  }

  Future<String> _resolveDefaultSaveDir() async {
    if (Platform.isWindows) {
      final dl = await getDownloadsDirectory();
      if (dl != null) return p.join(dl.path, 'LocalTransfer');
      final docs = await getApplicationDocumentsDirectory();
      return p.join(docs.path, 'LocalTransfer');
    }
    if (Platform.isAndroid) {
      final nativeDir = await PlatformBridge.getAndroidDownloadDir();
      if (nativeDir != null && nativeDir.isNotEmpty) {
        return p.join(nativeDir, 'LocalTransfer');
      }
      final ext = await getExternalStorageDirectory();
      if (ext != null) return p.join(ext.path, 'LocalTransfer');
    }
    return _fallbackSaveDir();
  }

  Future<String> _fallbackSaveDir() async {
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, 'LocalTransfer');
  }

  Future<void> setAlias(String value) async {
    alias = value.trim().isEmpty ? _defaultAlias() : value.trim();
    await _prefs.setString(_kAlias, alias);
  }

  Future<void> setPort(int value) async {
    port = value.clamp(1024, 65535);
    await _prefs.setInt(_kPort, port);
  }

  Future<void> setSaveDir(String dirPath) async {
    await Directory(dirPath).create(recursive: true);
    saveDir = dirPath;
    await _prefs.setString(_kSaveDir, saveDir);
  }

  Future<void> setAutoAcceptMode(AutoAcceptMode mode) async {
    autoAcceptMode = mode;
    await _prefs.setString(_kAutoAccept, mode.name);
  }

  Future<void> setAutoCopyText(bool value) async {
    autoCopyText = value;
    await _prefs.setBool(_kAutoCopyText, value);
  }

  Future<void> setForceTvMode(bool value) async {
    forceTvMode = value;
    await _prefs.setBool(_kForceTvMode, value);
  }

  Future<void> setMinimizeToTray(bool value) async {
    minimizeToTray = value;
    await _prefs.setBool(_kMinimizeToTray, value);
  }

  Future<void> setWebTransferEnabled(bool value) async {
    webTransferEnabled = value;
    await _prefs.setBool(_kWebEnabled, value);
  }

  bool isTrusted(String id) => trustedDeviceIds.contains(id);

  Future<void> toggleTrusted(String id, String name) async {
    if (trustedDeviceIds.contains(id)) {
      trustedDeviceIds.remove(id);
      trustedDeviceNames.remove(id);
    } else {
      trustedDeviceIds.add(id);
      trustedDeviceNames[id] = name;
    }
    await _persistTrusted();
  }

  Future<void> removeTrusted(String id) async {
    trustedDeviceIds.remove(id);
    trustedDeviceNames.remove(id);
    await _persistTrusted();
  }

  Future<void> _persistTrusted() async {
    await _prefs.setStringList(_kTrustedIds, trustedDeviceIds.toList());
    await _prefs.setStringList(
      _kTrustedNames,
      trustedDeviceNames.entries.map((e) => '${e.key}|${e.value}').toList(),
    );
  }
}
