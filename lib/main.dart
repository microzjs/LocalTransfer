import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'services/app_controller.dart';
import 'ui/screens/home_shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final controller = AppController();

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(1060, 720),
      minimumSize: Size(760, 560),
      center: true,
      title: 'LocalTransfer - 局域网文件与文本传输',
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
      await windowManager.setPreventClose(true);
    });
  }

  runApp(LocalTransferApp(controller: controller, initialCliArgs: args));
}

class LocalTransferApp extends StatefulWidget {
  final AppController controller;
  final List<String> initialCliArgs;

  const LocalTransferApp({
    super.key,
    required this.controller,
    required this.initialCliArgs,
  });

  @override
  State<LocalTransferApp> createState() => _LocalTransferAppState();
}

class _LocalTransferAppState extends State<LocalTransferApp>
    with WindowListener, TrayListener {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onStateChanged);
    widget.controller.init(initialCliPaths: widget.initialCliArgs);

    if (Platform.isWindows) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      _initWindowsTray();
    }
  }

  Future<void> _initWindowsTray() async {
    try {
      await trayManager.setIcon('assets/app_icon.ico');
      await trayManager.setToolTip('LocalTransfer - 局域网传输');
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: '显示主窗口'),
            MenuItem.separator(),
            MenuItem(key: 'exit', label: '退出 LocalTransfer'),
          ],
        ),
      );
    } catch (_) {}
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void onWindowClose() async {
    if (Platform.isWindows && widget.controller.settings.minimizeToTray) {
      await windowManager.hide();
    } else {
      await _exitApp();
    }
  }

  @override
  void onTrayIconMouseDown() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() async {
    await trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show') {
      await windowManager.show();
      await windowManager.focus();
    } else if (menuItem.key == 'exit') {
      await _exitApp();
    }
  }

  Future<void> _exitApp() async {
    widget.controller.dispose();
    if (Platform.isWindows) {
      await trayManager.destroy();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
    exit(0);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStateChanged);
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTv =
        widget.controller.isInitialized && widget.controller.settings.isTvMode;

    return MaterialApp(
      title: 'LocalTransfer',
      debugShowCheckedModeBanner: false,
      theme: isTv ? AppThemes.darkTheme(isTv: true) : AppThemes.lightTheme(),
      darkTheme: AppThemes.darkTheme(isTv: isTv),
      themeMode: isTv ? ThemeMode.dark : ThemeMode.system,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final clamped = mq.textScaler.clamp(
          minScaleFactor: 0.85,
          maxScaleFactor: isTv ? 1.0 : 1.08,
        );
        return MediaQuery(
          data: mq.copyWith(textScaler: clamped),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: HomeShell(controller: widget.controller),
    );
  }
}
