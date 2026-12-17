import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../models/transfer_models.dart';
import 'settings_service.dart';
import 'web_ui_html.dart';

class _ReceiveSession {
  final String sessionId;
  final String token;
  final String senderId;
  final String senderName;
  final String senderIp;
  final Map<String, TransferFileMeta> files;
  final Map<String, String> partPaths;
  final Map<String, int> receivedBytesPerFile;
  final Set<String> finalizedFileIds = {};
  final ActiveTransfer activeTransfer;
  bool cancelled = false;

  _ReceiveSession({
    required this.sessionId,
    required this.token,
    required this.senderId,
    required this.senderName,
    required this.senderIp,
    required this.files,
    required this.partPaths,
    required this.receivedBytesPerFile,
    required this.activeTransfer,
  });
}

class TransferServer {
  final SettingsService settings;
  final Future<bool> Function(IncomingTransferPrompt prompt) onRequestApproval;
  final void Function(ActiveTransfer transfer) onTransferUpdated;
  final void Function(String sessionId) onTransferRemoved;
  final void Function(ReceivedNotice notice) onReceiveCompleted;
  final List<SharedWebItem> Function() getWebShares;

  HttpServer? _server;
  final Map<String, _ReceiveSession> _sessions = {};
  int? _boundPort;

  bool get isRunning => _server != null;
  int get activePort => _boundPort ?? settings.port;

  TransferServer({
    required this.settings,
    required this.onRequestApproval,
    required this.onTransferUpdated,
    required this.onTransferRemoved,
    required this.onReceiveCompleted,
    required this.getWebShares,
  });

  Future<void> start() async {
    await stop();
    await Directory(settings.saveDir).create(recursive: true);
    _cleanupStalePartFiles();

    // Try configured port first; if occupied (e.g. Windows port reservation), fall back cleanly.
    final preferred = settings.port;
    HttpServer? bound;
    Object? lastErr;
    final candidates = preferred == 0
        ? [0]
        : [for (int p = preferred; p < preferred + 10 && p <= 65535; p++) p, 0];

    for (final candidate in candidates) {
      try {
        bound = await HttpServer.bind(
          InternetAddress.anyIPv4,
          candidate,
          shared: false,
        );
        break;
      } catch (e) {
        lastErr = e;
      }
    }

    if (bound == null) {
      throw lastErr ?? Exception('无法绑定局域网端口');
    }

    _server = bound;
    _boundPort = _server!.port;
    _server!.listen(_handleRequest, onError: (_) {});
  }

  Future<void> stop() async {
    for (final s in _sessions.values) {
      s.cancelled = true;
    }
    _sessions.clear();
    await _server?.close(force: true);
    _server = null;
    _boundPort = null;
  }

  void cancelSession(String sessionId) {
    final session = _sessions.remove(sessionId);
    if (session == null) return;
    session.cancelled = true;
    session.activeTransfer.status = TransferStatus.cancelled;
    session.activeTransfer.statusMessage = '已取消接收';
    onTransferUpdated(session.activeTransfer);
    Future.delayed(const Duration(seconds: 2), () {
      onTransferRemoved(sessionId);
    });
  }

