import 'dart:async';

import 'package:flutter/material.dart';

import 'history_page.dart';
import 'main.dart';
import 'settings_screen.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final chat = state.chat;

    void close() => Navigator.pop(context);

    Future<void> disconnect() async {
      // Taken first: the drawer is gone by the time the answer arrives.
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(const SnackBar(content: Text('Отключаюсь…')));
      final error = await state.disconnect();
      messenger.hideCurrentSnackBar();
      messenger
          .showSnackBar(SnackBar(content: Text(error ?? 'Всё остановлено')));
    }

    return Drawer(
      child: SafeArea(
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) => Column(children: [
            ListTile(
              leading: const Icon(Icons.add_comment_outlined),
              title: const Text('Новый чат'),
              onTap: () {
                chat.reset();
                close();
              },
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Все чаты и поиск'),
              onTap: () {
                final navigator = Navigator.of(context);
                close();
                unawaited(navigator.push<void>(
                    MaterialPageRoute(builder: (_) => HistoryPage(chat))));
              },
            ),
            const Divider(),
            Expanded(
              child: ListView(children: [
                for (final saved in chat.store?.list() ?? const [])
                  ListTile(
                    dense: true,
                    selected: saved['id'] == chat.id,
                    title: Text('${saved['title']}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      chat.open(saved);
                      close();
                    },
                  ),
              ]),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Настройки'),
              onTap: () {
                final navigator = Navigator.of(context);
                close();
                unawaited(navigator.push<void>(MaterialPageRoute(
                    builder: (_) => SettingsScreen(state))));
              },
            ),
            ListTile(
              leading: const Icon(Icons.power_settings_new),
              title: const Text('Отключить'),
              enabled: !state.connecting,
              onTap: disconnect,
            ),
          ]),
        ),
      ),
    );
  }
}
