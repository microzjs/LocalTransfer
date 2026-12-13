import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'adb_crypto.dart';

class _AdbPacket {
  final int command;
  final int arg0;
  final int arg1;
  final Uint8List payload;

  const _AdbPacket({
    required this.command,
    required this.arg0,
    required this.arg1,
    required this.payload,
  });
}

class _AdbStream {
  final int localId;
  int remoteId = 0;
  final Completer<void> openCompleter = Completer<void>();
  final Completer<void> closeCompleter = Completer<void>();
  Completer<void>? writeAckCompleter;
  final StreamController<Uint8List> dataController = StreamController<Uint8List>();
  bool closed = false;

  _AdbStream(this.localId);
}

/// Pure-Dart TCP ADB protocol client (connect, RSA-2048 auth, shell, exec, sync push).
class AdbTcpClient {
  static const int _cmdCnxn = 0x4e584e43;
  static const int _cmdAuth = 0x48545541;
  static const int _cmdOpen = 0x4e45504f;
  static const int _cmdOkay = 0x59414b4f;
  static const int _cmdClse = 0x45534c43;
  static const int _cmdWrte = 0x45545257;

  static const int _authToken = 1;
  static const int _authSignature = 2;
  static const int _authRsaPublicKey = 3;

  static const int _adbVersion = 0x01000000;
  static const int _defaultMaxData = 262144; // 256 KB

  Socket? _socket;
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _rxBuffer = BytesBuilder(copy: false);
  final Map<int, _AdbStream> _streams = {};

  int _nextLocalId = 1;
  int _maxData = 4096;
  bool _connected = false;
  String? _deviceBanner;
  String? _host;
  int? _port;

  Completer<void>? _handshakeCompleter;
  bool _sentSignature = false;
  AdbKeyPair? _keyPair;
  void Function()? _onAwaitingDeviceAuth;

  bool get isConnected => _connected && _socket != null;
  String? get connectedHost => _host;
  int? get connectedPort => _port;
  String? get deviceBanner => _deviceBanner;

  Future<void> connect(
    String host,
    int port, {
    required AdbKeyPair keyPair,
    Duration connectTimeout = const Duration(seconds: 6),
    Duration authTimeout = const Duration(seconds: 45),
    void Function()? onAwaitingDeviceAuth,
  }) async {
    await disconnect();

    _keyPair = keyPair;
    _sentSignature = false;
    _onAwaitingDeviceAuth = onAwaitingDeviceAuth;
    _handshakeCompleter = Completer<void>();

    try {
      _socket = await Socket.connect(host, port, timeout: connectTimeout);
      _socket!.setOption(SocketOption.tcpNoDelay, true);
      _host = host;
      _port = port;

      _sub = _socket!.listen(
        _onSocketData,
        onError: (Object err) {
          _failAll(Exception('ADB 连接错误: $err'));
        },
        onDone: () {
          _failAll(Exception('ADB 连接已断开'));
        },
      );

      final bannerBytes = Uint8List.fromList([
        ...utf8.encode('host::features=cmd,stat_v2'),
        0,
      ]);
      _sendPacket(_cmdCnxn, _adbVersion, _defaultMaxData, bannerBytes);

      await _handshakeCompleter!.future.timeout(
        authTimeout,
        onTimeout: () {
          throw TimeoutException('等待电视授权超时，请在电视屏幕上点击「允许调试」后重试');
        },
      );
      _connected = true;
    } catch (e) {
      await disconnect();
      rethrow;
    }
  }

  Future<void> disconnect() async {
    _connected = false;
    _host = null;
    _port = null;
    _deviceBanner = null;
    _rxBuffer.clear();

    final sub = _sub;
    _sub = null;
    await sub?.cancel();

    final sock = _socket;
    _socket = null;
    try {
      sock?.destroy();
    } catch (_) {}

    _failAll(Exception('连接已关闭'));
  }

