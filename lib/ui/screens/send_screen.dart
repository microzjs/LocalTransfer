import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/device_info.dart';
import '../../models/transfer_models.dart';
import '../../services/app_controller.dart';
import '../../services/bluetooth_service.dart';
import '../../services/network_utils.dart';
import '../widgets/active_transfer_banner.dart';
import '../widgets/qr_scanner_page.dart';
import '../widgets/tv_focusable.dart';

class SendScreen extends StatefulWidget {
  final AppController controller;

  const SendScreen({super.key, required this.controller});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  String? _selectedDeviceId;
  String? _selectedBtAddress;
  int _channelMode = 0; // 0: 局域网 Wi-Fi, 1: 蓝牙直传（跨网可用）
  int _composeMode = 0; // 0: 文件/文件夹, 1: 文本/链接
  bool _linkHelperEnabled = false;
  final TextEditingController _textController = TextEditingController();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _syncDraftText();
    widget.controller.addListener(_syncDraftText);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncDraftText);
    _textController.dispose();
    super.dispose();
  }

  void _syncDraftText() {
    final draft = widget.controller.draftTextFromShare;
    if (draft != null && draft.isNotEmpty) {
      _textController.text = draft;
      widget.controller.consumeDraftTextFromShare();
      if (mounted) {
        setState(() => _composeMode = 1);
      }
    }
  }

  DeviceInfo? get _selectedDevice {
    final devs = widget.controller.devices;
    if (devs.isEmpty) return null;
    if (_selectedDeviceId != null) {
      final hit = devs.where((d) => d.id == _selectedDeviceId).firstOrNull;
      if (hit != null) return hit;
    }
    return devs.first;
  }

  PairedBtDevice? get _selectedBtDevice {
    final devs = widget.controller.allBluetoothDevices;
    if (devs.isEmpty) return null;
    if (_selectedBtAddress != null) {
      final hit = devs.where((d) => d.address == _selectedBtAddress).firstOrNull;
      if (hit != null) return hit;
    }
    return devs.first;
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    final paths = result.paths.whereType<String>().toList();
    if (paths.isNotEmpty) {
      await widget.controller.addPathsToSendQueue(paths);
    }
  }

  Future<void> _pickFolder() async {
    final dirPath = await FilePicker.platform.getDirectoryPath();
    if (dirPath == null || dirPath.isEmpty) return;
    await widget.controller.addPathsToSendQueue([dirPath]);
  }

  Future<void> _showManualIpDialog() async {
    final ipCtrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('手动输入设备 IP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('输入局域网 IP（支持 IP:端口，默认端口 53318）'),
            const SizedBox(height: 12),
            TextField(
              controller: ipCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '例如 192.168.1.100',
                prefixIcon: Icon(Icons.lan_outlined),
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
            onPressed: () => Navigator.pop(ctx, ipCtrl.text),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    ipCtrl.dispose();
    if (raw == null || raw.trim().isEmpty) return;
    await _connectAddress(raw);
  }

  Future<void> _scanQrConnect() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerPage()),
    );
    if (scanned == null || scanned.trim().isEmpty) return;
    await _connectAddress(scanned);
  }

  Future<void> _connectAddress(String raw) async {
    final res = await widget.controller.connectManualAddress(raw);
    if (!mounted) return;
    if (res.device != null) {
      setState(() => _selectedDeviceId = res.device!.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已发现并选中：${res.device!.alias} (${res.device!.ip})')),
      );
    } else if (res.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error!)),
      );
    }
  }

  Future<void> _doSend() async {
    if (_channelMode == 1) {
      final btTarget = _selectedBtDevice;
      if (btTarget == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在系统蓝牙中与电视盒子配对，然后刷新蓝牙列表')),
        );
        return;
      }
      setState(() => _sending = true);
      try {
        if (_composeMode == 0) {
          if (widget.controller.pendingFiles.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('请先选择要发送的文件')),
            );
            return;
          }
          final res = await widget.controller.sendQueuedFilesViaBluetooth(btTarget);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(res.message)),
            );
          }
        } else {
          final text = _textController.text.trim();
          if (text.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('请输入要发送的文字或链接地址')),
            );
            return;
          }
          final res = await widget.controller.sendTextViaBluetooth(
            btTarget,
            text,
            openWithApp: _linkHelperEnabled,
          );
          if (mounted) {
            if (res.ok) _textController.clear();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(res.message)),
            );
          }
        }
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }

    final target = _selectedDevice;
    if (target == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先选择一台局域网接收设备，或点击「手动 IP」连接')),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      if (_composeMode == 0) {
        if (widget.controller.pendingFiles.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('请先选择要发送的文件或文件夹')),
          );
          return;
        }
        final res = await widget.controller.sendQueuedFilesTo(target);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(res.message)),
          );
        }
      } else {
        final text = _textController.text.trim();
        if (text.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('请输入要发送的文字或链接地址')),
          );
          return;
        }
        final res = await widget.controller.sendTextTo(
          target,
          text,
          openWithApp: _linkHelperEnabled,
        );
        if (mounted) {
          if (res.ok) _textController.clear();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(res.message)),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 820;
    final isTv = widget.controller.settings.isTvMode;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isTv ? 20 : (isWide ? 18 : 12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...widget.controller.activeTransfers.map(
            (t) => ActiveTransferBanner(
              transfer: t,
              onCancel: () => widget.controller.cancelActiveTransfer(t),
            ),
          ),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: _buildDevicesCard(context)),
                const SizedBox(width: 18),
                Expanded(flex: 6, child: _buildComposerCard(context)),
              ],
            )
          else ...[
            _buildDevicesCard(context),
            const SizedBox(height: 12),
            _buildComposerCard(context),
          ],
        ],
      ),
    );
  }

  Widget _buildDevicesCard(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final selected = _selectedDevice;
    final selectedBt = _selectedBtDevice;
    final canScanCamera = Platform.isAndroid && !c.settings.isTvMode;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Switch between LAN Wi-Fi and Bluetooth Direct (works across different Wi-Fi)
            Row(
              children: [
                Expanded(
                  child: TvFocusableCard(
                    selected: _channelMode == 0,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    onTap: () => setState(() => _channelMode = 0),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.wifi_rounded, size: 17),
                        SizedBox(width: 6),
                        Text('局域网', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TvFocusableCard(
                    selected: _channelMode == 1,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    onTap: () async {
                      setState(() => _channelMode = 1);
                      await c.enableAndRefreshBluetooth();
                    },
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.bluetooth_rounded, size: 17),
                        SizedBox(width: 6),
                        Text('蓝牙直传', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_channelMode == 1) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '蓝牙设备 (${c.allBluetoothDevices.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新已配对设备',
                    visualDensity: VisualDensity.compact,
                    onPressed: c.enableAndRefreshBluetooth,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              Text(
                '连接方法：先在接收端（如电视盒子）的「接收」页点击「开启蓝牙可被发现」，再在本机点「扫描附近蓝牙」即可找到并直传（免同 Wi-Fi）。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: c.isScanningBluetooth
                        ? null
                        : () async {
                            final ok = await c.startBluetoothScan();
                            if (context.mounted && !ok) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('请先开启系统蓝牙并授予附近蓝牙设备权限'),
                                ),
                              );
                            }
                          },
                    icon: c.isScanningBluetooth
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.bluetooth_searching_rounded, size: 16),
                    label: Text(
                      c.isScanningBluetooth ? '正在扫描...' : '扫描附近蓝牙',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: () async {
                      final ok = await c.makeBluetoothDiscoverable();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok ? '已请求开启本机蓝牙可被发现（5分钟）' : '请先开启系统蓝牙',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.visibility_rounded, size: 16),
                    label: const Text('允许被发现', style: TextStyle(fontSize: 13)),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: () => c.bluetooth.openBluetoothSettings(),
                    icon: const Icon(Icons.settings_bluetooth_rounded, size: 16),
                    label: const Text('系统蓝牙', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
              if (c.isScanningBluetooth) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
              ],
              const SizedBox(height: 10),
              if (c.allBluetoothDevices.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.bluetooth_searching_rounded, size: 32, color: cs.outline),
                      const SizedBox(height: 6),
                      const Text('暂未发现可用的蓝牙设备'),
                      const SizedBox(height: 4),
                      Text(
                        '请在电视盒子端打开 LocalTransfer 并点击「开启蓝牙可被发现」，然后点击上方「扫描附近蓝牙」',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              else
                ...c.allBluetoothDevices.map((bt) {
                  final isSelected = selectedBt?.address == bt.address;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TvFocusableCard(
                      selected: isSelected,
                      onTap: () => setState(() => _selectedBtAddress = bt.address),
                      child: Row(
                        children: [
                          Icon(
                            bt.bonded
                                ? Icons.bluetooth_connected_rounded
                                : Icons.bluetooth_rounded,
                            color: isSelected ? cs.primary : null,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        bt.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14.5,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: (bt.bonded ? Colors.green : Colors.blue)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        bt.bonded ? '已配对' : '附近发现',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: bt.bonded ? Colors.green : Colors.blue,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Text(
                                  bt.address,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          if (!bt.bonded)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () async {
                                final ok = await c.pairBluetoothDevice(bt.address);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        ok
                                            ? '已向 ${bt.name} 发起配对请求，请在两端确认（也可直接选中发送）'
                                            : '发起配对失败，请尝试直接选中发送或打开系统蓝牙',
                                      ),
                                    ),
                                  );
                                }
                              },
                              child: const Text('配对'),
                            )
                          else if (isSelected)
                            Icon(Icons.check_circle_rounded, color: cs.primary, size: 20),
                        ],
                      ),
                    ),
                  );
                }),
            ] else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '局域网设备 (${c.devices.length})',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                IconButton(
                  tooltip: '刷新发现',
                  visualDensity: VisualDensity.compact,
                  onPressed: c.refreshDevices,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onPressed: c.isScanningSubnet
                      ? null
                      : () async {
                          final found = await c.scanLanSubnet();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('网段扫描完成，发现 $found 台设备'),
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.radar_rounded, size: 16),
                  label: Text(
                    c.isScanningSubnet ? '扫描中' : '扫描网段',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onPressed: _showManualIpDialog,
                  icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                  label: const Text('手动 IP', style: TextStyle(fontSize: 13)),
                ),
                if (canScanCamera)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onPressed: _scanQrConnect,
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                    label: const Text('扫码', style: TextStyle(fontSize: 13)),
                  ),
              ],
            ),
            if (c.isScanningSubnet) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: c.scanProgress),
            ],
            const SizedBox(height: 10),
            if (c.devices.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  children: [
                    Icon(Icons.wifi_find_rounded, size: 36, color: cs.outline),
                    const SizedBox(height: 8),
                    const Text('暂未发现其他在线设备'),
                    const SizedBox(height: 4),
                    Text(
                      '请确认目标设备已打开 LocalTransfer 且在同一 Wi-Fi，或使用「扫描网段 / 手动 IP」',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              )
            else
              ...c.devices.map((dev) {
                final isSelected = selected?.id == dev.id;
                final isTrusted = c.settings.isTrusted(dev.id);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TvFocusableCard(
                    selected: isSelected,
                    onTap: () => setState(() => _selectedDeviceId = dev.id),
                    child: Row(
                      children: [
                        Icon(
                          _deviceIcon(dev.deviceType),
                          color: isSelected ? cs.primary : null,
                          size: 26,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      dev.alias,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 15,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.primary.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      dev.deviceType.label,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: cs.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${dev.ip}:${dev.port}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: isTrusted ? '取消信任设备' : '设为信任设备',
                          onPressed: () => c.toggleTrustedDevice(dev),
                          icon: Icon(
                            isTrusted
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            color: isTrusted ? Colors.amber : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildComposerCard(BuildContext context) {
    final c = widget.controller;
    final cs = Theme.of(context).colorScheme;
    final selected = _selectedDevice;
    final selectedBt = _selectedBtDevice;
    final isBt = _channelMode == 1;
    final targetName = isBt ? selectedBt?.name : selected?.alias;
    final isUrl = NetworkUtils.isLikelyUrl(_textController.text);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TvFocusableCard(
                    selected: _composeMode == 0,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onTap: () => setState(() => _composeMode = 0),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.folder_copy_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('文件 / 文件夹',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TvFocusableCard(
                    selected: _composeMode == 1,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onTap: () => setState(() => _composeMode = 1),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.link_rounded, size: 18),
                        SizedBox(width: 8),
                        Text('文本 / 链接',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_composeMode == 0) ...[
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _pickFiles,
                    icon: const Icon(Icons.note_add_outlined),
                    label: const Text('选择文件'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: _pickFolder,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('选择文件夹'),
                  ),
                  if (c.pendingFiles.isNotEmpty)
                    TextButton.icon(
                      onPressed: c.clearPendingFiles,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('清空列表'),
                    ),
                ],
              ),
              if (Platform.isWindows)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '提示：也可直接把文件或文件夹拖拽到窗口中，或使用右键「发送到 LocalTransfer」。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 14),
              if (c.pendingFiles.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: cs.outline.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.upload_file_rounded,
                          size: 30, color: cs.outline),
                      const SizedBox(height: 6),
                      const Text('尚未添加待发送文件'),
                      const SizedBox(height: 2),
                      Text(
                        '支持任意文件、APK 与文件夹（自动 SHA-256 校验与断点续传）',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                )
              else ...[
                Text(
                  '待发送 ${c.pendingFiles.length} 个文件，共 ${formatBytes(c.pendingFiles.fold(0, (s, e) => s + e.size))}',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: c.pendingFiles.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final item = c.pendingFiles[idx];
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                        leading: Icon(
                          item.fileName.toLowerCase().endsWith('.apk')
                              ? Icons.android_rounded
                              : Icons.insert_drive_file_outlined,
                          size: 20,
                        ),
                        title: Text(
                          item.relativePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(formatBytes(item.size)),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => c.removePendingFile(idx),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ] else ...[
              TextField(
                controller: _textController,
                maxLines: 6,
                minLines: 4,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: '输入或粘贴要发送的文字、备忘内容或网页/资源链接地址...',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null && data!.text!.isNotEmpty) {
                        _textController.text = data.text!;
                        setState(() {});
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('粘贴剪贴板'),
                  ),
                  const SizedBox(width: 8),
                  if (_textController.text.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        _textController.clear();
                        setState(() {});
                      },
                      child: const Text('清空'),
                    ),
                  const Spacer(),
                  if (_textController.text.trim().isNotEmpty)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        isUrl ? Icons.link_rounded : Icons.text_fields_rounded,
                        size: 16,
                      ),
                      label: Text(isUrl ? '链接地址' : '纯文本'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () =>
                    setState(() => _linkHelperEnabled = !_linkHelperEnabled),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: _linkHelperEnabled,
                          visualDensity: VisualDensity.compact,
                          onChanged: (v) =>
                              setState(() => _linkHelperEnabled = v ?? false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '链接助手',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '对方有兼容应用时自动呼出选择并导入，无则按普通链接复制',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(fontSize: 11.5),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _sending ? null : _doSend,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded),
              label: Text(
                targetName == null
                    ? (isBt ? '请先选择蓝牙目标设备' : '请先选择目标设备')
                    : (_composeMode == 0
                        ? '${isBt ? "蓝牙发送文件到" : "发送文件到"} $targetName'
                        : '${isBt ? "蓝牙发送文本/链接到" : "发送文本 / 链接到"} $targetName'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _deviceIcon(DeviceType type) {
    switch (type) {
      case DeviceType.desktop:
        return Icons.computer_rounded;
      case DeviceType.tv:
        return Icons.tv_rounded;
      case DeviceType.tablet:
        return Icons.tablet_android_rounded;
      case DeviceType.web:
        return Icons.language_rounded;
      case DeviceType.phone:
        return Icons.smartphone_rounded;
    }
  }
}
