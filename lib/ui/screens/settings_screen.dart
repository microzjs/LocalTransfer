import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../models/transfer_models.dart';
import '../../services/app_controller.dart';
import '../../services/platform_bridge.dart';
import '../widgets/tv_focusable.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _sendToEnabled = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _sendToEnabled = PlatformBridge.isWindowsSendToInstalled();
    }
  }

  Future<void> _editAlias() async {
    final ctrl = TextEditingController(text: widget.controller.settings.alias);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改设备名称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：客厅电视盒 / 我的电脑'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (res != null && res.trim().isNotEmpty) {
      await widget.controller.updateAlias(res);
    }
  }

  Future<void> _editPort() async {
    final ctrl =
        TextEditingController(text: widget.controller.settings.port.toString());
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改传输端口'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: '默认 53318（范围 1024-65535）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存并重启服务'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    final port = int.tryParse(res ?? '');
    if (port != null && port >= 1024 && port <= 65535) {
      await widget.controller.updatePort(port);
    }
  }

  Future<void> _pickSaveDir() async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null || dir.isEmpty) return;
    await widget.controller.updateSaveDir(dir);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.settings;
    final isTv = s.isTvMode;

    final isWide = MediaQuery.sizeOf(context).width >= 720;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isTv ? 20 : (isWide ? 18 : 12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sectionTitle(context, '常规设置'),
            Card(
              child: Column(
                children: [
                  _tile(
                    icon: Icons.badge_outlined,
                    title: '设备名称',
                    subtitle: s.alias,
                    onTap: _editAlias,
                  ),
                  const Divider(height: 1),
                  _tile(
                    icon: Icons.lan_outlined,
                    title: '服务端口',
                    subtitle: '${s.port}（纯局域网直连，无外网访问）',
                    onTap: _editPort,
                  ),
                  const Divider(height: 1),
                  _tile(
                    icon: Icons.folder_outlined,
                    title: '文件保存目录',
                    subtitle: s.saveDir,
                    onTap: _pickSaveDir,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _sectionTitle(context, '接收策略与剪贴板'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...AutoAcceptMode.values.map((mode) {
                      final selected = s.autoAcceptMode == mode;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TvFocusableCard(
                          selected: selected,
                          onTap: () => c.updateAutoAcceptMode(mode),
                          child: Row(
                            children: [
                              Icon(
                                selected
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(mode.label,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600)),
                                    Text(
                                      mode.description,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    const Divider(height: 18),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                      title: const Text('收到文本/链接自动写入系统剪贴板'),
                      subtitle: const Text('推荐在电视盒上开启，手机发来地址后直接粘贴'),
                      value: s.autoCopyText,
                      onChanged: c.updateAutoCopyText,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            _sectionTitle(context, '已信任设备 (${s.trustedDeviceIds.length})'),
            Card(
              child: s.trustedDeviceIds.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(18),
                      child: Text('暂无已信任设备，可在「发送」页点击设备右侧星标添加。'),
                    )
                  : Column(
                      children: s.trustedDeviceIds.map((id) {
                        final name = s.trustedDeviceNames[id] ?? id;
                        return ListTile(
                          leading: const Icon(Icons.star_rounded,
                              color: Colors.amber),
                          title: Text(name),
                          subtitle: Text('ID: ${id.substring(0, id.length > 12 ? 12 : id.length)}...'),
                          trailing: IconButton(
                            tooltip: '移除信任',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => c.removeTrustedDevice(id),
                          ),
                        );
                      }).toList(),
                    ),
            ),
            const SizedBox(height: 18),
            _sectionTitle(context, '平台与界面'),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text('电视大屏 / 遥控器模式'),
                    subtitle: Text(
                      s.isHardwareTv
                          ? '已自动识别为安卓电视盒设备'
                          : '开启后放大字体与遥控器焦点边框',
                    ),
                    value: s.isTvMode,
                    onChanged: s.isHardwareTv ? null : c.updateForceTvMode,
                  ),
                  if (Platform.isWindows) ...[
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text('关闭窗口时最小化到系统托盘'),
                      subtitle: const Text('后台常驻保持局域网随时可接收文件'),
                      value: s.minimizeToTray,
                      onChanged: c.updateMinimizeToTray,
                    ),
                    const Divider(height: 1),
                    SwitchListTile(
                      title: const Text('添加到 Windows 右键「发送到」菜单'),
                      subtitle: const Text('在资源管理器右键文件 -> 发送到 -> LocalTransfer'),
                      value: _sendToEnabled,
                      onChanged: (v) async {
                        final messenger = ScaffoldMessenger.of(context);
                        final ok =
                            await PlatformBridge.setWindowsSendToEnabled(v);
                        if (mounted && ok) {
                          setState(() => _sendToEnabled = v);
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                v ? '已添加到右键「发送到」菜单' : '已从右键「发送到」菜单移除',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Center(
              child: Text(
                'LocalTransfer v${c.appVersion} · 本地局域网与蓝牙直传',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}
