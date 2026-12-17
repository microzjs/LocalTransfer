import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/device_info.dart';
import '../models/transfer_models.dart';
import 'settings_service.dart';

class TransferClient {
  static const int chunkSize = 2 * 1024 * 1024; // 2 MB chunks for smooth LAN speed & resume

  final SettingsService settings;
  final void Function(ActiveTransfer transfer) onTransferUpdated;
  final void Function(String sessionId) onTransferRemoved;

  final Set<String> _cancelledSessions = {};

  TransferClient({
    required this.settings,
    required this.onTransferUpdated,
    required this.onTransferRemoved,
  });

  void cancelSession(String sessionId, {DeviceInfo? target}) {
    _cancelledSessions.add(sessionId);
    if (target != null) {
      _notifyRemoteCancel(target, sessionId);
    }
  }

  Future<void> _notifyRemoteCancel(DeviceInfo target, String sessionId) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client.postUrl(
        Uri.parse('${target.baseUrl}/api/v1/cancel?sessionId=$sessionId'),
      );
      await req.close();
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  /// Collect individual files AND recursively traverse folders preserving relative paths
  static Future<List<PendingSendItem>> collectItemsFromPaths(
    List<String> paths,
  ) async {
    final items = <PendingSendItem>[];
    for (final rawPath in paths) {
      final type = FileSystemEntity.typeSync(rawPath);
      if (type == FileSystemEntityType.file) {
        final f = File(rawPath);
        final stat = await f.stat();
        final name = p.basename(rawPath);
        items.add(PendingSendItem(
          localPath: rawPath,
          relativePath: name,
          fileName: name,
          size: stat.size,
          lastModifiedMs: stat.modified.millisecondsSinceEpoch,
        ));
      } else if (type == FileSystemEntityType.directory) {
        final rootDir = Directory(rawPath);
        final rootFolderName = p.basename(rawPath);
        await for (final entity in rootDir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            final stat = await entity.stat();
            final relFromRoot = p.relative(entity.path, from: rawPath);
            final relPath = p
                .join(rootFolderName, relFromRoot)
                .replaceAll('\\', '/');
            items.add(PendingSendItem(
              localPath: entity.path,
              relativePath: relPath,
              fileName: p.basename(entity.path),
              size: stat.size,
              lastModifiedMs: stat.modified.millisecondsSinceEpoch,
            ));
          }
        }
      }
    }
    return items;
  }

  /// Send plain text or URL to a peer
  Future<({bool ok, String message})> sendText(
    DeviceInfo target,
    String text, {
    bool openWithApp = false,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(
        Uri.parse('${target.baseUrl}/api/v1/send-text'),
      );
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'senderId': settings.deviceId,
        'senderName': settings.alias,
        'text': text,
        'openWithApp': openWithApp,
      }));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 200) {
        return (ok: true, message: '已发送至 ${target.alias}');
      }
      try {
        final m = jsonDecode(body) as Map<String, dynamic>;
        return (ok: false, message: (m['reason'] ?? m['error'] ?? '发送失败').toString());
      } catch (_) {
        return (ok: false, message: '发送失败 (${res.statusCode})');
      }
    } catch (e) {
      return (ok: false, message: '连接失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// Send files/folders with chunked streaming, resume support, and SHA-256 verification
  Future<({bool ok, String message})> sendFiles(
    DeviceInfo target,
    List<PendingSendItem> items,
  ) async {
    if (items.isEmpty) return (ok: false, message: '没有选择任何文件');

    final metas = <TransferFileMeta>[];
    final itemById = <String, PendingSendItem>{};
    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      final fileId = 'f_$i';
      final transferKey = '${item.relativePath}|${item.size}|${item.lastModifiedMs}';
      metas.add(TransferFileMeta(
        fileId: fileId,
        fileName: item.fileName,
        relativePath: item.relativePath,
        size: item.size,
        lastModifiedMs: item.lastModifiedMs,
        transferKey: transferKey,
      ));
      itemById[fileId] = item;
    }

    final totalBytes = items.fold<int>(0, (sum, e) => sum + e.size);
    final tempId = const Uuid().v4();
    final activeTransfer = ActiveTransfer(
      sessionId: tempId,
      direction: TransferDirection.send,
      peerName: target.alias,
      peerIp: target.ip,
      totalFiles: items.length,
      currentFileName: items.first.fileName,
      totalBytes: totalBytes,
      startedAt: DateTime.now(),
      status: TransferStatus.preparing,
      statusMessage: '等待对方确认...',
    );
    onTransferUpdated(activeTransfer);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 30);

    String remoteSessionId = tempId;
    try {
      // 1. Prepare upload
      final prepReq = await client.postUrl(
        Uri.parse('${target.baseUrl}/api/v1/prepare-upload'),
      );
      prepReq.headers.contentType = ContentType.json;
      prepReq.write(jsonEncode({
        'senderId': settings.deviceId,
        'senderName': settings.alias,
        'files': metas.map((m) => m.toJson()).toList(),
      }));
      final prepRes = await prepReq.close().timeout(const Duration(minutes: 2));
      final prepBody = await prepRes.transform(utf8.decoder).join();

      if (prepRes.statusCode != 200) {
        String reason = '对方拒绝或连接失败';
        try {
          final m = jsonDecode(prepBody) as Map<String, dynamic>;
          reason = (m['reason'] ?? m['error'] ?? reason).toString();
        } catch (_) {}
        activeTransfer.status = TransferStatus.failed;
        activeTransfer.statusMessage = reason;
        onTransferUpdated(activeTransfer);
        _scheduleRemove(tempId);
        return (ok: false, message: reason);
      }

      final prepData = jsonDecode(prepBody) as Map<String, dynamic>;
      remoteSessionId = prepData['sessionId'] as String;
      final token = prepData['token'] as String;
      final rawOffsets = Map<String, dynamic>.from(
        (prepData['offsets'] as Map?) ?? const {},
      );

      // Re-key transfer if needed
      if (remoteSessionId != tempId) {
        onTransferRemoved(tempId);
      }

      final offsets = <String, int>{};
      int initialTransferred = 0;
      bool anyResumed = false;
      for (final m in metas) {
        final off = (rawOffsets[m.fileId] as num?)?.toInt() ?? 0;
        offsets[m.fileId] = off;
        initialTransferred += off;
        if (off > 0) anyResumed = true;
      }

      final liveTransfer = ActiveTransfer(
        sessionId: remoteSessionId,
        direction: TransferDirection.send,
        peerName: target.alias,
        peerIp: target.ip,
        totalFiles: items.length,
        currentFileName: items.first.fileName,
        totalBytes: totalBytes,
        transferredBytes: initialTransferred,
        startedAt: DateTime.now(),
        status: TransferStatus.transferring,
        resumedFromPartial: anyResumed,
      );
      onTransferUpdated(liveTransfer);

      // 2. Upload each file in resumable 2MB chunks + compute streaming SHA-256
      int bytesSentBeforeCurrentFile = 0;
      for (final m in metas) {
        if (_cancelledSessions.contains(tempId) ||
            _cancelledSessions.contains(remoteSessionId)) {
          await _notifyRemoteCancel(target, remoteSessionId);
          liveTransfer.status = TransferStatus.cancelled;
          liveTransfer.statusMessage = '已取消发送';
          onTransferUpdated(liveTransfer);
          _scheduleRemove(remoteSessionId);
          return (ok: false, message: '已取消发送');
        }

        final item = itemById[m.fileId]!;
        final file = File(item.localPath);
        final resumeOffset = offsets[m.fileId] ?? 0;

        liveTransfer.currentFileName = item.fileName;
        liveTransfer.status = TransferStatus.transferring;
        liveTransfer.statusMessage =
            resumeOffset > 0 ? '断点续传中（从 ${formatBytes(resumeOffset)} 继续）' : null;
        onTransferUpdated(liveTransfer);

        final digestSink = _SingleDigestSink();
        final shaSink = sha256.startChunkedConversion(digestSink);

        final raf = await file.open(mode: FileMode.read);
        try {
          // If resuming, hash the already-uploaded prefix so final SHA-256 covers the full file
          int cursor = 0;
          while (cursor < resumeOffset) {
            final toRead = (resumeOffset - cursor).clamp(0, chunkSize);
            final bytes = await raf.read(toRead);
            if (bytes.isEmpty) break;
            shaSink.add(bytes);
            cursor += bytes.length;
          }

          int uploadOffset = resumeOffset;
          while (uploadOffset < item.size) {
            if (_cancelledSessions.contains(tempId) ||
                _cancelledSessions.contains(remoteSessionId)) {
              await _notifyRemoteCancel(target, remoteSessionId);
              liveTransfer.status = TransferStatus.cancelled;
              liveTransfer.statusMessage = '已取消发送';
              onTransferUpdated(liveTransfer);
              _scheduleRemove(remoteSessionId);
              return (ok: false, message: '已取消发送');
            }

            final toRead = (item.size - uploadOffset).clamp(0, chunkSize);
            final chunkBytes = await raf.read(toRead);
            if (chunkBytes.isEmpty) break;

            shaSink.add(chunkBytes);

            final chunkUri = Uri.parse(
              '${target.baseUrl}/api/v1/upload-chunk'
              '?sessionId=${Uri.encodeQueryComponent(remoteSessionId)}'
              '&token=${Uri.encodeQueryComponent(token)}'
              '&fileId=${Uri.encodeQueryComponent(m.fileId)}'
              '&offset=$uploadOffset',
            );
            final chunkReq = await client.postUrl(chunkUri);
            chunkReq.headers.contentType = ContentType.binary;
            chunkReq.headers.contentLength = chunkBytes.length;
            chunkReq.add(chunkBytes);
            final chunkRes = await chunkReq.close().timeout(const Duration(seconds: 60));
            await chunkRes.drain<void>();
            if (chunkRes.statusCode != 200) {
              throw HttpException('分片上传失败 (${chunkRes.statusCode})');
            }

            uploadOffset += chunkBytes.length;
            liveTransfer.transferredBytes = bytesSentBeforeCurrentFile + uploadOffset;
            onTransferUpdated(liveTransfer);
          }
        } finally {
          await raf.close();
        }

        shaSink.close();
        final fileSha256 = digestSink.value.toString();

        // 3. Finalize & verify SHA-256 on receiver
        liveTransfer.status = TransferStatus.verifying;
        liveTransfer.statusMessage = '对方正在校验 ${item.fileName} (SHA-256)...';
        onTransferUpdated(liveTransfer);

        final finUri = Uri.parse(
          '${target.baseUrl}/api/v1/finalize-file'
          '?sessionId=${Uri.encodeQueryComponent(remoteSessionId)}'
          '&token=${Uri.encodeQueryComponent(token)}'
          '&fileId=${Uri.encodeQueryComponent(m.fileId)}'
          '&sha256=$fileSha256',
        );
        final finReq = await client.postUrl(finUri);
        final finRes = await finReq.close().timeout(const Duration(minutes: 5));
        final finBody = await finRes.transform(utf8.decoder).join();
        if (finRes.statusCode != 200) {
          throw HttpException('文件完整性校验失败：$finBody');
        }

        bytesSentBeforeCurrentFile += item.size;
        liveTransfer.completedFiles += 1;
        liveTransfer.transferredBytes = bytesSentBeforeCurrentFile;
        onTransferUpdated(liveTransfer);
      }

      liveTransfer.status = TransferStatus.completed;
      liveTransfer.statusMessage = '已通过 SHA-256 校验，传输完成';
      onTransferUpdated(liveTransfer);
      _scheduleRemove(remoteSessionId);
      return (ok: true, message: '已发送 ${items.length} 个文件至 ${target.alias}');
    } catch (e) {
      activeTransfer.status = TransferStatus.failed;
      activeTransfer.statusMessage = '传输中断：$e（重试将自动断点续传）';
      onTransferUpdated(activeTransfer);
      _scheduleRemove(remoteSessionId);
      _scheduleRemove(tempId);
      return (ok: false, message: '传输中断：$e');
    } finally {
      _cancelledSessions.remove(tempId);
      _cancelledSessions.remove(remoteSessionId);
      client.close(force: true);
    }
  }

  void _scheduleRemove(String sessionId) {
    Future.delayed(const Duration(seconds: 3), () {
      onTransferRemoved(sessionId);
    });
  }
}

class _SingleDigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