  void _failAll(Object error) {
    _connected = false;
    if (_handshakeCompleter != null && !_handshakeCompleter!.isCompleted) {
      _handshakeCompleter!.completeError(error);
    }
    for (final s in _streams.values.toList()) {
      s.closed = true;
      if (!s.openCompleter.isCompleted) s.openCompleter.completeError(error);
      if (s.writeAckCompleter != null && !s.writeAckCompleter!.isCompleted) {
        s.writeAckCompleter!.completeError(error);
      }
      if (!s.dataController.isClosed) {
        s.dataController.close();
      }
      if (!s.closeCompleter.isCompleted) s.closeCompleter.complete();
    }
    _streams.clear();
  }

  void _sendPacket(int command, int arg0, int arg1, Uint8List payload) {
    final sock = _socket;
    if (sock == null) throw StateError('ADB socket 未连接');

    int checksum = 0;
    for (int i = 0; i < payload.length; i++) {
      checksum = (checksum + payload[i]) & 0xFFFFFFFF;
    }

    final header = ByteData(24);
    header.setUint32(0, command, Endian.little);
    header.setUint32(4, arg0, Endian.little);
    header.setUint32(8, arg1, Endian.little);
    header.setUint32(12, payload.length, Endian.little);
    header.setUint32(16, checksum, Endian.little);
    header.setUint32(20, (command ^ 0xFFFFFFFF) & 0xFFFFFFFF, Endian.little);

    sock.add(header.buffer.asUint8List());
    if (payload.isNotEmpty) {
      sock.add(payload);
    }
  }

  void _onSocketData(Uint8List chunk) {
    _rxBuffer.add(chunk);
    _drainPackets();
  }

  void _drainPackets() {
    while (true) {
      final bytes = _rxBuffer.toBytes();
      if (bytes.length < 24) return;

      final header = ByteData.sublistView(bytes, 0, 24);
      final command = header.getUint32(0, Endian.little);
      final arg0 = header.getUint32(4, Endian.little);
      final arg1 = header.getUint32(8, Endian.little);
      final dataLen = header.getUint32(12, Endian.little);

      final totalLen = 24 + dataLen;
      if (bytes.length < totalLen) return;

      final payload = dataLen > 0
          ? Uint8List.fromList(bytes.sublist(24, totalLen))
          : Uint8List(0);

      // Keep remaining bytes
      _rxBuffer.clear();
      if (bytes.length > totalLen) {
        _rxBuffer.add(bytes.sublist(totalLen));
      }

      _handlePacket(_AdbPacket(
        command: command,
        arg0: arg0,
        arg1: arg1,
        payload: payload,
      ));
    }
  }

  void _handlePacket(_AdbPacket pkt) {
    switch (pkt.command) {
      case _cmdCnxn:
        _maxData = pkt.arg1.clamp(4096, 1024 * 1024);
        _deviceBanner = utf8.decode(pkt.payload, allowMalformed: true);
        if (_handshakeCompleter != null && !_handshakeCompleter!.isCompleted) {
          _handshakeCompleter!.complete();
        }
        break;

      case _cmdAuth:
        if (pkt.arg0 == _authToken && _keyPair != null) {
          if (!_sentSignature) {
            _sentSignature = true;
            final sig = _keyPair!.signToken(pkt.payload);
            _sendPacket(_cmdAuth, _authSignature, 0, sig);
          } else {
            _onAwaitingDeviceAuth?.call();
            final pubKey = _keyPair!.encodeAdbPublicKey();
            _sendPacket(_cmdAuth, _authRsaPublicKey, 0, pubKey);
          }
        }
        break;

      case _cmdOkay:
        final stream = _streams[pkt.arg1];
        if (stream == null) return;
        if (!stream.openCompleter.isCompleted) {
          stream.remoteId = pkt.arg0;
          stream.openCompleter.complete();
        } else if (stream.writeAckCompleter != null &&
            !stream.writeAckCompleter!.isCompleted) {
          stream.writeAckCompleter!.complete();
        }
        break;

      case _cmdWrte:
        final stream = _streams[pkt.arg1];
        if (stream == null) return;
        if (!stream.dataController.isClosed) {
          stream.dataController.add(pkt.payload);
        }
        if (isConnected || _socket != null) {
          try {
            _sendPacket(_cmdOkay, stream.localId, pkt.arg0, Uint8List(0));
          } catch (_) {}
        }
        break;

      case _cmdClse:
        final stream = _streams.remove(pkt.arg1);
        if (stream == null) return;
        stream.closed = true;
        if (!stream.openCompleter.isCompleted) {
          stream.openCompleter.completeError(Exception('设备拒绝打开流 (CLSE)'));
        }
        if (stream.writeAckCompleter != null &&
            !stream.writeAckCompleter!.isCompleted) {
          stream.writeAckCompleter!.complete();
        }
        if (!stream.dataController.isClosed) {
          stream.dataController.close();
        }
        if (!stream.closeCompleter.isCompleted) {
          stream.closeCompleter.complete();
        }
        // Acknowledge remote close if peer initiated it
        if (pkt.arg0 != 0 && _socket != null) {
          try {
            _sendPacket(_cmdClse, stream.localId, pkt.arg0, Uint8List(0));
          } catch (_) {}
        }
        break;
    }
  }

