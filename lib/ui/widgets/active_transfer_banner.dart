import 'package:flutter/material.dart';

import '../../models/transfer_models.dart';

class ActiveTransferBanner extends StatelessWidget {
  final ActiveTransfer transfer;
  final VoidCallback onCancel;

  const ActiveTransferBanner({
    super.key,
    required this.transfer,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isSend = transfer.direction == TransferDirection.send;
    final percent = (transfer.progress * 100).toStringAsFixed(1);
    final speed = transfer.bytesPerSecond > 0
        ? '${formatBytes(transfer.bytesPerSecond.round())}/s'
        : '--';
    final eta = formatDuration(transfer.estimatedRemaining);

    Color statusColor = cs.primary;
    if (transfer.status == TransferStatus.completed) statusColor = Colors.green;
    if (transfer.status == TransferStatus.failed ||
        transfer.status == TransferStatus.cancelled) {
      statusColor = cs.error;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isSend ? Icons.upload_rounded : Icons.download_rounded,
                  color: statusColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${isSend ? "正在发送到" : "正在接收来自"} ${transfer.peerName}'
                    ' (${transfer.completedFiles}/${transfer.totalFiles})',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (transfer.resumedFromPartial)
                  Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      '断点续传',
                      style: TextStyle(fontSize: 11, color: Colors.amber),
                    ),
                  ),
                if (transfer.isRunning)
                  TextButton.icon(
                    onPressed: onCancel,
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('取消'),
                    style: TextButton.styleFrom(
                      foregroundColor: cs.error,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              transfer.statusMessage ?? transfer.currentFileName,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: transfer.status == TransferStatus.preparing ||
                        transfer.status == TransferStatus.verifying
                    ? null
                    : transfer.progress,
                minHeight: 8,
                color: statusColor,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${formatBytes(transfer.transferredBytes)} / ${formatBytes(transfer.totalBytes)} ($percent%)',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                Text(
                  transfer.isRunning ? '速度 $speed · 剩余 $eta' : '',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
