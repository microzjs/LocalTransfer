import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

import '../../services/app_controller.dart';
import '../widgets/incoming_dialogs.dart';
import '../widgets/tv_focusable.dart';
import 'box_assistant_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import 'web_share_screen.dart';

class HomeShell extends StatefulWidget {
  final AppController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  String? _shownApprovalId;
  String? _shownNoticeId;
  bool _draggingFiles = false;

  static const _tvDestinations = [
    (icon: Icons.download_rounded, label: '接收'),
    (icon: Icons.send_rounded, label: '发送'),
    (icon: Icons.language_rounded, label: '网页互传'),
    (icon: Icons.settings_rounded, label: '设置'),
  ];

  static const _fullDestinations = [
    (icon: Icons.download_rounded, label: '接收'),
    (icon: Icons.send_rounded, label: '发送'),
    (icon: Icons.language_rounded, label: '网页互传'),
    (icon: Icons.tv_rounded, label: '盒子助手'),
    (icon: Icons.settings_rounded, label: '设置'),
  ];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});

    final approval = widget.controller.pendingApproval;
    if (approval != null && _shownApprovalId != approval.sessionId) {
      _shownApprovalId = approval.sessionId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => IncomingApprovalDialog(
            prompt: approval,
            onDecision: (accept, trust) {
              Navigator.of(ctx).pop();
              widget.controller.respondToApproval(
                accept,
                alsoTrustSender: trust,
              );
            },
          ),
        ).whenComplete(() {
          if (_shownApprovalId == approval.sessionId) {
            _shownApprovalId = null;
          }
        });
      });
    }

    final notice = widget.controller.currentNotice;
    if (notice != null && _shownNoticeId != notice.id) {
      _shownNoticeId = notice.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          builder: (ctx) => ReceivedNoticeDialog(
            notice: notice,
            onClose: () {
              Navigator.of(ctx).pop();
              widget.controller.dismissCurrentNotice();
            },
          ),
        ).whenComplete(() {
          if (_shownNoticeId == notice.id) {
            _shownNoticeId = null;
            widget.controller.dismissCurrentNotice();
          }
        });
      });
    }
  }

  Widget _buildBodyPage({required bool isTv}) {
    final idx = widget.controller.currentTabIndex;
    if (isTv) {
      switch (idx) {
        case 0:
          return ReceiveScreen(controller: widget.controller);
        case 1:
          return SendScreen(controller: widget.controller);
        case 2:
          return WebShareScreen(controller: widget.controller);
        case 3:
        default:
          return SettingsScreen(controller: widget.controller);
      }
    }
    switch (idx) {
      case 0:
        return ReceiveScreen(controller: widget.controller);
      case 1:
        return SendScreen(controller: widget.controller);
      case 2:
        return WebShareScreen(controller: widget.controller);
      case 3:
        return BoxAssistantScreen(controller: widget.controller);
      case 4:
      default:
        return SettingsScreen(controller: widget.controller);
    }
  }

  Widget _wrapDropTarget(Widget child) {
    if (!Platform.isWindows) return child;
    return DropTarget(
      onDragEntered: (_) => setState(() => _draggingFiles = true),
      onDragExited: (_) => setState(() => _draggingFiles = false),
      onDragDone: (details) async {
        setState(() => _draggingFiles = false);
        final paths = details.files.map((f) => f.path).toList();
        if (paths.isNotEmpty) {
          await widget.controller.addPathsToSendQueue(paths);
          widget.controller.setTab(1);
        }
      },
      child: Stack(
        children: [
          child,
          if (_draggingFiles)
            Positioned.fill(
              child: Container(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.16),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 28,
                      vertical: 20,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 2.5,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.file_upload_rounded,
                          size: 48,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          '松开鼠标即可添加到发送队列',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.controller.isInitialized) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('正在启动 LocalTransfer 局域网服务...'),
            ],
          ),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final isTv = widget.controller.settings.isTvMode;
    final isWide = width >= 720;
    final destinations = isTv ? _tvDestinations : _fullDestinations;
    final tabIdx = widget.controller.currentTabIndex.clamp(0, destinations.length - 1);
    final cs = Theme.of(context).colorScheme;

    if (isTv) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              Container(
                width: 205,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
                decoration: BoxDecoration(
                  color: const Color(0xFF0E1626),
                  border: Border(
                    right: BorderSide(color: cs.outline.withValues(alpha: 0.2)),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.swap_horiz_rounded,
                            color: cs.primary, size: 30),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'LocalTransfer',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    for (int i = 0; i < destinations.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: TvFocusableCard(
                          autofocus: i == 0,
                          selected: tabIdx == i,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          onTap: () => widget.controller.setTab(i),
                          child: Row(
                            children: [
                              Icon(
                                destinations[i].icon,
                                color: tabIdx == i ? cs.primary : null,
                                size: 22,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                destinations[i].label,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: tabIdx == i
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const Spacer(),
                    Text(
                      widget.controller.primaryIp,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Text(
                      '纯局域网直传',
                      style: TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                  ],
                ),
              ),
              Expanded(child: _buildBodyPage(isTv: true)),
            ],
          ),
        ),
      );
    }

    if (isWide) {
      return _wrapDropTarget(
        Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                NavigationRail(
                  selectedIndex: tabIdx,
                  extended: width >= 1020,
                  onDestinationSelected: widget.controller.setTab,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.swap_horiz_rounded,
                            color: cs.primary, size: 28),
                        if (width >= 1020) ...[
                          const SizedBox(width: 8),
                          const Text(
                            'LocalTransfer',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  destinations: destinations
                      .map(
                        (d) => NavigationRailDestination(
                          icon: Icon(d.icon),
                          label: Text(d.label),
                        ),
                      )
                      .toList(),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: _buildBodyPage(isTv: false)),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(Icons.swap_horiz_rounded, color: cs.primary),
            const SizedBox(width: 8),
            const Text(
              'LocalTransfer',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
      body: _buildBodyPage(isTv: false),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabIdx,
        onDestinationSelected: widget.controller.setTab,
        destinations: destinations
            .map(
              (d) => NavigationDestination(
                icon: Icon(d.icon),
                label: d.label,
              ),
            )
            .toList(),
      ),
    );
  }
}
