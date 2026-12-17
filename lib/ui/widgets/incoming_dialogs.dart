import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../models/transfer_models.dart';
import '../../services/network_utils.dart';
import '../../services/platform_bridge.dart';
import 'tv_focusable.dart';

class IncomingApprovalDialog extends StatefulWidget {
  final IncomingTransferPrompt prompt;
  final void Function(bool accept, bool trustSender) onDecision;

  const IncomingApprovalDialog({
    super.key,
    required this.prompt,
    required this.onDecision,
  });

  @override
  State<IncomingApprovalDialog> createState() => _IncomingApprovalDialogState();
}

class _IncomingApprovalDialogState extends State<IncomingApprovalDialog> {
  bool _trustSender = false;

  @override
  Widget build(BuildContext context) {
    final pr = widget.prompt;
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            pr.isText ? Icons.text_snippet_rounded : Icons.file_download_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              pr.isText ? '收到文本 / 链接' : '收到文件传输请求',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 340),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '发送方：${pr.senderName} (${pr.senderIp})',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 12),
              if (pr.isText)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    pr.textPreview ?? '',
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else ...[
                Text(
                  '共 ${pr.files.length} 个文件，总大小 ${formatBytes(pr.totalBytes)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                ...pr.files.take(6).map(
                      (f) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file_outlined, size: 16),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                f.relativePath,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              formatBytes(f.size),
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                if (pr.files.length > 6)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '... 还有 ${pr.files.length - 6} 个文件',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
              if (pr.senderId.isNotEmpty && pr.senderId != 'web-client') ...[
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: _trustSender,
                  onChanged: (v) => setState(() => _trustSender = v ?? false),
                  title: const Text('信任该设备（以后自动接收）'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => widget.onDecision(false, false),
          child: const Text('拒绝'),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => widget.onDecision(true, _trustSender),
          child: const Text('接收'),
        ),
      ],
    );
  }
}

class ReceivedNoticeDialog extends StatefulWidget {
  final ReceivedNotice notice;
  final VoidCallback onClose;

  const ReceivedNoticeDialog({
    super.key,
    required this.notice,
    required this.onClose,
  });

  @override
  State<ReceivedNoticeDialog> createState() => _ReceivedNoticeDialogState();
}

class _ReceivedNoticeDialogState extends State<ReceivedNoticeDialog> {
  bool _copied = false;
  String? _apkMessage;
  String? _helperMessage;

  @override
  void initState() {
    super.initState();
    _copied = widget.notice.autoCopied;
  }

  Future<void> _launchHelperApp(LinkHelperApp app) async {
    final ok = await PlatformBridge.launchLinkHelperApp(app);
    if (!mounted) return;
    if (ok) {
      widget.onClose();
    } else {
      setState(() => _helperMessage = '未能拉起 ${app.label}，链接已保留可手动粘贴');
    }
  }

  Future<void> _copyText() async {
    final text = widget.notice.textContent ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      setState(() => _copied = true);
    }
  }

  Future<void> _installApk(String apkPath) async {
    final res = await PlatformBridge.installApk(apkPath);
    if (!mounted) return;
    setState(() {
      if (res == 'ok') {
        _apkMessage = '已唤起系统安装器';
      } else if (res == 'permission_requested') {
        _apkMessage = '请在弹出的系统设置中允许安装未知来源应用，然后再次点击「立即安装」';
      } else {
        _apkMessage = res;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final cs = Theme.of(context).colorScheme;
    final isUrl = n.isText && NetworkUtils.isLikelyUrl(n.textContent ?? '');
    final helperApps = n.linkHelperApps;
    final hasHelperApps = n.isText && helperApps.isNotEmpty;
    final apks = n.apkPaths;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            n.isText
                ? (isUrl ? Icons.link_rounded : Icons.article_rounded)
                : (apks.isNotEmpty
                    ? Icons.android_rounded
                    : Icons.check_circle_rounded),
            color: n.isText ? cs.primary : Colors.green,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              n.isText
                  ? (isUrl ? '收到链接地址' : '收到文本信息')
                  : '接收完成 (${n.savedPaths.length} 个文件)',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '来自：${n.senderName}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (n.isText) ...[
                if (hasHelperApps) ...[
                  Text(
                    '选择本机应用直接导入链接：',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < helperApps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TvFocusableCard(
                        autofocus: i == 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        onTap: () => _launchHelperApp(helperApps[i]),
                        child: Row(
                          children: [
                            Icon(Icons.open_in_new_rounded, color: cs.primary, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                helperApps[i].label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Text('打开导入', style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ),
                  if (_helperMessage != null) ...[
                    Text(
                      _helperMessage!,
                      style: TextStyle(color: cs.error, fontSize: 12.5),
                    ),
                    const SizedBox(height: 6),
                  ],
                  const Divider(height: 16),
                ],
                if (_copied)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle, size: 16, color: Colors.green),
                        const SizedBox(width: 6),
                        Text(
                          n.autoCopied
                              ? '已自动写入系统剪贴板，可直接粘贴使用'
                              : '已复制到系统剪贴板',
                          style: const TextStyle(color: Colors.green, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(
                    n.textContent ?? '',
                    style: const TextStyle(fontSize: 15, height: 1.45),
                  ),
                ),
              ] else ...[
                Text(
                  '已通过 SHA-256 完整性校验并保存至：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  n.saveDir ?? '',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.primary,
                      ),
                ),
                const SizedBox(height: 10),
                ...n.savedPaths.take(8).map(
                      (fp) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Icon(
                              fp.toLowerCase().endsWith('.apk')
                                  ? Icons.android_rounded
                                  : Icons.insert_drive_file_outlined,
                              size: 18,
                              color: fp.toLowerCase().endsWith('.apk')
                                  ? Colors.green
                                  : null,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                p.basename(fp),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                if (n.savedPaths.length > 8)
                  Text('... 还有 ${n.savedPaths.length - 8} 个文件'),
                if (_apkMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _apkMessage!,
                    style: TextStyle(color: cs.primary, fontSize: 13),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (n.isText)
          FilledButton.icon(
            autofocus: !hasHelperApps,
            onPressed: _copyText,
            icon: Icon(_copied ? Icons.check : Icons.copy_rounded),
            label: Text(_copied ? '再次复制' : '一键复制'),
          ),
        if (!n.isText && Platform.isAndroid && apks.isNotEmpty)
          FilledButton.icon(
            autofocus: true,
            onPressed: () => _installApk(apks.first),
            icon: const Icon(Icons.install_mobile_rounded),
            label: Text(
              apks.length == 1 ? '立即安装 APK' : '安装首个 APK',
            ),
          ),
        if (!n.isText && Platform.isWindows && n.saveDir != null)
          OutlinedButton.icon(
            onPressed: () => PlatformBridge.openFileOrFolder(
              n.savedPaths.length == 1 ? n.savedPaths.first : n.saveDir!,
              isFolder: n.savedPaths.length != 1,
            ),
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('打开目录'),
          ),
        TextButton(
          autofocus: n.isText ? false : !(Platform.isAndroid && apks.isNotEmpty),
          onPressed: widget.onClose,
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