  void _cleanupStalePartFiles() {
    try {
      final partDir = Directory(p.join(settings.saveDir, '.lt_partial'));
      if (!partDir.existsSync()) return;
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      for (final entity in partDir.listSync()) {
        if (entity is File) {
          final stat = entity.statSync();
          if (stat.modified.isBefore(cutoff)) {
            entity.deleteSync();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers.set('Access-Control-Allow-Origin', '*');
    req.response.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    req.response.headers.set('Access-Control-Allow-Headers', 'Content-Type');

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    final path = req.uri.path;
    try {
      if (req.method == 'GET' && path == '/api/v1/info') {
        await _handleInfo(req);
      } else if (req.method == 'POST' && path == '/api/v1/prepare-upload') {
        await _handlePrepareUpload(req);
      } else if (req.method == 'POST' && path == '/api/v1/upload-chunk') {
        await _handleUploadChunk(req);
      } else if (req.method == 'POST' && path == '/api/v1/finalize-file') {
        await _handleFinalizeFile(req);
      } else if (req.method == 'POST' && path == '/api/v1/send-text') {
        await _handleSendText(req);
      } else if (req.method == 'POST' && path == '/api/v1/cancel') {
        await _handleCancel(req);
      } else if (req.method == 'GET' && (path == '/' || path == '/web')) {
        await _handleWebUi(req);
      } else if (req.method == 'GET' && path == '/api/v1/web-shares') {
        await _handleWebShares(req);
      } else if (req.method == 'GET' && path == '/api/v1/web-download') {
        await _handleWebDownload(req);
      } else if (req.method == 'POST' && path == '/api/v1/web-upload') {
        await _handleWebUpload(req);
      } else {
        req.response.statusCode = HttpStatus.notFound;
        req.response.write('Not Found');
        await req.response.close();
      }
    } catch (e) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        req.response.write('Error: $e');
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _sendJson(HttpRequest req, Object data, {int status = 200}) async {
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(data));
    await req.response.close();
  }

  Future<void> _handleInfo(HttpRequest req) async {
    await _sendJson(req, {
      'magic': 'LocalTransfer',
      'id': settings.deviceId,
      'alias': settings.alias,
      'port': activePort,
      'deviceType': settings.deviceType.name,
      'deviceModel': settings.deviceModel,
      'protocolVersion': '1.0',
      'webEnabled': settings.webTransferEnabled,
    });
  }

  bool _shouldAutoAccept(String senderId) {
    switch (settings.autoAcceptMode) {
      case AutoAcceptMode.all:
        return true;
      case AutoAcceptMode.trustedOnly:
        return settings.isTrusted(senderId);
      case AutoAcceptMode.ask:
        return false;
    }
  }

  Future<void> _handlePrepareUpload(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final map = jsonDecode(body) as Map<String, dynamic>;
    final senderId = (map['senderId'] as String?) ?? '';
    final senderName = (map['senderName'] as String?) ?? '未知设备';
    final senderIp = req.connectionInfo?.remoteAddress.address ?? '';
    final rawFiles = (map['files'] as List<dynamic>? ?? const []);
    final files = rawFiles
        .map((e) => TransferFileMeta.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    if (files.isEmpty) {
      await _sendJson(req, {'error': 'No files'}, status: HttpStatus.badRequest);
      return;
    }

    final sessionId = const Uuid().v4();
    bool accepted = _shouldAutoAccept(senderId);
    if (!accepted) {
      final completer = Completer<bool>();
      final prompt = IncomingTransferPrompt(
        sessionId: sessionId,
        senderId: senderId,
        senderName: senderName,
        senderIp: senderIp,
        isText: false,
        files: files,
        completer: completer,
      );
      accepted = await onRequestApproval(prompt);
    }

    if (!accepted) {
      await _sendJson(
        req,
        {'accepted': false, 'reason': '对方拒绝接收'},
        status: HttpStatus.forbidden,
      );
      return;
    }

    final token = const Uuid().v4();
    final partDir = Directory(p.join(settings.saveDir, '.lt_partial'));
    await partDir.create(recursive: true);

    final fileMap = <String, TransferFileMeta>{};
    final partPaths = <String, String>{};
    final offsets = <String, int>{};
    final receivedMap = <String, int>{};
    int initialTransferred = 0;
    bool anyResumed = false;

    for (final f in files) {
      fileMap[f.fileId] = f;
      final keyHash = sha256
          .convert(utf8.encode('${senderId}_${f.transferKey}_${f.size}'))
          .toString()
          .substring(0, 24);
      final partPath = p.join(partDir.path, '$keyHash.ltpart');
      partPaths[f.fileId] = partPath;

      int existingOffset = 0;
      final partFile = File(partPath);
      if (partFile.existsSync()) {
        final len = partFile.lengthSync();
        if (len > 0 && len <= f.size) {
          existingOffset = len;
          anyResumed = true;
        } else if (len > f.size) {
          partFile.deleteSync();
        }
      }
      offsets[f.fileId] = existingOffset;
      receivedMap[f.fileId] = existingOffset;
      initialTransferred += existingOffset;
    }

    final totalBytes = files.fold<int>(0, (sum, f) => sum + f.size);
    final activeTransfer = ActiveTransfer(
      sessionId: sessionId,
      direction: TransferDirection.receive,
      peerName: senderName,
      peerIp: senderIp,
      totalFiles: files.length,
      currentFileName: files.first.fileName,
      totalBytes: totalBytes,
      transferredBytes: initialTransferred,
      startedAt: DateTime.now(),
      status: TransferStatus.transferring,
      resumedFromPartial: anyResumed,
    );

    _sessions[sessionId] = _ReceiveSession(
      sessionId: sessionId,
      token: token,
      senderId: senderId,
      senderName: senderName,
      senderIp: senderIp,
      files: fileMap,
      partPaths: partPaths,
      receivedBytesPerFile: receivedMap,
      activeTransfer: activeTransfer,
    );

    onTransferUpdated(activeTransfer);

    await _sendJson(req, {
      'accepted': true,
      'sessionId': sessionId,
      'token': token,
      'offsets': offsets,
    });
  }

  Future<void> _handleUploadChunk(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final sessionId = q['sessionId'] ?? '';
    final token = q['token'] ?? '';
    final fileId = q['fileId'] ?? '';
    final offset = int.tryParse(q['offset'] ?? '') ?? -1;

    final session = _sessions[sessionId];
    if (session == null || session.token != token || session.cancelled) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write('Invalid or cancelled session');
      await req.response.close();
      return;
    }

    final meta = session.files[fileId];
    final partPath = session.partPaths[fileId];
    if (meta == null || partPath == null || offset < 0) {
      req.response.statusCode = HttpStatus.badRequest;
      req.response.write('Invalid file or offset');
      await req.response.close();
      return;
    }

    final file = File(partPath);
    if (!file.existsSync()) {
      await file.create(recursive: true);
    }

    final raf = await file.open(mode: FileMode.writeOnlyAppend);
    int written = 0;
    try {
      await raf.setPosition(offset);
      await for (final chunk in req) {
        if (session.cancelled) break;
        await raf.writeFrom(chunk);
        written += chunk.length;
        final newFileReceived = offset + written;
        final prev = session.receivedBytesPerFile[fileId] ?? 0;
        if (newFileReceived > prev) {
          session.receivedBytesPerFile[fileId] = newFileReceived;
        }
        session.activeTransfer.currentFileName = meta.fileName;
        session.activeTransfer.transferredBytes = session.receivedBytesPerFile.values
            .fold<int>(0, (a, b) => a + b);
        session.activeTransfer.status = TransferStatus.transferring;
        onTransferUpdated(session.activeTransfer);
      }
      await raf.flush();
    } finally {
      await raf.close();
    }

    if (session.cancelled) {
      req.response.statusCode = HttpStatus.conflict;
      req.response.write('Cancelled');
      await req.response.close();
      return;
    }

    await _sendJson(req, {
      'ok': true,
      'received': offset + written,
    });
  }

  Future<void> _handleFinalizeFile(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final sessionId = q['sessionId'] ?? '';
    final token = q['token'] ?? '';
    final fileId = q['fileId'] ?? '';
    final expectedSha256 = (q['sha256'] ?? '').toLowerCase();

    final session = _sessions[sessionId];
    if (session == null || session.token != token || session.cancelled) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write('Invalid session');
      await req.response.close();
      return;
    }

    final meta = session.files[fileId];
    final partPath = session.partPaths[fileId];
    if (meta == null || partPath == null) {
      req.response.statusCode = HttpStatus.badRequest;
      req.response.write('Invalid fileId');
      await req.response.close();
      return;
    }

    final partFile = File(partPath);
    if (!partFile.existsSync()) {
      // Handle 0-byte empty file
      if (meta.size == 0) {
        await partFile.create(recursive: true);
      } else {
        await _sendJson(req, {'verified': false, 'error': 'Missing part file'}, status: 400);
        return;
      }
    }

    // Streaming SHA-256 verification
    session.activeTransfer.status = TransferStatus.verifying;
    session.activeTransfer.statusMessage = '正在校验 ${meta.fileName} (SHA-256)...';
    onTransferUpdated(session.activeTransfer);

    final actualDigest = await sha256.bind(partFile.openRead()).first;
    final actualSha = actualDigest.toString().toLowerCase();

    if (expectedSha256.isNotEmpty && actualSha != expectedSha256) {
      // Corrupted file -> remove part so next attempt starts cleanly
      try {
        await partFile.delete();
      } catch (_) {}
      session.activeTransfer.status = TransferStatus.failed;
      session.activeTransfer.statusMessage = '文件校验失败（SHA-256 不一致）';
      onTransferUpdated(session.activeTransfer);
      await _sendJson(
        req,
        {'verified': false, 'error': 'SHA-256 mismatch'},
        status: HttpStatus.unprocessableEntity,
      );
      return;
    }

    final targetPath = await _resolveUniqueSavePath(meta.relativePath, meta.fileName);
    await Directory(p.dirname(targetPath)).create(recursive: true);
    try {
      await partFile.rename(targetPath);
    } catch (_) {
      await partFile.copy(targetPath);
      await partFile.delete();
    }

    session.finalizedFileIds.add(fileId);
    session.activeTransfer.completedFiles = session.finalizedFileIds.length;
    session.activeTransfer.savedPaths.add(targetPath);
    session.activeTransfer.statusMessage = null;

    if (session.finalizedFileIds.length >= session.files.length) {
      session.activeTransfer.status = TransferStatus.completed;
      session.activeTransfer.transferredBytes = session.activeTransfer.totalBytes;
      onTransferUpdated(session.activeTransfer);

      final notice = ReceivedNotice(
        id: sessionId,
        senderName: session.senderName,
        isText: false,
        savedPaths: List<String>.from(session.activeTransfer.savedPaths),
        saveDir: settings.saveDir,
      );
      onReceiveCompleted(notice);

      _sessions.remove(sessionId);
      Future.delayed(const Duration(seconds: 2), () {
        onTransferRemoved(sessionId);
      });
    } else {
      session.activeTransfer.status = TransferStatus.transferring;
      onTransferUpdated(session.activeTransfer);
    }

    await _sendJson(req, {
      'verified': true,
      'sha256': actualSha,
      'savedPath': targetPath,
    });
  }

  Future<void> _handleSendText(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final map = jsonDecode(body) as Map<String, dynamic>;
    final senderId = (map['senderId'] as String?) ?? '';
    final senderName = (map['senderName'] as String?) ?? '未知设备';
    final senderIp = req.connectionInfo?.remoteAddress.address ?? '';
    final text = (map['text'] as String?) ?? '';
    final openWithApp = (map['openWithApp'] as bool?) ?? false;

    if (text.trim().isEmpty) {
      await _sendJson(req, {'error': 'Empty text'}, status: HttpStatus.badRequest);
      return;
    }

    bool accepted = _shouldAutoAccept(senderId);
    if (!accepted) {
      final completer = Completer<bool>();
      final prompt = IncomingTransferPrompt(
        sessionId: const Uuid().v4(),
        senderId: senderId,
        senderName: senderName,
        senderIp: senderIp,
        isText: true,
        textPreview: text,
        files: const [],
        completer: completer,
      );
      accepted = await onRequestApproval(prompt);
    }

    if (!accepted) {
      await _sendJson(
        req,
        {'accepted': false, 'reason': '对方拒绝接收'},
        status: HttpStatus.forbidden,
      );
      return;
    }

    onReceiveCompleted(ReceivedNotice(
      id: const Uuid().v4(),
      senderName: senderName,
      isText: true,
      textContent: text,
      autoCopied: settings.autoCopyText,
      openWithApp: openWithApp,
    ));

    await _sendJson(req, {'accepted': true});
  }

  Future<void> _handleCancel(HttpRequest req) async {
    final q = req.uri.queryParameters;
    final sessionId = q['sessionId'] ?? '';
    if (sessionId.isNotEmpty) {
      cancelSession(sessionId);
    }
    await _sendJson(req, {'ok': true});
  }

  Future<void> _handleWebUi(HttpRequest req) async {
    if (!settings.webTransferEnabled) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.headers.contentType = ContentType.html;
      req.response.write('<h3>网页互传未开启，请在对方 LocalTransfer 中打开「网页互传」。</h3>');
      await req.response.close();
      return;
    }
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
    req.response.write(buildOfflineWebUiHtml(
      deviceName: settings.alias,
      deviceTypeLabel: settings.deviceType.label,
    ));
    await req.response.close();
  }

  Future<void> _handleWebShares(HttpRequest req) async {
    if (!settings.webTransferEnabled) {
      await _sendJson(req, const [], status: HttpStatus.forbidden);
      return;
    }
    final items = getWebShares().map((e) => e.toJson()).toList();
    await _sendJson(req, items);
  }

  Future<void> _handleWebDownload(HttpRequest req) async {
    if (!settings.webTransferEnabled) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final id = req.uri.queryParameters['id'] ?? '';
    final item = getWebShares().where((e) => e.id == id && !e.isText).firstOrNull;
    if (item == null || item.localPath == null) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final file = File(item.localPath!);
    if (!file.existsSync()) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final encodedName = Uri.encodeComponent(item.title);
    req.response.statusCode = HttpStatus.ok;
    req.response.headers.contentType = ContentType.binary;
    req.response.headers.contentLength = file.lengthSync();
    req.response.headers.set(
      'Content-Disposition',
      "attachment; filename*=UTF-8''$encodedName",
    );
    await req.response.addStream(file.openRead());
    await req.response.close();
  }

  Future<void> _handleWebUpload(HttpRequest req) async {
    if (!settings.webTransferEnabled) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final fileName = req.uri.queryParameters['fileName'] ?? 'file_${DateTime.now().millisecondsSinceEpoch}';
    final size = int.tryParse(req.uri.queryParameters['size'] ?? '') ?? 0;
    final senderIp = req.connectionInfo?.remoteAddress.address ?? '';
    final sessionId = const Uuid().v4();

    bool accepted = settings.autoAcceptMode == AutoAcceptMode.all;
    if (!accepted) {
      final completer = Completer<bool>();
      final prompt = IncomingTransferPrompt(
        sessionId: sessionId,
        senderId: 'web-client',
        senderName: '网页浏览器 ($senderIp)',
        senderIp: senderIp,
        isText: false,
        files: [
          TransferFileMeta(
            fileId: 'web-1',
            fileName: fileName,
            relativePath: fileName,
            size: size,
            lastModifiedMs: 0,
            transferKey: sessionId,
          ),
        ],
        completer: completer,
      );
      accepted = await onRequestApproval(prompt);
    }

    if (!accepted) {
      req.response.statusCode = HttpStatus.forbidden;
      req.response.write('Rejected');
      await req.response.close();
      return;
    }

    final targetPath = await _resolveUniqueSavePath(fileName, fileName);
    await Directory(p.dirname(targetPath)).create(recursive: true);

    final activeTransfer = ActiveTransfer(
      sessionId: sessionId,
      direction: TransferDirection.receive,
      peerName: '网页浏览器',
      peerIp: senderIp,
      totalFiles: 1,
      currentFileName: fileName,
      totalBytes: size,
      startedAt: DateTime.now(),
      status: TransferStatus.transferring,
    );
    onTransferUpdated(activeTransfer);

    final sink = File(targetPath).openWrite();
    int received = 0;
    try {
      await for (final chunk in req) {
        sink.add(chunk);
        received += chunk.length;
        activeTransfer.transferredBytes = received;
        onTransferUpdated(activeTransfer);
      }
      await sink.flush();
      await sink.close();
    } catch (e) {
      await sink.close();
      activeTransfer.status = TransferStatus.failed;
      activeTransfer.statusMessage = '接收失败：$e';
      onTransferUpdated(activeTransfer);
      rethrow;
    }

    activeTransfer.completedFiles = 1;
    activeTransfer.status = TransferStatus.completed;
    activeTransfer.savedPaths.add(targetPath);
    onTransferUpdated(activeTransfer);

    onReceiveCompleted(ReceivedNotice(
      id: sessionId,
      senderName: '网页浏览器',
      isText: false,
      savedPaths: [targetPath],
      saveDir: settings.saveDir,
    ));

    Future.delayed(const Duration(seconds: 2), () {
      onTransferRemoved(sessionId);
    });

    await _sendJson(req, {'ok': true, 'savedPath': targetPath});
  }

  Future<String> _resolveUniqueSavePath(
    String rawRelativePath,
    String fallbackName,
  ) async {
    // Sanitize relative path to prevent directory traversal
    final normalized = rawRelativePath.replaceAll('\\', '/');
    final segments = normalized
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .map((s) => s.replaceAll(RegExp(r'[<>:"|?*]'), '_'))
        .toList();

    final safeParts = segments.isEmpty
        ? [fallbackName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')]
        : segments;

    final candidate = p.joinAll([settings.saveDir, ...safeParts]);
    if (!File(candidate).existsSync()) return candidate;

    final dir = p.dirname(candidate);
    final baseName = p.basenameWithoutExtension(candidate);
    final ext = p.extension(candidate);
    int counter = 1;
    while (true) {
      final alt = p.join(dir, '$baseName ($counter)$ext');
      if (!File(alt).existsSync()) return alt;
      counter++;
    }
  }
}
