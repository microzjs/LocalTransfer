import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/device_info.dart';
import '../models/transfer_models.dart';
import 'adb/box_assistant_controller.dart';
import 'bluetooth_service.dart';
import 'discovery_service.dart';
import 'network_utils.dart';
import 'platform_bridge.dart';
import 'settings_service.dart';
import 'transfer_client.dart';
import 'transfer_server.dart';

class AppController extends ChangeNotifier {
  final SettingsService settings = SettingsService();
  final BoxAssistantController boxAssistant = BoxAssistantController();
  final BluetoothTransferService bluetooth = BluetoothTransferService();
  late final DiscoveryService discovery;
  late final TransferServer server;
  late final TransferClient client;

  List<PairedBtDevice> pairedBluetoothDevices = [];
  final Map<String, PairedBtDevice> _discoveredBtByAddr = {};
  bool bluetoothListening = false;
  bool isScanningBluetooth = false;
  String localBluetoothName = '';
  bool localBluetoothDiscoverable = false;
  String appVersion = PlatformBridge.fallbackAppVersion;

  /// Combined list: paired devices first, then newly discovered nearby devices
  List<PairedBtDevice> get allBluetoothDevices {
    final map = <String, PairedBtDevice>{};
    for (final d in pairedBluetoothDevices) {
      map[d.address.toUpperCase()] = d;
    }
    for (final d in _discoveredBtByAddr.values) {
      final key = d.address.toUpperCase();
      if (!map.containsKey(key)) {
        map[key] = d;
      }
    }
    final list = map.values.toList();
    list.sort((a, b) {
      if (a.bonded != b.bonded) return a.bonded ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  List<LanInterface> localInterfaces = [];
  String? selectedLocalIp;

  final Map<String, DeviceInfo> _devicesById = {};
  final Map<String, ActiveTransfer> _activeTransfers = {};
  final List<PendingSendItem> pendingFiles = [];
  final List<SharedWebItem> webShares = [];

  IncomingTransferPrompt? pendingApproval;
  ReceivedNotice? currentNotice;
  String? draftTextFromShare;

  bool isInitialized = false;
  bool isScanningSubnet = false;
  double scanProgress = 0.0;
  String? serverError;
  int currentTabIndex = 0; // 0: 接收, 1: 发送, 2: 网页互传, 3: 设置

  List<DeviceInfo> get devices {
    final list = _devicesById.values.toList();
    list.sort((a, b) {
      final at = settings.isTrusted(a.id) ? 0 : 1;
      final bt = settings.isTrusted(b.id) ? 0 : 1;
      if (at != bt) return at.compareTo(bt);
      return a.alias.toLowerCase().compareTo(b.alias.toLowerCase());
    });
    return list;
  }

  List<ActiveTransfer> get activeTransfers => _activeTransfers.values.toList();

  String get primaryIp =>
      selectedLocalIp ??
      (localInterfaces.isNotEmpty ? localInterfaces.first.ip : '127.0.0.1');

  String get webUrl => 'http://$primaryIp:${server.activePort}';

  String get connectQrPayload =>
      'localtransfer://connect?ip=$primaryIp&port=${server.activePort}'
      '&name=${Uri.encodeQueryComponent(settings.alias)}';

  Future<void> init({List<String> initialCliPaths = const []}) async {
    await settings.init();
    appVersion = await PlatformBridge.getAppVersion();
    await boxAssistant.init();
    await refreshLocalInterfaces();

    discovery = DiscoveryService(
      settings: settings,
      getActivePort: () => server.activePort,
      onDeviceDiscovered: _handleDeviceDiscovered,
      onDevicesPruned: _pruneStaleDevices,
    );

    server = TransferServer(
      settings: settings,
      onRequestApproval: _handleIncomingApprovalRequest,
      onTransferUpdated: _handleTransferUpdated,
      onTransferRemoved: _handleTransferRemoved,
      onReceiveCompleted: _handleReceiveCompleted,
      getWebShares: () => webShares,
    );

    client = TransferClient(
      settings: settings,
      onTransferUpdated: _handleTransferUpdated,
      onTransferRemoved: _handleTransferRemoved,
    );

    await _startServices();
    await _initBluetooth();

    // Handle initial Windows CLI args (e.g. Right-click -> Send To LocalTransfer)
    if (initialCliPaths.isNotEmpty) {
      await addPathsToSendQueue(initialCliPaths);
      currentTabIndex = 1;
    }

    // Handle Android System Share Intent (cold & warm starts)
    if (Platform.isAndroid) {
      PlatformBridge.setShareIntentHandler(_handleAndroidSharePayload);
      final initialShare = await PlatformBridge.consumeInitialAndroidShare();
      if (initialShare != null) {
        await _handleAndroidSharePayload(initialShare);
      }
    }

    isInitialized = true;
    notifyListeners();
  }

  Future<void> _startServices() async {
    serverError = null;
    try {
      await server.start();
    } catch (e) {
      serverError = '服务端口 ${settings.port} 启动失败：$e';
    }
    await discovery.start();
    notifyListeners();
  }

  Future<void> restartServer() async {
    await server.stop();
    await discovery.stop();
    await _startServices();
    await _initBluetooth();
  }

  Future<void> refreshLocalInterfaces() async {
    localInterfaces = await NetworkUtils.getLocalIpv4Interfaces();
    if (selectedLocalIp == null ||
        !localInterfaces.any((e) => e.ip == selectedLocalIp)) {
      selectedLocalIp = localInterfaces.isNotEmpty ? localInterfaces.first.ip : null;
    }
    notifyListeners();
  }

  void selectLocalIp(String ip) {
    selectedLocalIp = ip;
    notifyListeners();
  }

  void setTab(int index) {
    if (currentTabIndex == index) return;
    currentTabIndex = index;
    notifyListeners();
  }

  void _handleDeviceDiscovered(DeviceInfo device) {
    _devicesById[device.id] = device;
    notifyListeners();
  }

  void _pruneStaleDevices() {
    final now = DateTime.now();
    bool changed = false;
    _devicesById.removeWhere((_, d) {
      final stale = now.difference(d.lastSeen).inSeconds > 35;
      if (stale) changed = true;
      return stale;
    });
    if (changed) notifyListeners();
  }

  Future<void> refreshDevices() async {
    await refreshLocalInterfaces();
    await discovery.announceNow(requestReply: true);
    // Also re-probe existing known IPs so manually-added devices stay alive
    final existing = _devicesById.values.toList();
    for (final dev in existing) {
      unawaited(discovery.probeHost(dev.ip, port: dev.port));
    }
    notifyListeners();
  }

  Future<int> scanLanSubnet() async {
    if (isScanningSubnet) return 0;
    await refreshLocalInterfaces();
    if (selectedLocalIp == null) return 0;

    isScanningSubnet = true;
    scanProgress = 0.0;
    notifyListeners();

    try {
      return await discovery.scanLanSubnet(
        localIp: selectedLocalIp!,
        targetPort: settings.port,
        onProgress: (scanned, total) {
          scanProgress = total > 0 ? scanned / total : 1.0;
          notifyListeners();
        },
      );
    } finally {
      isScanningSubnet = false;
      scanProgress = 0.0;
      notifyListeners();
    }
  }

  Future<({DeviceInfo? device, String? error})> connectManualAddress(
    String rawInput,
  ) async {
    final parsed = DiscoveryService.parseAddressInput(
      rawInput,
      defaultPort: settings.port,
    );
    if (parsed == null) {
      return (device: null, error: '地址格式不正确，请输入如 192.168.1.100');
    }
    final dev = await discovery.probeHost(
      parsed.ip,
      port: parsed.port,
      timeout: const Duration(seconds: 3),
    );
    if (dev == null) {
      return (
        device: null,
        error: '无法连接 ${parsed.ip}:${parsed.port}，请确认对方已打开 LocalTransfer 且在同一局域网',
      );
    }
    return (device: dev, error: null);
  }

  Future<bool> _handleIncomingApprovalRequest(
    IncomingTransferPrompt prompt,
  ) async {
    // Reject if another prompt is already awaiting user response
    if (pendingApproval != null && !pendingApproval!.completer.isCompleted) {
      pendingApproval!.completer.complete(false);
    }
    pendingApproval = prompt;
    notifyListeners();

    try {
      return await prompt.completer.future.timeout(
        const Duration(seconds: 90),
        onTimeout: () => false,
      );
    } finally {
      if (pendingApproval?.sessionId == prompt.sessionId) {
        pendingApproval = null;
        notifyListeners();
      }
    }
  }

  void respondToApproval(bool accept, {bool alsoTrustSender = false}) {
    final prompt = pendingApproval;
    if (prompt == null) return;
    if (accept && alsoTrustSender && prompt.senderId.isNotEmpty) {
      if (!settings.isTrusted(prompt.senderId)) {
        settings.toggleTrusted(prompt.senderId, prompt.senderName);
      }
    }
    if (!prompt.completer.isCompleted) {
      prompt.completer.complete(accept);
    }
    pendingApproval = null;
    notifyListeners();
  }

  void _handleTransferUpdated(ActiveTransfer transfer) {
    _activeTransfers[transfer.sessionId] = transfer;
    notifyListeners();
  }

  void _handleTransferRemoved(String sessionId) {
    if (_activeTransfers.remove(sessionId) != null) {
      notifyListeners();
    }
  }

  void cancelActiveTransfer(ActiveTransfer transfer) {
    if (transfer.direction == TransferDirection.receive) {
      server.cancelSession(transfer.sessionId);
    } else {
      final peer = _devicesById.values
          .where((d) => d.ip == transfer.peerIp)
          .firstOrNull;
      client.cancelSession(transfer.sessionId, target: peer);
    }
  }

  Future<void> _handleReceiveCompleted(ReceivedNotice notice) async {
    bool actuallyCopied = false;
    List<LinkHelperApp> matchedApps = const [];

    if (notice.isText && notice.textContent != null) {
      if (settings.autoCopyText) {
        try {
          await Clipboard.setData(ClipboardData(text: notice.textContent!));
          actuallyCopied = true;
        } catch (_) {}
      }

      if (notice.openWithApp && Platform.isAndroid) {
        final urls = NetworkUtils.extractUrls(notice.textContent!);
        final candidateUrl = urls.isNotEmpty
            ? urls.first
            : (NetworkUtils.isLikelyUrl(notice.textContent!)
                ? notice.textContent!.trim()
                : '');
        if (candidateUrl.isNotEmpty) {
          matchedApps = await PlatformBridge.queryLinkHelperApps(candidateUrl);
        }
      }
    }

    currentNotice = ReceivedNotice(
      id: notice.id,
      senderName: notice.senderName,
      isText: notice.isText,
      textContent: notice.textContent,
      autoCopied: actuallyCopied,
      openWithApp: notice.openWithApp,
      linkHelperApps: matchedApps,
      savedPaths: notice.savedPaths,
      saveDir: notice.saveDir,
    );
    notifyListeners();
  }

  void dismissCurrentNotice() {
    currentNotice = null;
    notifyListeners();
  }

  Future<void> addPathsToSendQueue(List<String> paths) async {
    final collected = await TransferClient.collectItemsFromPaths(paths);
    if (collected.isEmpty) return;
    final existingPaths = pendingFiles.map((e) => e.localPath).toSet();
    for (final item in collected) {
      if (!existingPaths.contains(item.localPath)) {
        pendingFiles.add(item);
        existingPaths.add(item.localPath);
      }
    }
    notifyListeners();
  }

  void removePendingFile(int index) {
    if (index >= 0 && index < pendingFiles.length) {
      pendingFiles.removeAt(index);
      notifyListeners();
    }
  }

  void clearPendingFiles() {
    pendingFiles.clear();
    notifyListeners();
  }

  Future<({bool ok, String message})> sendQueuedFilesTo(DeviceInfo target) async {
    final snapshot = List<PendingSendItem>.from(pendingFiles);
    final result = await client.sendFiles(target, snapshot);
    if (result.ok) {
      pendingFiles.clear();
      notifyListeners();
    }
    return result;
  }

  Future<({bool ok, String message})> sendTextTo(
    DeviceInfo target,
    String text, {
    bool openWithApp = false,
  }) async {
    return client.sendText(target, text, openWithApp: openWithApp);
  }

  // Web Share management
  Future<void> addFilesToWebShare(List<String> paths) async {
    for (final filePath in paths) {
      final f = File(filePath);
      if (!f.existsSync()) continue;
      final stat = await f.stat();
      webShares.add(SharedWebItem(
        id: const Uuid().v4(),
        isText: false,
        title: p.basename(filePath),
        localPath: filePath,
        size: stat.size,
      ));
    }
    notifyListeners();
  }

  void addTextToWebShare(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    webShares.add(SharedWebItem(
      id: const Uuid().v4(),
      isText: true,
      title: '文本 / 链接',
      textContent: trimmed,
      size: trimmed.length,
    ));
    notifyListeners();
  }

  void removeWebShare(String id) {
    webShares.removeWhere((e) => e.id == id);
    notifyListeners();
  }

  void clearWebShares() {
    webShares.clear();
    notifyListeners();
  }

  Future<void> _handleAndroidSharePayload(IncomingSharePayload payload) async {
    if (payload.text != null && payload.text!.trim().isNotEmpty) {
      draftTextFromShare = payload.text!.trim();
    }
    if (payload.filePaths.isNotEmpty) {
      await addPathsToSendQueue(payload.filePaths);
    }
    currentTabIndex = 1; // Switch directly to Send tab
    notifyListeners();
  }

  void consumeDraftTextFromShare() {
    draftTextFromShare = null;
  }

  // Settings mutators that notify listeners
  Future<void> updateAlias(String alias) async {
    await settings.setAlias(alias);
    await discovery.announceNow();
    notifyListeners();
  }

  Future<void> updatePort(int port) async {
    if (port == settings.port) return;
    await settings.setPort(port);
    await restartServer();
    notifyListeners();
  }

  Future<void> updateSaveDir(String dir) async {
    await settings.setSaveDir(dir);
    notifyListeners();
  }

  Future<void> updateAutoAcceptMode(AutoAcceptMode mode) async {
    await settings.setAutoAcceptMode(mode);
    notifyListeners();
  }

  Future<void> updateAutoCopyText(bool value) async {
    await settings.setAutoCopyText(value);
    notifyListeners();
  }

  Future<void> updateForceTvMode(bool value) async {
    await settings.setForceTvMode(value);
    notifyListeners();
  }

  Future<void> updateMinimizeToTray(bool value) async {
    await settings.setMinimizeToTray(value);
    notifyListeners();
  }

  Future<void> updateWebTransferEnabled(bool value) async {
    await settings.setWebTransferEnabled(value);
    notifyListeners();
  }

  Future<void> toggleTrustedDevice(DeviceInfo device) async {
    await settings.toggleTrusted(device.id, device.alias);
    notifyListeners();
  }

  Future<void> removeTrustedDevice(String id) async {
    await settings.removeTrusted(id);
    notifyListeners();
  }

  Future<void> _initBluetooth() async {
    bluetooth.setCallbacks(
      onTextReceived: (senderName, text, openWithApp) {
        _handleReceiveCompleted(ReceivedNotice(
          id: const Uuid().v4(),
          senderName: '$senderName (蓝牙)',
          isText: true,
          textContent: text,
          autoCopied: settings.autoCopyText,
          openWithApp: openWithApp,
        ));
      },
      onFileReceived: (senderName, savedPath, fileName) {
        _activeTransfers.remove('bt_receive');
        _handleReceiveCompleted(ReceivedNotice(
          id: const Uuid().v4(),
          senderName: '$senderName (蓝牙)',
          isText: false,
          savedPaths: [savedPath],
          saveDir: settings.saveDir,
        ));
      },
      onProgress: (direction, fileName, sent, total) {
        final key = direction == 'send' ? 'bt_send' : 'bt_receive';
        final existing = _activeTransfers[key];
        final transfer = existing ??
            ActiveTransfer(
              sessionId: key,
              direction: direction == 'send'
                  ? TransferDirection.send
                  : TransferDirection.receive,
              peerName: '蓝牙设备',
              peerIp: 'Bluetooth',
              totalFiles: 1,
              currentFileName: fileName,
              totalBytes: total,
              startedAt: DateTime.now(),
              status: TransferStatus.transferring,
            );
        transfer.currentFileName = fileName;
        transfer.transferredBytes = sent;
        transfer.status =
            sent >= total ? TransferStatus.completed : TransferStatus.transferring;
        _activeTransfers[key] = transfer;
        notifyListeners();
        if (sent >= total) {
          Future.delayed(const Duration(seconds: 2), () {
            if (_activeTransfers.remove(key) != null) notifyListeners();
          });
        }
      },
      onDeviceFound: (device) {
        _discoveredBtByAddr[device.address.toUpperCase()] = device;
        notifyListeners();
      },
      onDiscoveryFinished: () {
        isScanningBluetooth = false;
        notifyListeners();
      },
      onBondStateChanged: (device) async {
        _discoveredBtByAddr[device.address.toUpperCase()] = device;
        pairedBluetoothDevices = await bluetooth.getPairedDevices();
        notifyListeners();
      },
    );

    final avail = await bluetooth.isAvailable();
    if (avail) {
      bluetoothListening = await bluetooth.startServer(settings.saveDir);
      pairedBluetoothDevices = await bluetooth.getPairedDevices();
      final info = await bluetooth.getLocalBluetoothInfo();
      localBluetoothName = info.name;
      localBluetoothDiscoverable = info.discoverable;
      notifyListeners();
    }
  }

  Future<bool> enableAndRefreshBluetooth() async {
    final granted = await bluetooth.requestPermission();
    if (!granted) return false;
    final avail = await bluetooth.isAvailable();
    if (!avail) return false;
    bluetoothListening = await bluetooth.startServer(settings.saveDir);
    pairedBluetoothDevices = await bluetooth.getPairedDevices();
    final info = await bluetooth.getLocalBluetoothInfo();
    localBluetoothName = info.name;
    localBluetoothDiscoverable = info.discoverable;
    notifyListeners();
    return true;
  }

  Future<bool> startBluetoothScan() async {
    final ok = await enableAndRefreshBluetooth();
    if (!ok) return false;
    _discoveredBtByAddr.clear();
    isScanningBluetooth = true;
    notifyListeners();
    final started = await bluetooth.startDiscovery();
    if (!started) {
      isScanningBluetooth = false;
      notifyListeners();
    }
    return started;
  }

  Future<bool> makeBluetoothDiscoverable({int durationSeconds = 300}) async {
    final ok = await enableAndRefreshBluetooth();
    if (!ok) return false;
    final res = await bluetooth.makeDiscoverable(durationSeconds: durationSeconds);
    Future.delayed(const Duration(seconds: 2), () async {
      final info = await bluetooth.getLocalBluetoothInfo();
      localBluetoothName = info.name;
      localBluetoothDiscoverable = info.discoverable;
      notifyListeners();
    });
    return res;
  }

  Future<bool> pairBluetoothDevice(String address) async {
    return bluetooth.pairDevice(address);
  }

  Future<({bool ok, String message})> sendTextViaBluetooth(
    PairedBtDevice device,
    String text, {
    bool openWithApp = false,
  }) async {
    return bluetooth.sendText(
      address: device.address,
      senderName: settings.alias,
      text: text,
      openWithApp: openWithApp,
    );
  }

  Future<({bool ok, String message})> sendQueuedFilesViaBluetooth(
    PairedBtDevice device,
  ) async {
    final snapshot = List<PendingSendItem>.from(pendingFiles);
    if (snapshot.isEmpty) return (ok: false, message: '请先选择待发送文件');
    int okCount = 0;
    String lastMsg = '';
    for (final item in snapshot) {
      final res = await bluetooth.sendFile(
        address: device.address,
        senderName: settings.alias,
        filePath: item.localPath,
        fileName: item.fileName,
      );
      lastMsg = res.message;
      if (res.ok) {
        okCount++;
      } else {
        return (ok: false, message: '${item.fileName}: $lastMsg');
      }
    }
    pendingFiles.clear();
    notifyListeners();
    return (ok: true, message: '已通过蓝牙发送 $okCount 个文件至 ${device.name}');
  }

  @override
  void dispose() {
    discovery.stop();
    server.stop();
    bluetooth.stopServer();
    boxAssistant.dispose();
    super.dispose();
  }
}
