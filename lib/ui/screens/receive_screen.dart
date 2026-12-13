import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../models/transfer_models.dart';
import '../../services/app_controller.dart';
import '../widgets/active_transfer_banner.dart';
import '../widgets/tv_focusable.dart';

class ReceiveScreen extends StatelessWidget {
  final AppController controller;

  const ReceiveScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 760;
    final isTv = controller.settings.isTvMode;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isTv ? 18 : (isWide ? 18 : 12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (controller.serverError != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                dense: true,
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
                title: Text(
                  controller.serverError!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
                trailing: TextButton(
                  onPressed: controller.restartServer,
                  child: const Text('重试'),
                ),
              ),
            ),
          ...controller.activeTransfers.map(
            (t) => ActiveTransferBanner(
              transfer: t,
              onCancel: () => controller.cancelActiveTransfer(t),
            ),
          ),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: _buildDeviceInfoColumn(context, isWide: true)),
                const SizedBox(width: 18),
                Expanded(flex: 5, child: _buildQrPanel(context, isWide: true)),
              ],
            )
          else ...[
            _buildDeviceInfoColumn(context, isWide: false),
            const SizedBox(height: 12),
            _buildQrPanel(context, isWide: false),
          ],
        ],
      ),
    );
  }

  Widget _buildDeviceInfoColumn(BuildContext context, {required bool isWide}) {
    final cs = Theme.of(context).colorScheme;
    final s = controller.settings;
    final isTv = s.isTvMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: EdgeInsets.all(isTv ? 16 : (isWide ? 18 : 14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: EdgeInsets.all(isWide ? 10 : 8),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _deviceIcon(s.deviceType.name),
                        color: cs.primary,
                        size: isWide ? 28 : 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.alias,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _chip(context, s.deviceType.label, cs.primary),
                              _chip(
                                context,
                                controller.server.isRunning
                                    ? '局域网在线'
                                    : '服务未启动',
                                controller.server.isRunning
                                    ? Colors.green
                                    : cs.error,
                              ),
                              if (controller.bluetoothListening)
                                _chip(context, '蓝牙接收就绪', Colors.blue),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新网络并广播上线',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await controller.refreshDevices();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('已刷新局域网地址并广播设备上线'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Row(
                  children: [
                    const Icon(Icons.lan_rounded, size: 17),
                    const SizedBox(width: 6),
                    const Text('局域网：', style: TextStyle(fontSize: 14)),
                    Expanded(
                      child: controller.localInterfaces.length <= 1
                          ? FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: SelectableText(
                                '${controller.primaryIp}:${controller.server.activePort}',
                                maxLines: 1,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: cs.primary,
                                ),
                              ),
                            )
                          : DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: controller.selectedLocalIp,
                                isExpanded: true,
                                isDense: true,
                                selectedItemBuilder: (_) =>
                                    controller.localInterfaces
                                        .map(
                                          (e) => Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              '${e.ip}:${controller.server.activePort}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 15,
                                                color: cs.primary,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                items: controller.localInterfaces
                                    .map(
                                      (e) => DropdownMenuItem(
                                        value: e.ip,
                                        child: Text(
                                          '${e.ip}:${controller.server.activePort} (${e.name})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 14),
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) controller.selectLocalIp(v);
                                },
                              ),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.folder_outlined, size: 17),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '保存路径：${s.saveDir}',
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async {
                        final ok = await controller.makeBluetoothDiscoverable();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok
                                    ? '已请求开启蓝牙可被发现（5分钟），手机/电脑现在可扫描发现本机${controller.localBluetoothName.isNotEmpty ? "（${controller.localBluetoothName}）" : ""}'
                                    : '无法开启蓝牙可被发现，请先在系统设置中打开蓝牙',
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.bluetooth_searching_rounded, size: 16),
                      label: Text(
                        controller.localBluetoothDiscoverable
                            ? '蓝牙可被发现中${controller.localBluetoothName.isNotEmpty ? " (${controller.localBluetoothName})" : ""}'
                            : '开启蓝牙可被发现（5分钟）',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: EdgeInsets.all(isTv ? 14 : 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快捷接收设置',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AutoAcceptMode.values.map((mode) {
                    final selected = s.autoAcceptMode == mode;
                    return TvFocusableCard(
                      selected: selected,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      onTap: () => controller.updateAutoAcceptMode(mode),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 16,
                            color: selected ? cs.primary : null,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            mode.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TvFocusableCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  onTap: () => controller.updateAutoCopyText(!s.autoCopyText),
                  child: Row(
                    children: [
                      const Icon(Icons.content_paste_go_rounded, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '收到文本/链接自动复制到剪贴板',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              '开启后发来文字或网址直接写入剪贴板，可直接粘贴',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    fontSize: 12,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Switch(
                        value: s.autoCopyText,
                        onChanged: controller.updateAutoCopyText,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQrPanel(BuildContext context, {required bool isWide}) {
    final cs = Theme.of(context).colorScheme;
    final webEnabled = controller.settings.webTransferEnabled;
    final qrData = webEnabled ? controller.webUrl : controller.connectQrPayload;

    return Card(
      child: Padding(
        padding: EdgeInsets.all(isWide ? 18 : 14),
        child: Column(
          children: [
            Text(
              webEnabled ? '扫码连接 / 网页直传' : '扫码直连本机',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              webEnabled
                  ? '可用手机 LocalTransfer 扫码添加，或用系统浏览器直接扫码互传'
                  : '用另一台设备的 LocalTransfer 扫此二维码即可快速连接',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: QrImageView(
                data: qrData,
                version: QrVersions.auto,
                size: controller.settings.isTvMode ? 195 : (isWide ? 180 : 155),
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: SelectableText(
                controller.webUrl,
                style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                  fontSize: 14.5,
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: controller.webUrl));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('已复制本机地址'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 15),
              label: const Text('复制本机地址'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(BuildContext context, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }

  IconData _deviceIcon(String typeName) {
    switch (typeName) {
      case 'desktop':
        return Icons.computer_rounded;
      case 'tv':
        return Icons.tv_rounded;
      case 'tablet':
        return Icons.tablet_android_rounded;
      default:
        return Icons.smartphone_rounded;
    }
  }
}
