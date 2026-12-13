import 'package:flutter/material.dart';

/// Four-tier application management recommendation levels
enum RemovalLevel {
  recommended, // 推荐精简：安全可冻结/卸载，无系统副作用
  advanced, // 进阶：按需精简，关闭后仅少量对应功能不可用
  expert, // 谨慎：专家级，误冻可能影响部分系统功能或外设
  unsafe, // 不建议：核心系统组件，冻结极易导致黑屏或无法开机
  unlisted; // 未收录 / 第三方自装

  String get label {
    switch (this) {
      case RemovalLevel.recommended:
        return '推荐精简';
      case RemovalLevel.advanced:
        return '进阶可选';
      case RemovalLevel.expert:
        return '谨慎操作';
      case RemovalLevel.unsafe:
        return '不建议动';
      case RemovalLevel.unlisted:
        return '未收录';
    }
  }

  String get shortLabel {
    switch (this) {
      case RemovalLevel.recommended:
        return '推荐';
      case RemovalLevel.advanced:
        return '进阶';
      case RemovalLevel.expert:
        return '谨慎';
      case RemovalLevel.unsafe:
        return '不建议';
      case RemovalLevel.unlisted:
        return '未收录';
    }
  }

  Color get color {
    switch (this) {
      case RemovalLevel.recommended:
        return const Color(0xFF10B981);
      case RemovalLevel.advanced:
        return const Color(0xFFF59E0B);
      case RemovalLevel.expert:
        return const Color(0xFFF97316);
      case RemovalLevel.unsafe:
        return const Color(0xFFEF4444);
      case RemovalLevel.unlisted:
        return const Color(0xFF64748B);
    }
  }

  bool get needsDangerConfirm =>
      this == RemovalLevel.expert || this == RemovalLevel.unsafe;
}

class AppCatalogEntry {
  final String displayName;
  final String category;
  final RemovalLevel level;
  final String description;

  const AppCatalogEntry({
    required this.displayName,
    required this.category,
    required this.level,
    required this.description,
  });
}

/// Curated offline Chinese app catalog for Android TV boxes and standard AOSP components.
class AppCatalog {
  static AppCatalogEntry lookup(String packageName, {required bool isSystem}) {
    final exact = _exactEntries[packageName];
    if (exact != null) return exact;

    final lower = packageName.toLowerCase();

    // Smart pattern matching for system overlays & OEM modules
    if (lower.contains('.overlay') ||
        lower.contains('resoverlay') ||
        lower.contains('frameworkoverlay') ||
        lower.endsWith('.resources')) {
      return const AppCatalogEntry(
        displayName: '系统资源覆盖层 (Overlay)',
        category: '系统界面资源',
        level: RemovalLevel.unsafe,
        description: 'Android RRO 系统主题、分辨率或框架参数覆盖包，几乎不占内存；冻结可能导致系统设置崩溃或界面异常，不建议改动。',
      );
    }

    if (lower.startsWith('com.android.cts.')) {
      return const AppCatalogEntry(
        displayName: '系统兼容性测试垫片 (CTS)',
        category: '系统测试',
        level: RemovalLevel.recommended,
        description: '出厂兼容性测试（CTS）遗留组件，日常使用完全不需要，可安全冻结。',
      );
    }

    if (lower.startsWith('com.android.providers.')) {
      return const AppCatalogEntry(
        displayName: 'Android 系统数据提供程序',
        category: '系统核心',
        level: RemovalLevel.expert,
        description: '向系统和应用提供本地数据存储接口，随意冻结可能导致对应功能闪退。',
      );
    }

    if (lower.startsWith('com.realtek.') ||
        lower.startsWith('com.rtk.') ||
        lower.startsWith('com.amlogic.') ||
        lower.startsWith('com.rockchip.')) {
      return const AppCatalogEntry(
        displayName: '芯片厂商底层组件',
        category: '硬件驱动/芯片',
        level: RemovalLevel.expert,
        description: '电视盒子主控芯片配套底层服务，涉及画质、投屏或系统接口，非必要不建议冻结。',
      );
    }

    if (lower.startsWith('com.sdt.')) {
      return const AppCatalogEntry(
        displayName: '盒端厂商定制服务',
        category: '厂商定制',
        level: RemovalLevel.expert,
        description: '电视盒子 OEM 厂商定制组件（按键映射、指示灯、系统定制等），请确认具体用途后再决定是否冻结。',
      );
    }

    if (!isSystem) {
      return const AppCatalogEntry(
        displayName: '用户安装的第三方应用',
        category: '第三方应用',
        level: RemovalLevel.unlisted,
        description: '你自行安装的第三方软件，可根据日常使用需求自由卸载、清理数据或冻结。',
      );
    }

    return const AppCatalogEntry(
      displayName: '未收录系统应用',
      category: '系统组件',
      level: RemovalLevel.unlisted,
      description: '数据库暂未收录该系统包；若不清楚用途，建议先保留或冻结测试（冻结可随时恢复，不会破坏系统分区）。',
    );
  }

