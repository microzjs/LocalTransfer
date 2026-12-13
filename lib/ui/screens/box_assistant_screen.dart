import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/adb/app_catalog.dart';
import '../../services/adb/box_assistant_controller.dart';
import '../../services/app_controller.dart';
import '../../services/discovery_service.dart';

class BoxAssistantScreen extends StatefulWidget {
  final AppController controller;

  const BoxAssistantScreen({super.key, required this.controller});

  @override
  State<BoxAssistantScreen> createState() => _BoxAssistantScreenState();
}

class _BoxAssistantScreenState extends State<BoxAssistantScreen> {
  int _subTab = 0; // 0: 遥控&输入, 1: 装应用, 2: 应用管理, 3: 截屏, 4: 时间/网络
  final TextEditingController _tvTextCtrl = TextEditingController();
  final TextEditingController _appSearchCtrl = TextEditingController();
  // App Manager filters (Canta-style)
  int _appScope = 1; // 0: 全部, 1: 系统应用, 2: 第三方, 3: 已冻结
  RemovalLevel? _levelFilter; // null = 全部等级
  bool _batchMode = false;
  final Set<String> _selectedPkgs = {};
  String? _expandedPkg;
  List<({String fileName, bool ok, String detail})> _lastInstallResults = [];

  BoxAssistantController get box => widget.controller.boxAssistant;

  @override
  void initState() {
    super.initState();
    box.addListener(_onChanged);
  }