  Future<_AdbStream> _openStream(String destination) async {
    if (!isConnected) throw StateError('未连接到电视盒');
    final localId = _nextLocalId++;
    final stream = _AdbStream(localId);
    _streams[localId] = stream;

    final destBytes = Uint8List.fromList([...utf8.encode(destination), 0]);
    _sendPacket(_cmdOpen, localId, 0, destBytes);

    await stream.openCompleter.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _streams.remove(localId);
        throw TimeoutException('打开 ADB 流超时: $destination');
      },
    );
    return stream;
  }

  Future<void> _writeStream(_AdbStream stream, Uint8List data) async {
    int offset = 0;
    while (offset < data.length) {
      if (stream.closed || !isConnected) {
        throw StateError('ADB 流已中断');
      }
      final end = (offset + _maxData).clamp(0, data.length);
      final slice = Uint8List.sublistView(data, offset, end);
      stream.writeAckCompleter = Completer<void>();
      _sendPacket(_cmdWrte, stream.localId, stream.remoteId, slice);
      await stream.writeAckCompleter!.future.timeout(const Duration(seconds: 30));
      offset = end;
    }
  }

  void _closeStream(_AdbStream stream) {
    if (stream.closed) return;
    stream.closed = true;
    _streams.remove(stream.localId);
    try {
      if (_socket != null) {
        _sendPacket(_cmdClse, stream.localId, stream.remoteId, Uint8List(0));
      }
    } catch (_) {}
    if (!stream.dataController.isClosed) {
      stream.dataController.close();
    }
    if (!stream.closeCompleter.isCompleted) {
      stream.closeCompleter.complete();
    }
  }

  /// Run an ADB shell command and return UTF-8 text output.
  Future<String> runShell(
    String command, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final stream = await _openStream('shell:$command');
    final builder = BytesBuilder(copy: false);
    final sub = stream.dataController.stream.listen(builder.add);
    try {
      await stream.closeCompleter.future.timeout(timeout);
    } finally {
      await sub.cancel();
      _closeStream(stream);
    }
    return utf8
        .decode(builder.toBytes(), allowMalformed: true)
        .replaceAll('\r\n', '\n');
  }

  /// Run a raw binary ADB exec command (no PTY CRLF mangling, ideal for screencap -p).
  Future<Uint8List> runExecBytes(
    String command, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final stream = await _openStream('exec:$command');
    final builder = BytesBuilder(copy: false);
    final sub = stream.dataController.stream.listen(builder.add);
    try {
      await stream.closeCompleter.future.timeout(timeout);
    } finally {
      await sub.cancel();
      _closeStream(stream);
    }
    return builder.toBytes();
  }

  /// Push raw bytes to a remote path using ADB `sync:` protocol.
  Future<void> pushBytes(
    Uint8List data,
    String remotePath, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final stream = await _openStream('sync:');
    final replyFuture = _readSyncStatus(stream);

    try {
      final pathMode = utf8.encode('$remotePath,0644');
      await _writeStream(stream, _syncPacket('SEND', pathMode.length, pathMode));

      const syncChunkMax = 65536;
      int offset = 0;
      while (offset < data.length) {
        final end = (offset + syncChunkMax).clamp(0, data.length);
        final chunk = Uint8List.sublistView(data, offset, end);
        await _writeStream(stream, _syncPacket('DATA', chunk.length, chunk));
        offset = end;
        onProgress?.call(offset, data.length);
      }

      final mtime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      await _writeStream(stream, _syncPacket('DONE', mtime, const []));

      final status = await replyFuture.timeout(const Duration(seconds: 30));
      if (!status.ok) {
        throw Exception('ADB 推送失败: ${status.message}');
      }
      try {
        await _writeStream(stream, _syncPacket('QUIT', 0, const []));
      } catch (_) {}
    } finally {
      _closeStream(stream);
    }
  }

  /// Push a local file to a remote path using streaming 64KB ADB `sync:` chunks.
  Future<void> pushFile(
    File file,
    String remotePath, {
    void Function(int sent, int total)? onProgress,
  }) async {
    final total = await file.length();
    final stream = await _openStream('sync:');
    final replyFuture = _readSyncStatus(stream);

    final raf = await file.open(mode: FileMode.read);
    try {
      final pathMode = utf8.encode('$remotePath,0644');
      await _writeStream(stream, _syncPacket('SEND', pathMode.length, pathMode));

      const syncChunkMax = 65536;
      int sent = 0;
      while (sent < total) {
        final toRead = (total - sent).clamp(0, syncChunkMax);
        final chunk = await raf.read(toRead);
        if (chunk.isEmpty) break;
        await _writeStream(stream, _syncPacket('DATA', chunk.length, chunk));
        sent += chunk.length;
        onProgress?.call(sent, total);
      }

      final stat = await file.stat();
      final mtime = stat.modified.millisecondsSinceEpoch ~/ 1000;
      await _writeStream(stream, _syncPacket('DONE', mtime, const []));

      final status = await replyFuture.timeout(const Duration(seconds: 45));
      if (!status.ok) {
        throw Exception('ADB 推送失败: ${status.message}');
      }
      try {
        await _writeStream(stream, _syncPacket('QUIT', 0, const []));
      } catch (_) {}
    } finally {
      await raf.close();
      _closeStream(stream);
    }
  }

  Uint8List _syncPacket(String id, int arg, List<int> data) {
    final out = Uint8List(8 + data.length);
    final idBytes = ascii.encode(id);
    out.setRange(0, 4, idBytes);
    ByteData.sublistView(out, 4, 8).setUint32(0, arg, Endian.little);
    if (data.isNotEmpty) {
      out.setRange(8, 8 + data.length, data);
    }
    return out;
  }

  Future<({bool ok, String message})> _readSyncStatus(_AdbStream stream) async {
    final buf = BytesBuilder(copy: false);
    final completer = Completer<({bool ok, String message})>();
    late final StreamSubscription<Uint8List> sub;

    sub = stream.dataController.stream.listen(
      (chunk) {
        buf.add(chunk);
        final bytes = buf.toBytes();
        if (bytes.length < 8) return;
        final id = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
        final len = ByteData.sublistView(bytes, 4, 8).getUint32(0, Endian.little);
        if (id == 'OKAY') {
          if (!completer.isCompleted) {
            completer.complete((ok: true, message: 'OK'));
          }
          sub.cancel();
        } else if (id == 'FAIL') {
          if (bytes.length >= 8 + len) {
            final msg = utf8.decode(
              bytes.sublist(8, 8 + len),
              allowMalformed: true,
            );
            if (!completer.isCompleted) {
              completer.complete((ok: false, message: msg));
            }
            sub.cancel();
          }
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete((ok: false, message: 'sync 流意外关闭'));
        }
      },
    );

    return completer.future;
  }
}