  static const Map<String, AppCatalogEntry> _exactEntries = {
    // ==================== 推荐精简 (Recommended) ====================
    'com.android.tv.feedbackconsent': AppCatalogEntry(
      displayName: 'Android TV 反馈许可',
      category: '诊断与统计',
      level: RemovalLevel.recommended,
      description: '电视端诊断数据上报授权组件，不参与日常播放，推荐安全冻结。',
    ),
    'com.google.android.marvin.talkback': AppCatalogEntry(
      displayName: 'TalkBack 无障碍朗读',
      category: '无障碍辅助',
      level: RemovalLevel.recommended,
      description: '面向视障人士的屏幕语音朗读工具，不需要屏幕朗读时可安全冻结（防止误触开启）。',
    ),
    'com.google.android.tts': AppCatalogEntry(
      displayName: '系统文字转语音引擎',
      category: '语音组件',
      level: RemovalLevel.recommended,
      description: '用于朗读界面文字的 TTS 语音合成引擎，不用语音播报或 TalkBack 时可安全冻结。',
    ),
    'com.android.dreams.basic': AppCatalogEntry(
      displayName: '基础屏保程序',
      category: '屏保美化',
      level: RemovalLevel.recommended,
      description: '系统自带的基础颜色/时钟屏保，不用屏保可安全冻结。',
    ),
    'com.google.android.apps.tv.dreamx': AppCatalogEntry(
      displayName: 'Android TV 环境屏保',
      category: '屏保美化',
      level: RemovalLevel.recommended,
      description: '待机时的轮播壁纸屏保组件，会联网拉取图片并占内存，不需要可安全冻结。',
    ),
    'com.android.printspooler': AppCatalogEntry(
      displayName: '系统打印服务',
      category: '办公冗余',
      level: RemovalLevel.recommended,
      description: '用于连接打印机的后台队列服务，电视盒子几乎永远用不到，推荐安全冻结。',
    ),
    'com.android.adservices.api': AppCatalogEntry(
      displayName: 'Android 广告隐私沙盒服务',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '新版 Android 的广告归因与隐私沙盒后台服务，关闭不影响应用使用，推荐冻结。',
    ),
    'com.android.ondevicepersonalization.services': AppCatalogEntry(
      displayName: '端侧个性化推荐服务',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '在本地分析使用习惯以做内容个性化推荐，推荐安全冻结减少后台开销。',
    ),
    'com.android.federatedcompute.services': AppCatalogEntry(
      displayName: '联邦学习计算服务',
      category: '诊断与统计',
      level: RemovalLevel.recommended,
      description: '后台收集特征参与统计分析的服务，与看电视无关，推荐安全冻结。',
    ),
    'com.android.sdksandbox': AppCatalogEntry(
      displayName: '广告 SDK 沙盒运行环境',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '为第三方广告 SDK 提供的隔离沙盒进程，日常使用可安全冻结。',
    ),
    'com.android.healthconnect.controller': AppCatalogEntry(
      displayName: 'Health Connect 健康数据',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '安卓健康与运动数据同步中心，电视盒子完全用不到，推荐安全冻结。',
    ),
    'com.android.health.connect.backuprestore': AppCatalogEntry(
      displayName: '健康数据备份恢复',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: 'Health Connect 配套备份服务，电视盒子无用，推荐安全冻结。',
    ),
    'com.google.android.syncadapters.calendar': AppCatalogEntry(
      displayName: '系统日历同步适配器',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '后台同步云端日历日程，电视盒子用不到，推荐安全冻结。',
    ),
    'com.android.providers.calendar': AppCatalogEntry(
      displayName: '日历存储服务',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '存储系统日历数据，电视盒子一般不用日历，可安全冻结。',
    ),
    'com.android.providers.contacts': AppCatalogEntry(
      displayName: '通讯录存储服务',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '存储联系人信息，电视盒子无需通话发短信，可安全冻结。',
    ),
    'com.android.providers.userdictionary': AppCatalogEntry(
      displayName: '用户自定义词典',
      category: '输入辅助',
      level: RemovalLevel.recommended,
      description: '存储键盘自定义词汇，电视端极少用到，可安全冻结。',
    ),
    'com.android.wallpaperbackup': AppCatalogEntry(
      displayName: '壁纸备份服务',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '备份桌面壁纸到云端，电视盒子用不到，推荐安全冻结。',
    ),
    'com.android.sharedstoragebackup': AppCatalogEntry(
      displayName: '共享存储云备份',
      category: '备份冗余',
      level: RemovalLevel.recommended,
      description: '用于云端整机备份共享存储，日常几乎不用，可安全冻结。',
    ),
    'com.android.backupconfirm': AppCatalogEntry(
      displayName: '备份恢复确认界面',
      category: '备份冗余',
      level: RemovalLevel.recommended,
      description: '传统调试备份确认弹窗，日常无需使用，可安全冻结。',
    ),
    'com.android.localtransport': AppCatalogEntry(
      displayName: '本地备份传输服务',
      category: '备份冗余',
      level: RemovalLevel.recommended,
      description: '系统调试用的本地备份通道，日常可安全冻结。',
    ),
    'com.android.managedprovisioning': AppCatalogEntry(
      displayName: '企业工作资料配置',
      category: '企业管理',
      level: RemovalLevel.recommended,
      description: '用于公司设备管控（MDM / Work Profile），家用电视盒子完全用不到，推荐安全冻结。',
    ),
    'com.android.devicelockcontroller': AppCatalogEntry(
      displayName: '设备锁控制器',
      category: '企业管理',
      level: RemovalLevel.recommended,
      description: '面向运营商合约机管控的系统服务，家用盒子可安全冻结。',
    ),
    'com.android.hotspot2.osulogin': AppCatalogEntry(
      displayName: 'Passpoint 公共热点认证',
      category: '网络冗余',
      level: RemovalLevel.recommended,
      description: '用于公共场所 Passpoint 2.0 热点自动认证，家庭 Wi-Fi 用不到，可安全冻结。',
    ),
    'com.android.nearby.halfsheet': AppCatalogEntry(
      displayName: '附近设备快速配对弹窗',
      category: '辅助弹窗',
      level: RemovalLevel.recommended,
      description: '附近蓝牙设备快速配对半屏弹窗，不需要快速弹窗配对时可安全冻结。',
    ),
    'com.google.android.onetimeinitializer': AppCatalogEntry(
      displayName: '首次开机初始化程序',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '仅首次开机激活向导时运行一次，激活后可安全冻结。',
    ),
    'com.google.android.tungsten.setupwraith': AppCatalogEntry(
      displayName: '系统开机激活向导',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '出厂首次开机引导设置程序，已完成开机设置后可安全冻结。',
    ),
    'com.google.android.partnersetup': AppCatalogEntry(
      displayName: '厂商合作初始化配置',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '辅助厂商出厂预装配置，激活完成后一般可安全冻结。',
    ),
    'com.sdt.producttest': AppCatalogEntry(
      displayName: '工厂产测工具',
      category: '出厂测试',
      level: RemovalLevel.recommended,
      description: '电视盒子出厂流水线硬件检测工具，日常完全用不到，推荐安全冻结。',
    ),
    'com.sdt.demo.control': AppCatalogEntry(
      displayName: '卖场演示模式控制',
      category: '出厂测试',
      level: RemovalLevel.recommended,
      description: '线下门店展示机循环播放演示用的控制服务，家用可安全冻结。',
    ),
    'com.oem.qa': AppCatalogEntry(
      displayName: 'OEM 质检测试组件',
      category: '出厂测试',
      level: RemovalLevel.recommended,
      description: '厂商出厂质量检测残留工具，家用可安全冻结。',
    ),
    'com.android.cts.ctsshim': AppCatalogEntry(
      displayName: 'CTS 测试垫片',
      category: '系统测试',
      level: RemovalLevel.recommended,
      description: '出厂兼容性测试占位包，日常无用，推荐安全冻结。',
    ),
    'com.android.cts.priv.ctsshim': AppCatalogEntry(
      displayName: 'CTS 特权测试垫片',
      category: '系统测试',
      level: RemovalLevel.recommended,
      description: '出厂兼容性测试占位包，日常无用，推荐安全冻结。',
    ),
    'com.android.htmlviewer': AppCatalogEntry(
      displayName: '系统简易 HTML 查看器',
      category: '工具冗余',
      level: RemovalLevel.recommended,
      description: '仅用于打开本地离线 HTML 许可声明页面，可安全冻结。',
    ),
    'com.android.settings.intelligence': AppCatalogEntry(
      displayName: '设置智能建议',
      category: '辅助推荐',
      level: RemovalLevel.recommended,
      description: '在系统设置顶部推送建议卡片，关闭可让设置更清爽并省内存。',
    ),
    'android.autoinstalls.config.RTKSTBAndroid.device': AppCatalogEntry(
      displayName: '出厂自动装包配置',
      category: '预装推广',
      level: RemovalLevel.recommended,
      description: '控制出厂首次联网自动装包的配置文件，推荐安全冻结。',
    ),
    // Common domestic TV bloatware
    'com.mitv.tvhome.ad': AppCatalogEntry(
      displayName: '电视桌面广告服务',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '电视开机与桌面推广广告组件，强烈推荐冻结。',
    ),
    'com.xiaomi.mitv.advertise': AppCatalogEntry(
      displayName: '电视广告插件',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '电视广告拉取与展示服务，推荐安全冻结。',
    ),
    'com.xiaomi.mitv.shop': AppCatalogEntry(
      displayName: '内置购物商城',
      category: '预装推广',
      level: RemovalLevel.recommended,
      description: '电视内置购物商城，不用可安全冻结。',
    ),
    'com.xiaomi.mibox.gamecenter': AppCatalogEntry(
      displayName: '内置游戏中心',
      category: '预装推广',
      level: RemovalLevel.recommended,
      description: '预装游戏推广商店，不玩内置游戏可安全冻结。',
    ),
    'com.xiaomi.analytics': AppCatalogEntry(
      displayName: '数据分析统计服务',
      category: '广告与统计',
      level: RemovalLevel.recommended,
      description: '后台行为统计与数据上报服务，推荐安全冻结。',
    ),

    // ==================== 进阶可选 (Advanced) ====================
    'com.sdt.ota': AppCatalogEntry(
      displayName: '系统在线更新 (OTA)',
      category: '系统更新',
      level: RemovalLevel.advanced,
      description: '检测并推送电视盒子固件更新；如果你想固定当前稳定版本、屏蔽弹窗提醒升级，可冻结此项。',
    ),
    'com.google.android.tv.remote.service': AppCatalogEntry(
      displayName: '系统远程虚拟遥控服务',
      category: '遥控服务',
      level: RemovalLevel.advanced,
      description: '系统内置手机虚拟遥控伴侣服务；如果你已改用 LocalTransfer 盒子助手遥控，可按需冻结。',
    ),
    'com.android.captiveportallogin': AppCatalogEntry(
      displayName: 'Wi-Fi 认证页登录器',
      category: '网络工具',
      level: RemovalLevel.advanced,
      description: '连接酒店/公共需要网页认证的 Wi-Fi 时弹出的登录页，家用路由器一般用不到，可按需冻结。',
    ),
    'com.android.vending': AppCatalogEntry(
      displayName: '系统内置应用商店',
      category: '应用商店',
      level: RemovalLevel.advanced,
      description: '系统自带应用商店，占用一定后台内存；如果日常全程靠本地传包安装软件，可按需冻结（若部分应用校验依赖它，随时恢复即可）。',
    ),
    'com.google.android.tv.dfuservice': AppCatalogEntry(
      displayName: '遥控器固件升级服务 (DFU)',
      category: '外设维护',
      level: RemovalLevel.advanced,
      description: '用于给蓝牙遥控器推送固件更新，平时不升级遥控器可按需冻结。',
    ),
    'com.android.companiondevicemanager': AppCatalogEntry(
      displayName: '伴侣设备配对管理',
      category: '蓝牙与配对',
      level: RemovalLevel.advanced,
      description: '管理部分蓝牙外设的快捷配对授权，如果外设都已配好可按需冻结。',
    ),
    'com.android.dynsystem': AppCatalogEntry(
      displayName: '动态系统更新 (DSU)',
      category: '开发者功能',
      level: RemovalLevel.advanced,
      description: '面向开发者临时刷入测试镜像，普通用户用不到，可按需冻结。',
    ),

    // ==================== 谨慎操作 (Expert) ====================
    'com.dolby.android.audio.service': AppCatalogEntry(
      displayName: 'Dolby 杜比音效服务',
      category: '音频解码',
      level: RemovalLevel.expert,
      description: '负责杜比全景声 / 杜比数字音频解码与透传，看高清电影必须保留，冻结会失去杜比音效。',
    ),
    'com.sdt.globalkey': AppCatalogEntry(
      displayName: '遥控器全局快捷键服务',
      category: '遥控硬件',
      level: RemovalLevel.expert,
      description: '监听实体遥控器上的自定义快捷键，冻结后快捷键将失效。',
    ),
    'com.sdt.mecoolrcupair': AppCatalogEntry(
      displayName: '蓝牙遥控器配对程序',
      category: '遥控硬件',
      level: RemovalLevel.expert,
      description: '负责原装蓝牙遥控器断连后重新配对，强烈建议保留以防遥控器失联。',
    ),
    'com.sdt.frontpanelledsservice': AppCatalogEntry(
      displayName: '机身前面板 LED 指示灯',
      category: '硬件控制',
      level: RemovalLevel.expert,
      description: '控制盒子机身电源/网络指示灯显示，几乎不占资源，建议保留。',
    ),
    'com.android.vpndialogs': AppCatalogEntry(
      displayName: '虚拟网络授权弹窗',
      category: '网络核心',
      level: RemovalLevel.expert,
      description: '系统虚拟网络接口授权组件，需要建立虚拟网卡的网络应用会调用此确认框，建议保留。',
    ),
    'com.android.proxyhandler': AppCatalogEntry(
      displayName: '系统网络转发处理服务',
      category: '网络核心',
      level: RemovalLevel.expert,
      description: '负责 Wi-Fi 高级网络设置中的 HTTP 转发与规则处理，建议保留。',
    ),
    'com.android.pacprocessor': AppCatalogEntry(
      displayName: 'PAC 自动配置脚本引擎',
      category: '网络核心',
      level: RemovalLevel.expert,
      description: '解析局域网或企业网络自动配置脚本（PAC），用于高级网络配置，建议保留。',
    ),
    'com.android.providers.downloads': AppCatalogEntry(
      displayName: '系统下载管理器',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: '浏览器与多数 App 下载文件依赖的系统服务，冻结会导致无法下载文件或更新应用。',
    ),
    'com.android.providers.media': AppCatalogEntry(
      displayName: '媒体存储索引服务',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: '扫描 U 盘与本地视频/图片/音频文件索引，冻结会导致播放器和文件管理器看不到媒体文件。',
    ),
    'com.android.providers.media.module': AppCatalogEntry(
      displayName: '媒体存储核心模块',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: 'Android 分区存储与媒体权限核心模块，冻结会导致 App 无法读写外部存储。',
    ),
    'com.android.externalstorage': AppCatalogEntry(
      displayName: '外部存储与 U 盘挂载服务',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: '负责识别 U 盘、移动硬盘和系统文件选择器，冻结后将无法读取 U 盘或选择文件。',
    ),
    'com.android.bluetooth': AppCatalogEntry(
      displayName: '系统蓝牙服务',
      category: '硬件核心',
      level: RemovalLevel.expert,
      description: '蓝牙遥控器、蓝牙直传、蓝牙音箱与手柄全部依赖此服务！冻结会导致蓝牙和遥控器彻底失灵！',
    ),
    'com.android.location.fused': AppCatalogEntry(
      displayName: '融合定位服务',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: '提供基础网络定位接口，个别天气或多媒体应用会读取地区信息。',
    ),
    'com.google.android.tv.axel': AppCatalogEntry(
      displayName: '红外/HDMI-CEC 设备控制',
      category: '硬件控制',
      level: RemovalLevel.expert,
      description: '控制电视机音量、开关机联动（CEC / 红外学习），冻结后遥控器无法联动控制电视音量。',
    ),
    'com.sdt.customization': AppCatalogEntry(
      displayName: '盒端厂商系统定制服务',
      category: '厂商核心',
      level: RemovalLevel.expert,
      description: '负责盒子显示参数、遥控按键或系统偏好定制，不建议随意冻结。',
    ),
    'com.sdt.deviceinfo': AppCatalogEntry(
      displayName: '设备硬件信息服务',
      category: '厂商核心',
      level: RemovalLevel.expert,
      description: '向系统设置提供序列号、固件版本等硬件信息。',
    ),
    'com.oemservice': AppCatalogEntry(
      displayName: 'OEM 底层硬件服务',
      category: '厂商核心',
      level: RemovalLevel.expert,
      description: '厂商底层硬件桥接守护服务，冻结可能导致按键、画质或系统异常。',
    ),

    // ==================== 不建议动 (Unsafe) ====================
    'android': AppCatalogEntry(
      displayName: 'Android 系统核心框架',
      category: '系统内核',
      level: RemovalLevel.unsafe,
      description: '操作系统最核心框架，绝对禁止冻结或修改。',
    ),
    'com.android.systemui': AppCatalogEntry(
      displayName: 'Android 系统界面 (SystemUI)',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '负责音量条、通知弹窗、权限框与锁屏界面，冻结会立刻导致黑屏或无限重启！',
    ),
    'com.android.tv.settings': AppCatalogEntry(
      displayName: 'Android TV 系统设置',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '系统设置主程序（Wi-Fi、蓝牙、开发者选项、画面声音全在里面），绝对不要冻结！',
    ),
    'com.android.shell': AppCatalogEntry(
      displayName: 'ADB Shell 系统调试核心',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '所有 ADB 连接、装包与远程管理依赖的底层外壳，冻结后 ADB 将彻底断连且无法恢复！',
    ),
    'com.android.packageinstaller': AppCatalogEntry(
      displayName: '系统应用安装器',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '负责安装和卸载 APK 软件，冻结后无法安装任何新软件。',
    ),
    'com.google.android.permissioncontroller': AppCatalogEntry(
      displayName: '系统权限控制器',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '管理所有 App 的存储、安装、定位等运行时权限，冻结会导致系统崩溃或软件全部无权限闪退！',
    ),
    'com.android.providers.settings': AppCatalogEntry(
      displayName: '系统设置数据库',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '存储所有系统开关、Wi-Fi、NTP 与开发者选项参数，冻结会导致无法开机！',
    ),
    'com.android.networkstack': AppCatalogEntry(
      displayName: 'Android 网络协议栈',
      category: '网络核心',
      level: RemovalLevel.unsafe,
      description: '负责 Wi-Fi / 有线网络 DHCP 分配与联网状态管理，冻结会直接断网且无法通过局域网恢复！',
    ),
    'com.android.networkstack.tethering': AppCatalogEntry(
      displayName: '网络共享与连接组件',
      category: '网络核心',
      level: RemovalLevel.unsafe,
      description: '与系统网络栈强绑定，冻结会导致网络模块异常。',
    ),
    'com.android.keychain': AppCatalogEntry(
      displayName: '系统密钥链',
      category: '安全核心',
      level: RemovalLevel.unsafe,
      description: '管理 HTTPS 证书与系统加密凭据，冻结会导致所有联网软件 SSL 报错。',
    ),
    'com.android.certinstaller': AppCatalogEntry(
      displayName: '证书安装程序',
      category: '安全核心',
      level: RemovalLevel.unsafe,
      description: '系统安全证书校验组件，不建议冻结。',
    ),
    'com.android.inputdevices': AppCatalogEntry(
      displayName: '输入设备驱动配置',
      category: '硬件核心',
      level: RemovalLevel.unsafe,
      description: '遥控器、键盘、鼠标的按键映射驱动，冻结后遥控器将无法操作！',
    ),
    'com.android.intentresolver': AppCatalogEntry(
      displayName: '系统应用选择弹窗',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '负责打开文件/链接时弹出“选择打开方式”，冻结会导致系统分享和跳转崩溃。',
    ),
    'com.android.se': AppCatalogEntry(
      displayName: '安全元件服务 (SecureElement)',
      category: '安全核心',
      level: RemovalLevel.unsafe,
      description: '系统底层硬件加密接口，不建议冻结。',
    ),
    'com.google.android.ext.services': AppCatalogEntry(
      displayName: 'Android 扩展核心服务',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '系统主线更新的核心扩展服务，冻结易引起系统不稳定。',
    ),
    'com.google.android.ext.shared': AppCatalogEntry(
      displayName: 'Android 扩展共享库',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '系统级公共共享依赖库，冻结会导致多组件报错。',
    ),
    'com.google.android.modulemetadata': AppCatalogEntry(
      displayName: '系统主线模块元数据',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '记录系统主线模块版本信息，绝对不要冻结。',
    ),
    'com.android.rkpdapp': AppCatalogEntry(
      displayName: '远程密钥配置服务 (RKPD)',
      category: '安全核心',
      level: RemovalLevel.unsafe,
      description: '硬件密钥认证基础服务，冻结可能影响高清视频播放。',
    ),

    // ==================== 常见第三方电视应用说明 ====================
    'com.localtransfer.local_transfer': AppCatalogEntry(
      displayName: 'LocalTransfer 局域网传输',
      category: '文件传输',
      level: RemovalLevel.unlisted,
      description: '本软件客户端，用于局域网及蓝牙收发文件、APK 与文本/链接。',
    ),
    'org.localsend.localsend_app': AppCatalogEntry(
      displayName: 'LocalSend',
      category: '文件传输',
      level: RemovalLevel.unlisted,
      description: '开源局域网文件互传工具。',
    ),
    'com.android.adbkeyboard': AppCatalogEntry(
      displayName: 'ADBKeyBoard 输入法',
      category: '输入工具',
      level: RemovalLevel.unlisted,
      description: 'LocalTransfer 盒子助手内置的 18KB 开源输入法，用于手机向电视输入框发送中文和长文本（不联网、无广告）。',
    ),
    'org.xbmc.kodi': AppCatalogEntry(
      displayName: 'Kodi 媒体中心',
      category: '本地/局域网播放',
      level: RemovalLevel.unlisted,
      description: '开源本地与局域网 NAS 高清影音播放器。',
    ),
    'com.lonelycatgames.Xplore': AppCatalogEntry(
      displayName: 'X-plore 文件管理器',
      category: '文件管理',
      level: RemovalLevel.unlisted,
      description: '电视端双栏文件管理器，支持局域网共享与安装包管理。',
    ),
    'com.alphainventor.filemanager': AppCatalogEntry(
      displayName: 'File Manager+ 文件管理',
      category: '文件管理',
      level: RemovalLevel.unlisted,
      description: '简洁易用的安卓电视文件管理器。',
    ),
    'com.esaba.downloader': AppCatalogEntry(
      displayName: 'Downloader 下载器',
      category: '下载工具',
      level: RemovalLevel.unlisted,
      description: '电视端常用文件下载工具。',
    ),
    'eu.chainfire.tv.sideloadlauncher': AppCatalogEntry(
      displayName: 'Sideload Launcher',
      category: '应用启动器',
      level: RemovalLevel.unlisted,
      description: '在 Android TV 桌面上显示第三方应用图标。',
    ),
    'com.android.chrome': AppCatalogEntry(
      displayName: 'Chrome 浏览器',
      category: '浏览器',
      level: RemovalLevel.unlisted,
      description: '网页浏览器客户端。',
    ),
    'com.tcl.browser': AppCatalogEntry(
      displayName: 'BrowseHere 电视浏览器',
      category: '浏览器',
      level: RemovalLevel.unlisted,
      description: '专为电视遥控器优化的网页浏览器。',
    ),
    'com.limelight': AppCatalogEntry(
      displayName: 'Moonlight 局域网串流',
      category: '局域网串流',
      level: RemovalLevel.unlisted,
      description: '开源低延迟局域网 PC 游戏串流客户端。',
    ),
    'ar.tvplayer.tv': AppCatalogEntry(
      displayName: '电视直播播放器',
      category: '多媒体播放',
      level: RemovalLevel.unlisted,
      description: '安卓电视端网络流媒体播放器。',
    ),
  };
}