  @override
  void dispose() {
    box.removeListener(_onChanged);
    _tvTextCtrl.dispose();
    _appSearchCtrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
    );
  }

  Future<void> _showAddIpDialog() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('连接电视盒 ADB'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('输入盒子局域网 IP（支持 IP:端口，默认 5555）'),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '例如 192.168.100.236',
                prefixIcon: Icon(Icons.tv_rounded),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (raw == null || raw.trim().isEmpty) return;

    final parsed = DiscoveryService.parseAddressInput(raw, defaultPort: 5555);
    if (parsed == null) {
      _snack('IP 格式不正确，请输入如 192.168.100.236');
      return;
    }
    final res = await box.connect(parsed.ip, port: parsed.port);
    _snack(res.message);
  }

  Future<void> _showRenameDialog(SavedBoxDevice dev) async {
    final ctrl = TextEditingController(text: dev.name);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名设备'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：客厅电视盒'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res != null && res.trim().isNotEmpty) {
      await box.renameSavedBox(dev, res);
    }
  }

  Future<void> _pickAndInstallPackages() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const ['apk', 'xapk', 'apkm'],
    );
    if (picked == null) return;
    final paths = picked.paths.whereType<String>().toList();
    if (paths.isEmpty) return;

    // Inspect ABI compatibility before installing
    final inspections = await box.inspectPackages(paths);
    final incompatible = inspections.where((e) => !e.compatible).toList();
    List<String> toInstall = paths;

    if (incompatible.isNotEmpty && mounted) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.orange),
              SizedBox(width: 8),
              Text('检测到架构不兼容'),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: incompatible
                  .map(
                    (e) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(e.warningMessage ?? ''),
                    ),
                  )
                  .toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('取消'),
            ),
            if (incompatible.length < paths.length)
              FilledButton.tonal(
                onPressed: () => Navigator.pop(ctx, 'skip'),
                child: const Text('仅安装兼容包'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'force'),
              child: const Text('仍强制尝试'),
            ),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'skip') {
        toInstall = inspections
            .where((e) => e.compatible)
            .map((e) => e.filePath)
            .toList();
      }
    }

    if (toInstall.isEmpty) return;
    setState(() => _lastInstallResults = []);
    final results = await box.installPackages(toInstall);
    if (!mounted) return;
    setState(() => _lastInstallResults = results);
    final okCount = results.where((r) => r.ok).length;
    _snack('安装完成：成功 $okCount / ${results.length}');
  }

  void _switchSubTab(int idx) {
    setState(() => _subTab = idx);
    if (idx == 2 && box.installedApps.isEmpty && !box.loadingApps) {
      box.refreshInstalledApps();
    } else if (idx == 4 && box.networkFixInfo == null && !box.loadingNetworkFix) {
      box.refreshNetworkFixStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 760;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isWide ? 18 : 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildConnectionCard(context),
            if (box.isConnected) ...[
              const SizedBox(height: 12),
              _buildSubTabBar(context),
              const SizedBox(height: 12),
              if (_subTab == 0) _buildRemoteAndTextTab(context, isWide),
              if (_subTab == 1) _buildInstallTab(context),
              if (_subTab == 2) _buildAppsTab(context),
              if (_subTab == 3) _buildScreenshotTab(context),
              if (_subTab == 4) _buildNetworkFixTab(context),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    if (box.isConnected && box.activeBox != null) {
      final dev = box.activeBox!;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: Colors.green, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${dev.name} (${dev.address})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: cs.error,
                    ),
                    onPressed: box.disconnect,
                    child: const Text('断开'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (box.boxAndroidVersion.isNotEmpty)
                    _tag(context, 'Android ${box.boxAndroidVersion}', cs.primary),
                  if (box.boxAbis.isNotEmpty)
                    _tag(context, '架构: ${box.boxAbis.first}', Colors.teal),
                  if (box.boxMemInfo.isNotEmpty)
                    _tag(context, '内存: ${box.boxMemInfo}', Colors.indigo),
                  if (box.boxStorageInfo.isNotEmpty)
                    _tag(context, '存储: ${box.boxStorageInfo}', Colors.blueGrey),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.developer_board_rounded, color: cs.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '盒子助手 (ADB 无线直连)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '手机/电脑直接通过局域网 ADB（端口 5555）管理电视盒，无需桥接程序与 NAS。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: box.isConnecting ? null : _showAddIpDialog,
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: const Text('手动 IP 连接'),
                ),
                OutlinedButton.icon(
                  onPressed: box.isScanning
                      ? null
                      : () async {
                          final found = await box.scanLanForBoxes(
                            widget.controller.primaryIp,
                          );
                          _snack('扫描完成，发现 ${found.length} 台开放 5555 端口的设备');
                        },
                  icon: const Icon(Icons.radar_rounded, size: 18),
                  label: Text(box.isScanning ? '扫描中...' : '扫描局域网盒子'),
                ),
              ],
            ),
            if (box.isScanning) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(value: box.scanProgress),
            ],
            if (box.awaitingTvAuth) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.tv_rounded, color: Colors.amber),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '首次连接需要授权：请拿起遥控器在电视屏幕上勾选「一律允许」并点击「允许」...',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (box.isConnecting) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 12),
            if (box.savedBoxes.isEmpty)
              Text(
                '暂无已保存的盒子，请点击「扫描局域网盒子」或「手动 IP 连接」（如 192.168.100.236）。',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              ...box.savedBoxes.map((dev) {
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(Icons.tv_rounded, color: cs.primary),
                  title: Text(
                    dev.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${dev.address}${dev.androidVersion.isNotEmpty ? " · Android ${dev.androidVersion}" : ""}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: box.isConnecting
                            ? null
                            : () async {
                                final res = await box.connect(dev.ip, port: dev.port);
                                _snack(res.message);
                              },
                        child: const Text('连接'),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'rename') _showRenameDialog(dev);
                          if (v == 'delete') box.removeSavedBox(dev);
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'rename', child: Text('重命名')),
                          PopupMenuItem(value: 'delete', child: Text('删除')),
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildSubTabBar(BuildContext context) {
    const items = [
      (Icons.settings_remote_rounded, '遥控 & 输入'),
      (Icons.install_mobile_rounded, '静默装包'),
      (Icons.apps_rounded, '应用管理'),
      (Icons.screenshot_monitor_rounded, '截屏'),
      (Icons.schedule_rounded, '时间/网络'),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                selected: _subTab == i,
                avatar: Icon(items[i].$1, size: 17),
                label: Text(items[i].$2),
                onSelected: (_) => _switchSubTab(i),
              ),
            ),
        ],
      ),
    );
  }

  // Feature 3 & Feature 4: Virtual Remote + Direct Text/URL Input
  Widget _buildRemoteAndTextTab(BuildContext context, bool isWide) {
    final textCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '文字 / 链接直输电视输入框',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: () async {
                    final res = box.adbKeyboardActive
                        ? await box.restoreOriginalIme()
                        : await box.enableAdbKeyboard();
                    _snack(res.message);
                  },
                  icon: Icon(
                    box.adbKeyboardActive ? Icons.keyboard_hide : Icons.keyboard_alt_outlined,
                    size: 16,
                  ),
                  label: Text(box.adbKeyboardActive ? '恢复原输入法' : '启用中文输入法'),
                ),
              ],
            ),
            Text(
              '先用遥控器点进电视上的输入框，再发送即可（纯英文/链接直发，含中文自动启用内置 18KB ADBKeyBoard）。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tvTextCtrl,
              maxLines: 3,
              minLines: 2,
              decoration: const InputDecoration(
                hintText: '输入或粘贴要打进电视输入框的文字或链接...',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    final res = await box.sendTextToTv(_tvTextCtrl.text);
                    if (res.ok) _tvTextCtrl.clear();
                    _snack(res.message);
                  },
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('发送'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final txt = data?.text ?? '';
                    if (txt.isEmpty) {
                      _snack('剪贴板为空');
                      return;
                    }
                    final res = await box.sendTextToTv(txt);
                    _snack(res.message);
                  },
                  icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                  label: const Text('粘贴并发送'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final res = await box.sendTextToTv(_tvTextCtrl.text, action: 'enter');
                    if (res.ok) _tvTextCtrl.clear();
                    _snack(res.message);
                  },
                  child: const Text('发送+回车'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final res = await box.sendTextToTv(_tvTextCtrl.text, action: 'search');
                    if (res.ok) _tvTextCtrl.clear();
                    _snack(res.message);
                  },
                  child: const Text('搜索'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    await box.clearTvInputBox();
                    _snack('已发送清空指令');
                  },
                  child: const Text('清空电视框'),
                ),
                OutlinedButton(
                  onPressed: () => box.sendKeyEvent(67),
                  child: const Text('退格'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    final remoteCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            const Text(
              '虚拟遥控器',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 12),
            // D-Pad cluster
            SizedBox(
              width: 210,
              child: Column(
                children: [
                  _remoteBtn(Icons.keyboard_arrow_up_rounded, '上', 19),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _remoteBtn(Icons.keyboard_arrow_left_rounded, '左', 21),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(20),
                        ),
                        onPressed: () => box.sendKeyEvent(23),
                        child: const Text(
                          'OK',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      _remoteBtn(Icons.keyboard_arrow_right_rounded, '右', 22),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _remoteBtn(Icons.keyboard_arrow_down_rounded, '下', 20),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _remotePill(Icons.arrow_back_rounded, '返回', 4),
                _remotePill(Icons.home_rounded, '主页', 3),
                _remotePill(Icons.menu_rounded, '菜单', 82),
                _remotePill(Icons.volume_up_rounded, '音量+', 24),
                _remotePill(Icons.volume_down_rounded, '音量-', 25),
                _remotePill(Icons.volume_off_rounded, '静音', 164),
                _remotePill(Icons.fast_rewind_rounded, '快退', 89),
                _remotePill(Icons.play_arrow_rounded, '播放/暂停', 85),
                _remotePill(Icons.fast_forward_rounded, '快进', 90),
                _remotePill(Icons.power_settings_new_rounded, '电源', 26, danger: true),
              ],
            ),
          ],
        ),
      ),
    );

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 5, child: remoteCard),
          const SizedBox(width: 14),
          Expanded(flex: 6, child: textCard),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        textCard,
        const SizedBox(height: 12),
        remoteCard,
      ],
    );
  }

  Widget _remoteBtn(IconData icon, String tooltip, int keyCode) {
    return IconButton.filledTonal(
      tooltip: tooltip,
      iconSize: 28,
      padding: const EdgeInsets.all(12),
      onPressed: () => box.sendKeyEvent(keyCode),
      icon: Icon(icon),
    );
  }

  Widget _remotePill(IconData icon, String label, int keyCode, {bool danger = false}) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        foregroundColor: danger ? Theme.of(context).colorScheme.error : null,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      onPressed: () => box.sendKeyEvent(keyCode),
      icon: Icon(icon, size: 17),
      label: Text(label, style: const TextStyle(fontSize: 13)),
    );
  }

  // Feature 2: Silent APK/XAPK/APKM Batch Install with ABI Check
  Widget _buildInstallTab(BuildContext context) {
    final task = box.installState;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '静默推送安装（APK / XAPK / APKM）',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
            const SizedBox(height: 6),
            Text(
              '支持一次选多个安装包排队静默安装，无需电视遥控器点确认；'
              '安装前自动校验是否兼容当前盒子架构（${box.boxAbis.isEmpty ? "未知" : box.boxAbis.join(", ")}）。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: task != null ? null : _pickAndInstallPackages,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('选择 .apk / .xapk / .apkm 并静默安装'),
            ),
            if (task != null) ...[
              const SizedBox(height: 16),
              Text(
                '(${task.index}/${task.total}) ${task.fileName}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: task.progress < 1.0 ? task.progress : null),
              const SizedBox(height: 4),
              Text(task.stage, style: Theme.of(context).textTheme.bodySmall),
            ],
            if (_lastInstallResults.isNotEmpty) ...[
              const Divider(height: 24),
              const Text('本次安装结果', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              ..._lastInstallResults.map(
                (r) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    r.ok ? Icons.check_circle_rounded : Icons.error_rounded,
                    color: r.ok ? Colors.green : Theme.of(context).colorScheme.error,
                  ),
                  title: Text(r.fileName),
                  subtitle: Text(r.detail, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Feature 5: Canta-style App Manager (with Chinese descriptions, safety tiers & batch debloat)
  Widget _buildAppsTab(BuildContext context) {
    final query = _appSearchCtrl.text.trim().toLowerCase();
    final allApps = box.installedApps;

    // Filter by scope first (for tier badge counts)
    final scopedApps = allApps.where((a) {
      switch (_appScope) {
        case 1:
          return a.isSystem;
        case 2:
          return !a.isSystem;
        case 3:
          return a.isDisabled;
        case 0:
        default:
          return true;
      }
    }).toList();

    int countLevel(RemovalLevel lv) =>
        scopedApps.where((a) => a.catalog.level == lv).length;

    final filtered = scopedApps.where((a) {
      if (_levelFilter != null && a.catalog.level != _levelFilter) return false;
      if (query.isNotEmpty) {
        final hitPkg = a.packageName.toLowerCase().contains(query);
        final hitName = a.catalog.displayName.toLowerCase().contains(query);
        final hitDesc = a.catalog.description.toLowerCase().contains(query);
        final hitCat = a.catalog.category.toLowerCase().contains(query);
        if (!hitPkg && !hitName && !hitDesc && !hitCat) return false;
      }
      return true;
    }).toList();

    final recommendedInView = scopedApps
        .where((a) => a.catalog.level == RemovalLevel.recommended && !a.isDisabled)
        .toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Scope selector + batch toggle + refresh
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _scopeChip('系统 (${allApps.where((e) => e.isSystem).length})', 1),
                        const SizedBox(width: 6),
                        _scopeChip('第三方 (${allApps.where((e) => !e.isSystem).length})', 2),
                        const SizedBox(width: 6),
                        _scopeChip('已冻结 (${allApps.where((e) => e.isDisabled).length})', 3),
                        const SizedBox(width: 6),
                        _scopeChip('全部 (${allApps.length})', 0),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _batchMode ? '退出批量模式' : '批量精简模式',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _batchMode = !_batchMode;
                      if (!_batchMode) _selectedPkgs.clear();
                    });
                  },
                  icon: Icon(
                    _batchMode ? Icons.checklist_rtl_rounded : Icons.checklist_rounded,
                    color: _batchMode ? Theme.of(context).colorScheme.primary : null,
                  ),
                ),
                IconButton(
                  tooltip: '刷新应用列表',
                  visualDensity: VisualDensity.compact,
                  onPressed: box.loadingApps ? null : box.refreshInstalledApps,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Canta-style safety tier filter chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _levelChip(null, '全部等级', null),
                  _levelChip(
                    RemovalLevel.recommended,
                    '推荐 (${countLevel(RemovalLevel.recommended)})',
                    RemovalLevel.recommended.color,
                  ),
                  _levelChip(
                    RemovalLevel.advanced,
                    '进阶 (${countLevel(RemovalLevel.advanced)})',
                    RemovalLevel.advanced.color,
                  ),
                  _levelChip(
                    RemovalLevel.expert,
                    '谨慎 (${countLevel(RemovalLevel.expert)})',
                    RemovalLevel.expert.color,
                  ),
                  _levelChip(
                    RemovalLevel.unsafe,
                    '不建议 (${countLevel(RemovalLevel.unsafe)})',
                    RemovalLevel.unsafe.color,
                  ),
                  _levelChip(
                    RemovalLevel.unlisted,
                    '未收录 (${countLevel(RemovalLevel.unlisted)})',
                    RemovalLevel.unlisted.color,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _appSearchCtrl,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded),
                hintText: '搜索中文名、用途说明或包名（如 广告 / 谷歌 / 语音）',
              ),
            ),
            if (_batchMode) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primaryContainer
                      .withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '已选 ${_selectedPkgs.length} 项',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    if (recommendedInView.isNotEmpty)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          setState(() {
                            for (final a in recommendedInView) {
                              _selectedPkgs.add(a.packageName);
                            }
                          });
                        },
                        child: Text('全选推荐 (${recommendedInView.length})'),
                      ),
                    if (_selectedPkgs.isNotEmpty) ...[
                      FilledButton(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () => _runBatchToggle(enable: false),
                        child: const Text('批量冻结'),
                      ),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () => _runBatchToggle(enable: true),
                        child: const Text('批量恢复'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        onPressed: () => setState(() => _selectedPkgs.clear()),
                        child: const Text('清空'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (box.loadingApps)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filtered.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: Text('当前筛选条件下没有应用')),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 520),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, idx) => _buildCantaAppCard(context, filtered[idx]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _scopeChip(String label, int scope) {
    return ChoiceChip(
      visualDensity: VisualDensity.compact,
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
      selected: _appScope == scope,
      onSelected: (_) => setState(() => _appScope = scope),
    );
  }

  Widget _levelChip(RemovalLevel? level, String label, Color? dotColor) {
    final selected = _levelFilter == level;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        visualDensity: VisualDensity.compact,
        selected: selected,
        avatar: dotColor != null
            ? Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
              )
            : null,
        label: Text(label, style: const TextStyle(fontSize: 12)),
        onSelected: (_) => setState(() => _levelFilter = level),
      ),
    );
  }

  Widget _buildCantaAppCard(BuildContext context, BoxAppEntry app) {
    final cat = app.catalog;
    final expanded = _expandedPkg == app.packageName;
    final checked = _selectedPkgs.contains(app.packageName);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131D2E) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: expanded
              ? cat.level.color.withValues(alpha: 0.7)
              : (isDark ? const Color(0xFF283548) : Colors.grey.shade200),
          width: expanded ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (_batchMode) {
            setState(() {
              if (checked) {
                _selectedPkgs.remove(app.packageName);
              } else {
                _selectedPkgs.add(app.packageName);
              }
            });
          } else {
            setState(() {
              _expandedPkg = expanded ? null : app.packageName;
            });
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_batchMode)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, top: 2),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: Checkbox(
                          value: checked,
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedPkgs.add(app.packageName);
                              } else {
                                _selectedPkgs.remove(app.packageName);
                              }
                            });
                          },
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cat.level.color.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: cat.level.color.withValues(alpha: 0.5),
                                ),
                              ),
                              child: Text(
                                cat.level.shortLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: cat.level.color,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                cat.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  decoration: app.isDisabled
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            if (app.isDisabled)
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.orange.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  '已冻结',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.orange,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${app.packageName} · ${cat.category}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontSize: 11.5,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          cat.description,
                          maxLines: expanded ? 6 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                fontSize: 12.5,
                                height: 1.35,
                              ),
                        ),
                      ],
                    ),
                  ),
                  if (!_batchMode)
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                    ),
                ],
              ),
              if (expanded && !_batchMode) ...[
                const Divider(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: app.isDisabled
                            ? Colors.green
                            : (cat.level.needsDangerConfirm
                                ? Theme.of(context).colorScheme.error
                                : null),
                      ),
                      onPressed: () => _confirmAndToggleApp(app),
                      icon: Icon(
                        app.isDisabled
                            ? Icons.play_circle_outline_rounded
                            : Icons.ac_unit_rounded,
                        size: 16,
                      ),
                      label: Text(app.isDisabled ? '恢复启用' : '冻结禁用'),
                    ),
                    if (!app.isDisabled)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async => _snack(await box.launchApp(app.packageName)),
                        icon: const Icon(Icons.open_in_new_rounded, size: 15),
                        label: const Text('启动'),
                      ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async => _snack(await box.forceStopApp(app.packageName)),
                      child: const Text('强停'),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async => _snack(await box.clearAppData(app.packageName)),
                      child: const Text('清数据'),
                    ),
                    if (!app.isSystem)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: () => _confirmAndUninstallApp(app),
                        icon: const Icon(Icons.delete_outline_rounded, size: 15),
                        label: const Text('卸载'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndToggleApp(BoxAppEntry app) async {
    final willEnable = app.isDisabled;
    if (!willEnable && app.catalog.level.needsDangerConfirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.warning_rounded, color: app.catalog.level.color),
              const SizedBox(width: 8),
              Expanded(child: Text('${app.catalog.level.label}：高风险提示')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${app.catalog.displayName} (${app.packageName})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(app.catalog.description),
              const SizedBox(height: 10),
              const Text(
                '确定仍要冻结该系统组件吗？',
                style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消（建议）'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('仍要冻结', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    final res = await box.setAppEnabled(app.packageName, willEnable);
    _snack(res.message);
  }

  Future<void> _confirmAndUninstallApp(BoxAppEntry app) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认卸载'),
        content: Text('确定从电视盒卸载「${app.catalog.displayName}」(${app.packageName}) 吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirm == true) {
      final r = await box.uninstallApp(app.packageName);
      _snack(r.message);
    }
  }

  Future<void> _runBatchToggle({required bool enable}) async {
    final pkgs = _selectedPkgs.toList();
    if (pkgs.isEmpty) return;

    if (!enable) {
      final risky = box.installedApps
          .where((a) => pkgs.contains(a.packageName) && a.catalog.level.needsDangerConfirm)
          .toList();
      if (risky.isNotEmpty) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.warning_rounded, color: Colors.red),
                SizedBox(width: 8),
                Text('批量操作含高风险组件'),
              ],
            ),
            content: Text(
              '你勾选的 ${pkgs.length} 项中包含 ${risky.length} 个「谨慎/不建议」级别的系统核心组件'
              '（如 ${risky.take(3).map((e) => e.catalog.displayName).join("、")}），'
              '冻结可能导致系统异常！确定继续吗？',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('仍要批量冻结', style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        );
        if (ok != true) return;
      }
    }

    final r = await box.batchSetAppsEnabled(pkgs, enable);
    if (!mounted) return;
    setState(() {
      _selectedPkgs.clear();
      _batchMode = false;
    });
    _snack(
      '${enable ? "批量恢复" : "批量冻结"}完成：成功 ${r.succeeded} 个'
      '${r.failed > 0 ? "，失败 ${r.failed} 个" : ""}',
    );
  }

  // Feature 7: One-Click Screenshot
  Widget _buildScreenshotTab(BuildContext context) {
    final bytes = box.lastScreenshotBytes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: box.capturingScreenshot
                      ? null
                      : () async {
                          final r = await box.captureScreenshot();
                          _snack(r.message);
                        },
                  icon: box.capturingScreenshot
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.camera_alt_rounded, size: 18),
                  label: Text(box.capturingScreenshot ? '截屏中...' : '截取电视画面'),
                ),
                if (bytes != null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final r = await box.saveScreenshot(
                        widget.controller.settings.saveDir,
                      );
                      _snack(
                        r.ok ? '已保存至：${r.pathOrError}' : r.pathOrError,
                      );
                    },
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: const Text('保存到本地'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (bytes == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(child: Text('点击「截取电视画面」即可实时查看盒子当前屏幕')),
              )
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: InteractiveViewer(
                  maxScale: 4.0,
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // Feature 6: NTP & Captive Portal Fix
  Widget _buildNetworkFixTab(BuildContext context) {
    final info = box.networkFixInfo;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'NTP 时间同步与网络叹号修复',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                ),
                IconButton(
                  onPressed: box.loadingNetworkFix ? null : box.refreshNetworkFixStatus,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Text(
              '修复 Google TV / 外贸盒子在国内无法自动对时、Wi-Fi 显示感叹号或提示“网络连接受限”的问题。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (box.loadingNetworkFix)
              const Center(child: CircularProgressIndicator())
            else if (info != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('盒子时间：${info.currentDate} (${info.timezone})'),
                    const SizedBox(height: 4),
                    Text('当前 NTP：${info.ntpServer}'),
                    const SizedBox(height: 4),
                    Text('网络检测模式：${info.captiveMode}'),
                    const SizedBox(height: 4),
                    Text('检测地址：${info.captiveHttpsUrl}'),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    final r = await box.applyChinaNtpAndCaptiveFix(
                      ntpServer: 'ntp.aliyun.com',
                      captiveUrl: 'https://connect.rom.miui.com/generate_204',
                    );
                    _snack(r.message);
                  },
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text('一键修复（阿里云 NTP + 小米 204）'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    final r = await box.applyChinaNtpAndCaptiveFix(
                      ntpServer: 'ntp.tencent.com',
                      disableCaptiveMode: true,
                    );
                    _snack(r.message);
                  },
                  icon: const Icon(Icons.wifi_protected_setup_rounded, size: 18),
                  label: const Text('腾讯云 NTP + 关闭叹号检测'),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final r = await box.resetNetworkFixToDefault();
                    _snack(r.message);
                  },
                  child: const Text('恢复系统默认'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tag(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
