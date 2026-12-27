import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'history_page.dart';
import 'main.dart';
import 'ps4.dart';
import 'settings_screen.dart';

/// The chat list over the blurred screen. It follows the finger: swipe right
/// to open, left to close.
class SwipeMenu extends StatefulWidget {
  const SwipeMenu(this.state, {required this.builder, super.key});
  final AppState state;
  final Widget Function(VoidCallback openMenu) builder;

  @override
  State<SwipeMenu> createState() => _SwipeMenuState();
}

class _SwipeMenuState extends State<SwipeMenu>
    with SingleTickerProviderStateMixin {
  late final menu = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 280));
  AppState get state => widget.state;

  @override
  void dispose() {
    menu.dispose();
    super.dispose();
  }

  void open() {
    FocusManager.instance.primaryFocus?.unfocus();
    menu.animateTo(1, curve: Curves.easeOutCubic);
  }

  void close() => menu.animateTo(0, curve: Curves.easeOutCubic);

  void drag(DragUpdateDetails details) {
    final width = MediaQuery.sizeOf(context).width;
    menu.value += details.primaryDelta! / (width * 0.8);
  }

  /// A quick flick decides by its direction, a slow drag by where it stopped.
  void release(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (speed.abs() > 300 ? speed > 0 : menu.value > 0.5) {
      open();
    } else {
      close();
    }
  }

  void push(Widget page) {
    close();
    unawaited(Navigator.push<void>(
        context, MaterialPageRoute(builder: (_) => page)));
  }

  Future<void> disconnect() async {
    final messenger = ScaffoldMessenger.of(context);
    close();
    messenger.showSnackBar(const SnackBar(content: Text('Отключаюсь…')));
    final error = await state.disconnect();
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(error ?? 'Всё остановлено')));
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(open);
    return AnimatedBuilder(
      animation: menu,
      builder: (context, _) {
        final t = menu.value;
        return PopScope(
          canPop: t == 0,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) close();
          },
          child: GestureDetector(
            onHorizontalDragStart: (_) => menu.stop(),
            onHorizontalDragUpdate: drag,
            onHorizontalDragEnd: release,
            child: Stack(children: [
              // The remote must not reach what is hidden behind the menu.
              ExcludeFocus(excluding: t > 0, child: child),
              if (t > 0) ...overlay(context, t),
            ]),
          ),
        );
      },
    );
  }

  List<Widget> overlay(BuildContext context, double t) {
    final colors = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    return [
      Positioned.fill(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22 * t, sigmaY: 22 * t),
          child: ColoredBox(color: colors.surface.withValues(alpha: 0.72 * t)),
        ),
      ),
      Positioned.fill(
        child: Transform.translate(
          offset: Offset((t - 1) * width * 0.6, 0),
          child: Opacity(
            opacity: t,
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(child: list(colors)),
            ),
          ),
        ),
      ),
    ];
  }

  Widget list(ColorScheme colors) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final chat = state.chat;
          final saved = chat.store?.list() ?? const [];
          return Stack(children: [
            ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              itemCount: saved.length + 1,
              itemBuilder: (context, row) {
                if (row == 0) {
                  return ListTile(
                    shape: const StadiumBorder(),
                    leading: const Icon(Icons.sports_esports_outlined),
                    title: const Text('PS4: лог вживую'),
                    onTap: () => push(Scaffold(
                      appBar: AppBar(title: const Text('PS4 Klog')),
                      body: SafeArea(child: Ps4Page(state)),
                    )),
                  );
                }
                final index = row - 1;
                return ListTile(
                selected: saved[index]['id'] == chat.id,
                shape: const StadiumBorder(),
                title: Text('${saved[index]['title']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17)),
                onTap: () {
                  chat.open(saved[index]);
                  close();
                },
                // Renaming and deleting live on the history page.
                onLongPress: () => push(HistoryPage(chat)),
                );
              },
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: 16,
              child: Row(children: [
                FilledButton.icon(
                  autofocus: state.tv,
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 16)),
                  icon: const Icon(Icons.add_comment_outlined),
                  label: const Text('Новый чат'),
                  onPressed: () {
                    chat.reset();
                    close();
                  },
                ),
                const Spacer(),
                Material(
                  color: colors.surfaceContainerHighest,
                  shape: const StadiumBorder(),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.search),
                      tooltip: 'Поиск',
                      onPressed: () => push(HistoryPage(chat)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.settings_outlined),
                      tooltip: 'Настройки',
                      onPressed: () => push(SettingsScreen(state)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.power_settings_new),
                      tooltip: 'Отключить',
                      onPressed: state.connecting ? null : disconnect,
                    ),
                  ]),
                ),
              ]),
            ),
          ]);
        },
      );
}
