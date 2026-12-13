import 'package:flutter/material.dart';

/// Canta / UAD-ng style debloat recommendation tiers
enum RemovalLevel {
  recommended, // 推荐精简：安全可冻结/卸载，无系统副作用
  advanced, // 进阶：按需精简，关闭后仅少量对应功能不可用
  expert, // 谨慎：专家级，误冻可能影响登录/输入法/部分系统服务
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
        return const Color(0xFF10B981); // Emerald green
      case RemovalLevel.advanced:
        return const Color(0xFFF59E0B); // Amber
      case RemovalLevel.expert:
        return const Color(0xFFF97316); // Orange
      case RemovalLevel.unsafe:
        return const Color(0xFFEF4444); // Red
      case RemovalLevel.unlisted:
        return const Color(0xFF64748B); // Slate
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

/// Curated offline Canta / UAD-ng style Chinese database for Android TV, Google TV,
/// AOSP, Realtek/Amlogic/Xiaomi/TCL/Hisense TV boxes, and common TV apps.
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
        displayName: 'Android 兼容性测试垫片 (CTS)',
        category: '系统测试',
        level: RemovalLevel.recommended,
        description: '谷歌出厂兼容性测试（CTS）遗留组件，日常使用完全不需要，可安全冻结。',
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
        description: '电视盒主控芯片（Realtek / Amlogic / Rockchip）配套底层服务，涉及画质、投屏或系统接口，非必要不建议冻结。',
      );
    }

    if (lower.startsWith('com.sdt.')) {
      return const AppCatalogEntry(
        displayName: '盒端厂商定制服务',
        category: '厂商定制',
        level: RemovalLevel.expert,
        description: '电视盒 OEM 厂商定制组件（按键映射、指示灯、系统定制等），请确认具体用途后再决定是否冻结。',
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
    'com.amazon.amazonvideo.livingroom': AppCatalogEntry(
      displayName: 'Amazon Prime Video',
      category: '预装流媒体',
      level: RemovalLevel.recommended,
      description: '亚马逊 Prime Video 预装客户端，不开通亚马逊会员的话可安全冻结释放后台内存。',
    ),
    'com.google.android.play.games': AppCatalogEntry(
      displayName: 'Google Play 游戏',
      category: '谷歌冗余',
      level: RemovalLevel.recommended,
      description: '谷歌游戏成就与云存档服务，电视盒不玩 Play 商店游戏时完全用不到，可安全冻结。',
    ),
    'com.google.android.youtube.tvmusic': AppCatalogEntry(
      displayName: 'YouTube Music TV',
      category: '预装流媒体',
      level: RemovalLevel.recommended,
      description: 'YouTube 音乐电视端，平时不用它听歌可安全冻结。',
    ),
    'com.google.android.feedback': AppCatalogEntry(
      displayName: 'Google 问题反馈组件',
      category: '诊断与统计',
      level: RemovalLevel.recommended,
      description: '向 Google 发送崩溃报告与用户反馈，日常无用且占后台，推荐安全冻结。',
    ),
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
      displayName: 'Google 文字转语音引擎',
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
      displayName: 'Google TV 环境屏保',
      category: '屏保美化',
      level: RemovalLevel.recommended,
      description: 'Google TV 待机时的轮播壁纸屏保（Ambient Mode），会联网拉取图片并占内存，不需要可安全冻结。',
    ),
    'com.android.printspooler': AppCatalogEntry(
      displayName: '系统打印服务',
      category: '办公冗余',
      level: RemovalLevel.recommended,
      description: '用于连接打印机的后台队列服务，电视盒几乎永远用不到，推荐安全冻结。',
    ),
    'com.android.adservices.api': AppCatalogEntry(
      displayName: 'Android 广告隐私沙盒服务',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: 'Android 14 新增的广告归因与隐私沙盒后台服务，关闭不影响应用使用，推荐冻结。',
    ),
    'com.android.ondevicepersonalization.services': AppCatalogEntry(
      displayName: '端侧个性化推荐服务',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: '在本地分析使用习惯以做广告/内容个性化推荐，推荐安全冻结减少后台开销。',
    ),
    'com.android.federatedcompute.services': AppCatalogEntry(
      displayName: '联邦学习计算服务',
      category: '诊断与统计',
      level: RemovalLevel.recommended,
      description: '后台收集特征参与联邦学习统计的服务，与看电视无关，推荐安全冻结。',
    ),
    'com.android.sdksandbox': AppCatalogEntry(
      displayName: '广告 SDK 沙盒运行环境',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: 'Android 14 为第三方广告 SDK 提供的隔离沙盒进程，日常使用可安全冻结。',
    ),
    'com.android.healthconnect.controller': AppCatalogEntry(
      displayName: 'Health Connect 健康数据',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '安卓健康与运动数据同步中心，电视盒完全用不到，推荐安全冻结。',
    ),
    'com.android.health.connect.backuprestore': AppCatalogEntry(
      displayName: '健康数据备份恢复',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: 'Health Connect 配套备份服务，电视盒无用，推荐安全冻结。',
    ),
    'com.google.android.syncadapters.calendar': AppCatalogEntry(
      displayName: 'Google 日历同步适配器',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '后台同步谷歌日历日程，电视盒用不到，推荐安全冻结。',
    ),
    'com.android.providers.calendar': AppCatalogEntry(
      displayName: '日历存储服务',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '存储系统日历数据，电视盒一般不用日历，可安全冻结。',
    ),
    'com.android.providers.contacts': AppCatalogEntry(
      displayName: '通讯录存储服务',
      category: '手机遗留',
      level: RemovalLevel.recommended,
      description: '存储手机联系人信息，电视盒无需打电话发短信，可安全冻结。',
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
      description: '备份桌面壁纸到谷歌云端，电视盒用不到，推荐安全冻结。',
    ),
    'com.android.sharedstoragebackup': AppCatalogEntry(
      displayName: '共享存储云备份',
      category: '备份冗余',
      level: RemovalLevel.recommended,
      description: '用于谷歌云端整机备份共享存储，国内几乎不用，可安全冻结。',
    ),
    'com.android.backupconfirm': AppCatalogEntry(
      displayName: '备份恢复确认界面',
      category: '备份冗余',
      level: RemovalLevel.recommended,
      description: '传统 ADB 备份确认弹窗，日常无需使用，可安全冻结。',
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
      description: '用于公司设备管控（MDM / Work Profile），家用电视盒完全用不到，推荐安全冻结。',
    ),
    'com.android.devicelockcontroller': AppCatalogEntry(
      displayName: '分期设备锁控制器',
      category: '企业管理',
      level: RemovalLevel.recommended,
      description: '面向运营商合约机/金融分期锁机的系统服务，家用盒子可安全冻结。',
    ),
    'com.android.hotspot2.osulogin': AppCatalogEntry(
      displayName: 'Passpoint 公共热点登录',
      category: '网络冗余',
      level: RemovalLevel.recommended,
      description: '用于公共场所 Passpoint 2.0 热点自动认证，家庭 Wi-Fi 用不到，可安全冻结。',
    ),
    'com.android.nearby.halfsheet': AppCatalogEntry(
      displayName: '快速配对弹窗 (Fast Pair)',
      category: '辅助弹窗',
      level: RemovalLevel.recommended,
      description: 'Google 附近设备快速配对半屏弹窗，不用谷歌 Fast Pair 耳机时可安全冻结。',
    ),
    'com.google.android.onetimeinitializer': AppCatalogEntry(
      displayName: '首次开机初始化程序',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '仅首次开机激活谷歌向导时运行一次，激活后可安全冻结。',
    ),
    'com.google.android.tungsten.setupwraith': AppCatalogEntry(
      displayName: 'Google TV 开机激活向导',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '出厂首次开机引导登录谷歌账号的程序，已完成开机设置后可安全冻结。',
    ),
    'com.google.android.partnersetup': AppCatalogEntry(
      displayName: 'Google 合作伙伴初始化',
      category: '开机残留',
      level: RemovalLevel.recommended,
      description: '辅助厂商预装配置谷歌服务，激活完成后一般可安全冻结。',
    ),
    'com.sdt.producttest': AppCatalogEntry(
      displayName: '工厂产测工具',
      category: '出厂测试',
      level: RemovalLevel.recommended,
      description: '电视盒出厂流水线硬件检测工具，消费者日常完全用不到，推荐安全冻结。',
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
      description: '控制出厂首次联网自动静默安装推广 App 的配置文件，推荐安全冻结。',
    ),
    // Common domestic TV bloatware (MiTV / Dangbei / TCL / Hisense)
    'com.mitv.tvhome.ad': AppCatalogEntry(
      displayName: '小米电视广告服务',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: '小米电视开机与桌面推广广告组件，强烈推荐冻结。',
    ),
    'com.xiaomi.mitv.advertise': AppCatalogEntry(
      displayName: '小米电视广告插件',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: '小米电视广告拉取与展示服务，推荐安全冻结。',
    ),
    'com.xiaomi.mitv.shop': AppCatalogEntry(
      displayName: '小米电视商城',
      category: '预装推广',
      level: RemovalLevel.recommended,
      description: '电视内置购物商城，不用可安全冻结。',
    ),
    'com.xiaomi.mibox.gamecenter': AppCatalogEntry(
      displayName: '小米游戏中心',
      category: '预装推广',
      level: RemovalLevel.recommended,
      description: '预装游戏推广商店，不玩内置游戏可安全冻结。',
    ),
    'com.xiaomi.analytics': AppCatalogEntry(
      displayName: '小米数据分析统计',
      category: '广告与追踪',
      level: RemovalLevel.recommended,
      description: '后台行为统计与广告上报服务，推荐安全冻结。',
    ),

    // ==================== 进阶可选 (Advanced) ====================
    'com.google.android.katniss': AppCatalogEntry(
      displayName: 'Google Assistant 语音搜索',
      category: '谷歌服务',
      level: RemovalLevel.advanced,
      description: '电视端 Google 语音助手，常驻内存较大；如果平时不用遥控器语音键搜片，冻结后可明显降低内存占用。',
    ),
    'com.google.android.apps.mediashell': AppCatalogEntry(
      displayName: 'Chromecast 内置投屏',
      category: '投屏服务',
      level: RemovalLevel.advanced,
      description: 'Google Cast 官方投屏接收端；如果不需要手机 YouTube/Chrome 的 Cast 投屏，可按需冻结。',
    ),
    'com.netflix.ninja': AppCatalogEntry(
      displayName: 'Netflix TV',
      category: '预装流媒体',
      level: RemovalLevel.advanced,
      description: '奈飞正版电视客户端；如果不看 Netflix 可冻结节省空间与后台驻留，需要看时随时恢复。',
    ),
    'com.netflix.tokenmanager': AppCatalogEntry(
      displayName: 'Netflix 授权令牌管理',
      category: '预装流媒体',
      level: RemovalLevel.advanced,
      description: 'Netflix 预装认证辅助组件，不看 Netflix 时可随 Netflix 一并冻结。',
    ),
    'com.google.android.youtube.tv': AppCatalogEntry(
      displayName: 'YouTube TV',
      category: '流媒体',
      level: RemovalLevel.advanced,
      description: '官方 YouTube 电视客户端；如果你改用 SmartTube 等第三方客户端，可将官方版冻结。',
    ),
    'com.sdt.ota': AppCatalogEntry(
      displayName: '系统在线更新 (OTA)',
      category: '系统更新',
      level: RemovalLevel.advanced,
      description: '检测并推送电视盒固件更新；如果你想固定当前稳定版本、屏蔽弹窗提醒升级，可冻结此项。',
    ),
    'com.google.android.tv.remote.service': AppCatalogEntry(
      displayName: 'Google TV 手机虚拟遥控服务',
      category: '遥控服务',
      level: RemovalLevel.advanced,
      description: '支持 Google Home App 远程控制盒子的服务；如果你已改用 LocalTransfer 盒子助手遥控，可按需冻结。',
    ),
    'com.android.captiveportallogin': AppCatalogEntry(
      displayName: 'Wi-Fi 认证页登录器',
      category: '网络工具',
      level: RemovalLevel.advanced,
      description: '连接酒店/公共需要网页认证的 Wi-Fi 时弹出的登录页，家用路由器一般用不到，可按需冻结。',
    ),
    'com.android.vending': AppCatalogEntry(
      displayName: 'Google Play 商店',
      category: '谷歌商店',
      level: RemovalLevel.advanced,
      description: '谷歌官方应用商店，占用一定后台内存；如果你全程靠本地传包安装软件，可按需冻结（部分正版 App 校验依赖它，出现异常再恢复即可）。',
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
      description: '面向开发者临时刷入 GSI 镜像测试，普通用户用不到，可按需冻结。',
    ),

    // ==================== 谨慎操作 (Expert) ====================
    'com.google.android.gms': AppCatalogEntry(
      displayName: 'Google Play 服务 (GMS)',
      category: '谷歌核心',
      level: RemovalLevel.expert,
      description: '谷歌全家桶核心框架，YouTube、Netflix、Google 账号登录和部分 DRM 校验都强依赖它；冻结会导致谷歌系应用全部无法使用，请谨慎！',
    ),
    'com.google.android.gsf': AppCatalogEntry(
      displayName: 'Google 服务框架 (GSF)',
      category: '谷歌核心',
      level: RemovalLevel.expert,
      description: '与 GMS 配套的底层认证与推送框架，冻结会导致 Play 商店与谷歌登录异常，请谨慎。',
    ),
    'com.google.android.apps.tv.launcherx': AppCatalogEntry(
      displayName: 'Google TV 默认桌面',
      category: '系统桌面',
      level: RemovalLevel.expert,
      description: '盒子当前的主屏幕 Launcher！只有在你已经装好并设为默认的第三方桌面（如 Projectivy / 当贝桌面）后才可冻结，否则按主页键会黑屏！',
    ),
    'com.google.android.inputmethod.latin': AppCatalogEntry(
      displayName: 'Gboard 谷歌输入法',
      category: '输入法',
      level: RemovalLevel.expert,
      description: '电视盒默认自带输入法；请确保已安装其他可用输入法后再考虑冻结，否则电视无法打字。',
    ),
    'com.google.android.webview': AppCatalogEntry(
      displayName: 'Android System WebView',
      category: '网页内核',
      level: RemovalLevel.expert,
      description: '所有内置网页视图 App（登录页、浏览器、部分视频软件）依赖的渲染内核，冻结会导致大量应用闪退！',
    ),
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
      description: '监听实体遥控器上的自定义快捷键（如 Netflix/YouTube/设置键），冻结后快捷键将失效。',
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
      description: 'Android 11+ 分区存储与媒体权限核心模块，冻结会导致 App 无法读写外部存储。',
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
      description: '蓝牙遥控器、蓝牙音箱与手柄全部依赖此服务！电视盒通常靠蓝牙遥控，冻结会导致遥控器彻底失灵！',
    ),
    'com.android.location.fused': AppCatalogEntry(
      displayName: '融合定位服务',
      category: '系统服务',
      level: RemovalLevel.expert,
      description: '提供基础网络定位接口，个别天气或流媒体应用会读取地区信息。',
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

    // ==================== 不建议动 (Unsafe - 误冻易变砖) ====================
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
      displayName: 'Project Mainline 模块元数据',
      category: '系统核心',
      level: RemovalLevel.unsafe,
      description: '记录 Android 14 主线系统模块版本信息，绝对不要冻结。',
    ),
    'com.android.rkpdapp': AppCatalogEntry(
      displayName: '远程密钥配置服务 (RKPD)',
      category: '安全核心',
      level: RemovalLevel.unsafe,
      description: 'Android 14 DRM 与硬件密钥认证基础服务，冻结可能影响高清流媒体播放。',
    ),

    // ==================== 常见第三方电视应用说明 ====================
    'com.localtransfer.local_transfer': AppCatalogEntry(
      displayName: 'LocalTransfer 局域网传输',
      category: '文件传输',
      level: RemovalLevel.unlisted,
      description: '本软件客户端，用于局域网高速收发文件、APK 与文本/链接。',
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
      description: '强大的开源本地与 NAS 高清影音播放器。',
    ),
    'com.lonelycatgames.Xplore': AppCatalogEntry(
      displayName: 'X-plore 文件管理器',
      category: '文件管理',
      level: RemovalLevel.unlisted,
      description: '电视端非常好用的双栏文件管理器，支持局域网 SMB/WebDAV 与 APK 管理。',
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
      description: '电视端常用的输入短码/网址下载 APK 工具。',
    ),
    'eu.chainfire.tv.sideloadlauncher': AppCatalogEntry(
      displayName: 'Sideload Launcher',
      category: '应用启动器',
      level: RemovalLevel.unlisted,
      description: '在 Android TV 桌面上显示未适配电视版的普通手机 App 图标。',
    ),
    'com.android.chrome': AppCatalogEntry(
      displayName: 'Google Chrome 浏览器',
      category: '浏览器',
      level: RemovalLevel.unlisted,
      description: '谷歌浏览器客户端。',
    ),
    'com.tcl.browser': AppCatalogEntry(
      displayName: 'BrowseHere 电视浏览器',
      category: '浏览器',
      level: RemovalLevel.unlisted,
      description: '专为电视遥控器优化的网页浏览器。',
    ),
    'com.limelight': AppCatalogEntry(
      displayName: 'Moonlight 游戏串流',
      category: '游戏串流',
      level: RemovalLevel.unlisted,
      description: '开源低延迟局域网 PC 游戏串流客户端（配合 Sunshine / NVIDIA GameStream）。',
    ),
    'ar.tvplayer.tv': AppCatalogEntry(
      displayName: 'TiviMate IPTV 播放器',
      category: '电视直播',
      level: RemovalLevel.unlisted,
      description: '安卓电视端口碑极佳的 IPTV 直播源播放器。',
    ),
    'com.overseas.store.appstore': AppCatalogEntry(
      displayName: '海外版应用商店',
      category: '应用商店',
      level: RemovalLevel.unlisted,
      description: '第三方电视应用市场。',
    ),
  };
}
