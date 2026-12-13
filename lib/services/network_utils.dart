import 'dart:io';

class LanInterface {
  final String name;
  final String ip;

  const LanInterface({required this.name, required this.ip});
}

class NetworkUtils {
  static final RegExp _urlRegex = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9+.-]{1,15}://\S+$',
  );

  static final RegExp _httpUrlInTextRegex = RegExp(
    r'https?://[^\s\u4e00-\u9fff]+',
    caseSensitive: false,
  );

  static bool isLikelyUrl(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (!trimmed.contains('\n') && _urlRegex.hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  static List<String> extractUrls(String text) {
    return _httpUrlInTextRegex
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList(growable: false);
  }

  static Future<List<LanInterface>> getLocalIpv4Interfaces() async {
    final result = <LanInterface>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        final lowerName = iface.name.toLowerCase();
        // Skip common virtual/VPN adapters from primary ordering
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          result.add(LanInterface(name: iface.name, ip: ip));
        }
        // Keep variable referenced for clarity
        if (lowerName.isEmpty) continue;
      }
    } catch (_) {}

    // Prioritize RFC1918 private LAN addresses (192.168.x.x > 10.x.x.x > 172.16-31.x.x)
    result.sort((a, b) => _ipPriority(a).compareTo(_ipPriority(b)));
    return result;
  }

  static int _ipPriority(LanInterface iface) {
    final lower = iface.name.toLowerCase();
    final isVirtual = lower.contains('virtual') ||
        lower.contains('vmware') ||
        lower.contains('vbox') ||
        lower.contains('docker') ||
        lower.contains('hyper-v') ||
        lower.contains('vethernet') ||
        lower.contains('wsl') ||
        lower.contains('tun') ||
        lower.contains('tap');
    int base = isVirtual ? 100 : 0;
    if (iface.ip.startsWith('192.168.')) return base + 1;
    if (iface.ip.startsWith('10.')) return base + 2;
    if (_is172Private(iface.ip)) return base + 3;
    return base + 50;
  }

  static bool _is172Private(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4 || parts[0] != '172') return false;
    final second = int.tryParse(parts[1]) ?? -1;
    return second >= 16 && second <= 31;
  }

  static String? getSubnetPrefix(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    return '${parts[0]}.${parts[1]}.${parts[2]}';
  }

  static String? getBroadcastIp(String ip) {
    final prefix = getSubnetPrefix(ip);
    if (prefix == null) return null;
    return '$prefix.255';
  }

  static bool isValidIpv4(String value) {
    final parts = value.trim().split('.');
    if (parts.length != 4) return false;
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }
}
