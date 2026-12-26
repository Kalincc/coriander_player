import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:window_manager/window_manager.dart';

class TitleBar extends StatelessWidget {
  const TitleBar({super.key, required this.search, this.onToggleNavigation});

  final Widget search;
  final VoidCallback? onToggleNavigation;

  @override
  Widget build(BuildContext context) {
    return ResponsiveBuilder(builder: (context, type) {
      final small = type == ScreenType.small;
      final large = type == ScreenType.large;
      final centered = MediaQuery.sizeOf(context).width >= 760;
      return SizedBox(
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const Positioned.fill(
                child: DragToMoveArea(child: SizedBox.expand())),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  if (small || onToggleNavigation != null)
                    IconButton(
                      tooltip: '打开导航栏',
                      onPressed: small
                          ? Scaffold.of(context).openDrawer
                          : onToggleNavigation,
                      icon: const Icon(Symbols.side_navigation),
                    ),
                  const NavBackBtn(),
                  if (large)
                    DragToMoveArea(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Image.asset('app_icon.ico', width: 24, height: 24),
                            const SizedBox(width: 8),
                            const Text('Coriander Player',
                                style: TextStyle(fontSize: 16)),
                          ],
                        ),
                      ),
                    ),
                  if (centered)
                    const Spacer()
                  else
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12, right: 32),
                        child: search,
                      ),
                    ),
                  const WindowControlls(),
                ],
              ),
            ),
            if (centered)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: large ? 300 : 232),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: search,
                ),
              ),
          ],
        ),
      );
    });
  }
}

class NavBackBtn extends StatelessWidget {
  const NavBackBtn({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: "返回",
      onPressed: () {
        if (context.canPop()) {
          context.pop();
        }
      },
      icon: const Icon(Symbols.navigate_before),
    );
  }
}

class WindowControlls extends StatefulWidget {
  const WindowControlls({super.key, this.onFullscreenChanged});
  final ValueChanged<bool>? onFullscreenChanged;

  @override
  State<WindowControlls> createState() => _WindowControllsState();
}

class _WindowControllsState extends State<WindowControlls> with WindowListener {
  bool _isFullScreen = false;
  bool _isMaximized = false;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _updateWindowStates();
  }

  Future<void> _updateWindowStates() async {
    final isFullScreen = await windowManager.isFullScreen();
    final isMaximized = await windowManager.isMaximized();
    if (mounted) {
      setState(() {
        _isFullScreen = isFullScreen;
        _isMaximized = isMaximized;
        _isProcessing = false;
      });
      widget.onFullscreenChanged?.call(isFullScreen);
    }
  }

  Future<void> _toggleFullScreen() async {
    if (_isProcessing) return;

    setState(() {
      _isProcessing = true;
    });

    try {
      await windowManager.setFullScreen(!_isFullScreen);
    } catch (e) {
      rethrow;
    } finally {
      // 无论成功还是失败，最终都重置处理状态
      // 调用_updateWindowStates()确保状态同步，即使监听器没有触发
      if (mounted) {
        await _updateWindowStates();
      }
    }
  }

  Future<void> _toggleMaximized() async {
    if (_isProcessing) return;

    setState(() {
      _isProcessing = true;
    });

    try {
      if (_isMaximized) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (e) {
      rethrow;
    } finally {
      // 无论成功还是失败，最终都重置处理状态
      // 调用_updateWindowStates()确保状态同步，即使监听器没有触发
      if (mounted) {
        await _updateWindowStates();
      }
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    _updateWindowStates();
    // 窗口最大化时保存设置
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowUnmaximize() {
    _updateWindowStates();
    // 窗口还原时保存设置
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowRestore() {
    _updateWindowStates();
    // 窗口从最小化恢复时保存设置
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowEnterFullScreen() {
    super.onWindowEnterFullScreen();
    _updateWindowStates();
    // 进入全屏时保存设置
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowLeaveFullScreen() {
    super.onWindowLeaveFullScreen();
    _updateWindowStates();
    // 退出全屏时保存设置
    AppSettings.instance.saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8.0,
      children: [
        IconButton(
          tooltip: _isFullScreen ? "退出全屏" : "全屏",
          onPressed: _isProcessing ? null : _toggleFullScreen,
          icon: Icon(
            _isFullScreen ? Symbols.close_fullscreen : Symbols.open_in_full,
          ),
        ),
        IconButton(
          tooltip: "最小化",
          onPressed: windowManager.minimize,
          icon: const Icon(Symbols.remove),
        ),
        IconButton(
          tooltip: _isFullScreen ? "全屏模式下不可用" : (_isMaximized ? "还原" : "最大化"),
          onPressed: _isFullScreen || _isProcessing ? null : _toggleMaximized,
          icon: Icon(
            _isMaximized ? Symbols.fullscreen_exit : Symbols.fullscreen,
          ),
        ),
        IconButton(
          tooltip: "退出",
          onPressed: windowManager.close,
          icon: const Icon(Symbols.close),
        ),
      ],
    );
  }
}
