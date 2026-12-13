import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

class PackageInspection {
  final String filePath;
  final String fileName;
  final bool isSplitArchive; // .xapk / .apkm
  final Set<String> detectedAbis;
  final bool compatible;
  final String? warningMessage;

  const PackageInspection({
    required this.filePath,
    required this.fileName,
    required this.isSplitArchive,
    required this.detectedAbis,
    required this.compatible,
    this.warningMessage,
  });
}

class ApkInspector {
  static const _knownAbis = [
    'arm64-v8a',
    'armeabi-v7a',
    'armeabi',
    'x86_64',
    'x86',
  ];

  static Future<PackageInspection> inspect(
    String filePath,
    List<String> deviceAbis,
  ) async {
    final fileName = p.basename(filePath);
    final ext = p.extension(filePath).toLowerCase();
    final isSplit = ext == '.xapk' || ext == '.apkm';
    final detected = <String>{};

    InputFileStream? input;
    try {
      input = InputFileStream(filePath);
      final archive = ZipDecoder().decodeStream(input);

      if (!isSplit) {
        for (final entry in archive.files) {
          final name = entry.name.replaceAll('\\', '/');
          if (name.startsWith('lib/') && name.endsWith('.so')) {
            final parts = name.split('/');
            if (parts.length >= 3 && _knownAbis.contains(parts[1])) {
              detected.add(parts[1]);
            }
          }
        }
      } else {
        for (final entry in archive.files) {
          final lower = entry.name.toLowerCase();
          if (!lower.endsWith('.apk')) continue;
          if (lower.contains('arm64_v8a') || lower.contains('arm64-v8a')) {
            detected.add('arm64-v8a');
          } else if (lower.contains('armeabi_v7a') || lower.contains('armeabi-v7a')) {
            detected.add('armeabi-v7a');
          } else if (lower.contains('x86_64')) {
            detected.add('x86_64');
          } else if (lower.contains('x86')) {
            detected.add('x86');
          }
        }
      }
    } catch (_) {
      // If zip inspection fails, don't block user, just skip ABI check
    } finally {
      await input?.close();
    }

    if (detected.isEmpty || deviceAbis.isEmpty) {
      return PackageInspection(
        filePath: filePath,
        fileName: fileName,
        isSplitArchive: isSplit,
        detectedAbis: detected,
        compatible: true,
      );
    }

    final hasMatch = detected.any((abi) => deviceAbis.contains(abi));
    if (hasMatch) {
      return PackageInspection(
        filePath: filePath,
        fileName: fileName,
        isSplitArchive: isSplit,
        detectedAbis: detected,
        compatible: true,
      );
    }

    return PackageInspection(
      filePath: filePath,
      fileName: fileName,
      isSplitArchive: isSplit,
      detectedAbis: detected,
      compatible: false,
      warningMessage:
          '架构不兼容：$fileName 仅包含 ${detected.join(", ")}，'
          '但当前盒子支持 ${deviceAbis.join(", ")}。安装可能失败或闪退！',
    );
  }

  /// Extract matching `.apk` split files from `.xapk` or `.apkm` into [outDir].
  static Future<List<File>> extractMatchingSplits(
    String archivePath,
    Directory outDir,
    List<String> deviceAbis,
  ) async {
    await outDir.create(recursive: true);
    final extracted = <File>[];
    final input = InputFileStream(archivePath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      // Pick the highest-priority device ABI that appears in split filenames
      String? chosenAbi;
      for (final abi in deviceAbis) {
        final norm1 = abi.toLowerCase();
        final norm2 = abi.toLowerCase().replaceAll('-', '_');
        final exists = archive.files.any((e) {
          final n = e.name.toLowerCase();
          return n.endsWith('.apk') && (n.contains(norm1) || n.contains(norm2));
        });
        if (exists) {
          chosenAbi = abi;
          break;
        }
      }

      int idx = 0;
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final lower = entry.name.toLowerCase();
        if (!lower.endsWith('.apk')) continue;

        final entryAbi = _abiFromSplitName(lower);
        if (entryAbi != null && chosenAbi != null && entryAbi != chosenAbi) {
          // Skip mismatched ABI splits
          continue;
        }
        if (entryAbi != null && chosenAbi == null && !deviceAbis.contains(entryAbi)) {
          continue;
        }

        final safeName = 'split_${idx++}_${p.basename(entry.name).replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')}';
        final outFile = File(p.join(outDir.path, safeName));
        final outStream = OutputFileStream(outFile.path);
        entry.writeContent(outStream);
        await outStream.close();
        extracted.add(outFile);
      }
    } finally {
      await input.close();
    }
    return extracted;
  }

  static String? _abiFromSplitName(String lowerName) {
    if (lowerName.contains('arm64_v8a') || lowerName.contains('arm64-v8a')) {
      return 'arm64-v8a';
    }
    if (lowerName.contains('armeabi_v7a') || lowerName.contains('armeabi-v7a')) {
      return 'armeabi-v7a';
    }
    if (lowerName.contains('x86_64')) return 'x86_64';
    if (lowerName.contains('x86')) return 'x86';
    return null;
  }
}
