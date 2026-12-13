import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../models/transfer_models.dart';
import '../../services/app_controller.dart';
import '../widgets/tv_focusable.dart';

class WebShareScreen extends StatelessWidget {
  final AppController controller;

  const WebShareScreen({super.key, required this.controller});

  Future<void> _addFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    final paths = result.paths.whereType<String>().toList();
    if (paths.isNotEmpty) {
      await controller.addFilesToWebShare(paths);
    }
  }

  Future<void> _addTextDialog(BuildContext context) async {
    final textCtrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加可供浏览器复制的文本 / 链接'),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          maxLines: 5,
          minLines: 3,
          decoration: const InputDecoration(
            hintText: '输入文字或链接地址，打开网页即可一键复制...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textCtrl.text),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (res != null && res.trim().isNotEmpty) {
      controller.addTextToWebShare(res);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 780;
    final isTv = controller.settings.isTvMode;

    return SingleChildScrollView(
      padding: EdgeInsets.all(isTv ? 20 : (isWide ? 18 : 12)),
      child: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: _buildAccessCard(context, isWide: true)),
                const SizedBox(width: 18),
                Expanded(flex: 6, child: _buildHostShareCard(context, isWide: true)),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildAccessCard(context, isWide: false),
                const SizedBox(height: 12),
                _buildHostShareCard(context, isWide: false),
              ],
            ),
    );
  }

  Widget _buildAccessCard(BuildContext context, {required bool isWide}) {
    final enabled = controller.settings.webTransferEnabled;
    final cs = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            TvFocusableCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              onTap: () => controller.updateWebTransferEnabled(!enabled),
              child: Row(
                children: [
                  Icon(Icons.public_rounded, color: cs.primary),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '局域网网页互传',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '无需安装客户端，浏览器打开即可双向传文件与文字',
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: enabled,
                    onChanged: controller.updateWebTransferEnabled,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            if (enabled) ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: controller.webUrl,
                  version: QrVersions.auto,
                  size: isWide ? 190 : 160,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              SelectableText(
                controller.webUrl,
                style: TextStyle(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: controller.webUrl));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制网页互传地址')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('复制网页地址'),
              ),
            ] else
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Text('网页互传已关闭，开启后可通过局域网浏览器免装互传。'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHostShareCard(BuildContext context, {required bool isWide}) {
    final shares = controller.webShares;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '供浏览器下载 / 复制的内容',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              '在这里添加本机文件或文本/链接后，其他设备用浏览器访问${isWide ? "左侧" : "上方"}地址即可直接下载或复制（重启软件自动清空）。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _addFiles,
                  icon: const Icon(Icons.upload_file_rounded),
                  label: const Text('添加分享文件'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _addTextDialog(context),
                  icon: const Icon(Icons.text_fields_rounded),
                  label: const Text('添加分享文本/链接'),
                ),
                if (shares.isNotEmpty)
                  TextButton.icon(
                    onPressed: controller.clearWebShares,
                    icon: const Icon(Icons.clear_all_rounded),
                    label: const Text('全部清空'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (shares.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    '当前未添加分享内容（浏览器端依然可以直接向本机上传文件和文字）',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              )
            else
              ...shares.map(
                (item) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    item.isText
                        ? Icons.link_rounded
                        : Icons.insert_drive_file_outlined,
                  ),
                  title: Text(
                    item.isText ? (item.textContent ?? '') : item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    item.isText ? '文本 / 链接' : formatBytes(item.size),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => controller.removeWebShare(item.id),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
