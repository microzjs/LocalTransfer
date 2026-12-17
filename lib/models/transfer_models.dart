import 'dart:async';

enum AutoAcceptMode {
  ask,
  trustedOnly,
  all;

  String get label {
    switch (this) {
      case AutoAcceptMode.ask:
        return '每次询问';
      case AutoAcceptMode.trustedOnly:
        return '仅信任设备自动接收';
      case AutoAcceptMode.all:
        return '全部自动接收';
    }
  }

  String get description {
    switch (this) {
      case AutoAcceptMode.ask:
        return '收到文件或文本时弹窗确认';
      case AutoAcceptMode.trustedOnly:
        return '标星信任的设备免确认直传';
      case AutoAcceptMode.all:
        return '局域网内设备免确认自动保存（适合电视盒）';
    }
  }

  static AutoAcceptMode fromString(String? value) {
    return AutoAcceptMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AutoAcceptMode.ask,
    );
  }
}

class PendingSendItem {
  final String localPath;
  final String relativePath;
  final String fileName;
  final int size;
  final int lastModifiedMs;

  const PendingSendItem({
    required this.localPath,
    required this.relativePath,
    required this.fileName,
    required this.size,
    required this.lastModifiedMs,
  });
}

class TransferFileMeta {
  final String fileId;
  final String fileName;
  final String relativePath;
  final int size;
  final int lastModifiedMs;
  final String transferKey;

  const TransferFileMeta({
    required this.fileId,
    required this.fileName,
    required this.relativePath,
    required this.size,
    required this.lastModifiedMs,
    required this.transferKey,
  });

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'fileName': fileName,
        'relativePath': relativePath,
        'size': size,
        'lastModifiedMs': lastModifiedMs,
        'transferKey': transferKey,
      };

  factory TransferFileMeta.fromJson(Map<String, dynamic> json) {
    return TransferFileMeta(
      fileId: json['fileId'] as String,
      fileName: json['fileName'] as String,
      relativePath: (json['relativePath'] as String?) ?? (json['fileName'] as String),
      size: (json['size'] as num).toInt(),
      lastModifiedMs: (json['lastModifiedMs'] as num?)?.toInt() ?? 0,
      transferKey: (json['transferKey'] as String?) ?? '',
    );
  }
}

enum TransferDirection { send, receive }

enum TransferStatus {
  preparing,
  transferring,
  verifying,
  completed,
  cancelled,
  failed,
}

class ActiveTransfer {
  final String sessionId;
  final TransferDirection direction;
  final String peerName;
  final String peerIp;
  final int totalFiles;
  int completedFiles;
  String currentFileName;
  final int totalBytes;
  int transferredBytes;
  final DateTime startedAt;
  TransferStatus status;
  String? statusMessage;
  bool resumedFromPartial;
  final List<String> savedPaths;

  ActiveTransfer({
    required this.sessionId,
    required this.direction,
    required this.peerName,
    required this.peerIp,
    required this.totalFiles,
    this.completedFiles = 0,
    required this.currentFileName,
    required this.totalBytes,
    this.transferredBytes = 0,
    required this.startedAt,
    this.status = TransferStatus.preparing,
    this.statusMessage,
    this.resumedFromPartial = false,
    List<String>? savedPaths,
  }) : savedPaths = savedPaths ?? [];

  double get progress {
    if (totalBytes <= 0) {
      return status == TransferStatus.completed ? 1.0 : 0.0;
    }
    return (transferredBytes / totalBytes).clamp(0.0, 1.0);
  }

  double get bytesPerSecond {
    final elapsedMs = DateTime.now().difference(startedAt).inMilliseconds;
    if (elapsedMs <= 200) return 0;
    return transferredBytes / (elapsedMs / 1000.0);
  }

  Duration? get estimatedRemaining {
    final bps = bytesPerSecond;
    if (bps <= 1024 || transferredBytes >= totalBytes) return null;
    final remainingSeconds = ((totalBytes - transferredBytes) / bps).ceil();
    return Duration(seconds: remainingSeconds);
  }

  bool get isRunning =>
      status == TransferStatus.preparing ||
      status == TransferStatus.transferring ||
      status == TransferStatus.verifying;
}

class IncomingTransferPrompt {
  final String sessionId;
  final String senderId;
  final String senderName;
  final String senderIp;
  final bool isText;
  final String? textPreview;
  final List<TransferFileMeta> files;
  final Completer<bool> completer;

  IncomingTransferPrompt({
    required this.sessionId,
    required this.senderId,
    required this.senderName,
    required this.senderIp,
    required this.isText,
    this.textPreview,
    required this.files,
    required this.completer,
  });

  int get totalBytes => files.fold(0, (sum, f) => sum + f.size);
}

class LinkHelperApp {
  final String label;
  final String packageName;
  final String activityName;
  final String uri;

  const LinkHelperApp({
    required this.label,
    required this.packageName,
    required this.activityName,
    required this.uri,
  });
}

class ReceivedNotice {
  final String id;
  final String senderName;
  final bool isText;
  final String? textContent;
  final bool autoCopied;
  final bool openWithApp;
  final List<LinkHelperApp> linkHelperApps;
  final List<String> savedPaths;
  final String? saveDir;

  const ReceivedNotice({
    required this.id,
    required this.senderName,
    required this.isText,
    this.textContent,
    this.autoCopied = false,
    this.openWithApp = false,
    this.linkHelperApps = const [],
    this.savedPaths = const [],
    this.saveDir,
  });

  List<String> get apkPaths => savedPaths
      .where((p) => p.toLowerCase().endsWith('.apk'))
      .toList(growable: false);
}

class SharedWebItem {
  final String id;
  final bool isText;
  final String title;
  final String? localPath;
  final String? textContent;
  final int size;

  const SharedWebItem({
    required this.id,
    required this.isText,
    required this.title,
    this.localPath,
    this.textContent,
    required this.size,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'isText': isText,
        'title': title,
        'textContent': textContent,
        'size': size,
      };
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatDuration(Duration? duration) {
  if (duration == null) return '--';
  final s = duration.inSeconds;
  if (s < 60) return '$s秒';
  final m = s ~/ 60;
  final rem = s % 60;
  return '$m分$rem秒';
}
