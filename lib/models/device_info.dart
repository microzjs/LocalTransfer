enum DeviceType {
  desktop,
  phone,
  tablet,
  tv,
  web;

  String get label {
    switch (this) {
      case DeviceType.desktop:
        return '电脑';
      case DeviceType.phone:
        return '手机';
      case DeviceType.tablet:
        return '平板';
      case DeviceType.tv:
        return '电视盒';
      case DeviceType.web:
        return '浏览器';
    }
  }

  static DeviceType fromString(String? value) {
    return DeviceType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DeviceType.phone,
    );
  }
}

class DeviceInfo {
  final String id;
  final String alias;
  final String ip;
  final int port;
  final DeviceType deviceType;
  final String deviceModel;
  final String protocolVersion;
  final DateTime lastSeen;

  const DeviceInfo({
    required this.id,
    required this.alias,
    required this.ip,
    required this.port,
    required this.deviceType,
    required this.deviceModel,
    this.protocolVersion = '1.0',
    required this.lastSeen,
  });

  String get baseUrl => 'http://$ip:$port';

  DeviceInfo copyWith({
    String? id,
    String? alias,
    String? ip,
    int? port,
    DeviceType? deviceType,
    String? deviceModel,
    String? protocolVersion,
    DateTime? lastSeen,
  }) {
    return DeviceInfo(
      id: id ?? this.id,
      alias: alias ?? this.alias,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      deviceType: deviceType ?? this.deviceType,
      deviceModel: deviceModel ?? this.deviceModel,
      protocolVersion: protocolVersion ?? this.protocolVersion,
      lastSeen: lastSeen ?? this.lastSeen,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'alias': alias,
        'ip': ip,
        'port': port,
        'deviceType': deviceType.name,
        'deviceModel': deviceModel,
        'protocolVersion': protocolVersion,
      };

  factory DeviceInfo.fromJson(
    Map<String, dynamic> json, {
    String? fallbackIp,
  }) {
    return DeviceInfo(
      id: (json['id'] as String?) ?? '',
      alias: (json['alias'] as String?) ?? '未知设备',
      ip: (json['ip'] as String?)?.isNotEmpty == true
          ? json['ip'] as String
          : (fallbackIp ?? ''),
      port: (json['port'] as num?)?.toInt() ?? 53318,
      deviceType: DeviceType.fromString(json['deviceType'] as String?),
      deviceModel: (json['deviceModel'] as String?) ?? '',
      protocolVersion: (json['protocolVersion'] as String?) ?? '1.0',
      lastSeen: DateTime.now(),
    );
  }
}
