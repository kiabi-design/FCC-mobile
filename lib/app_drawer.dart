import 'dart:async';

import 'package:flutter/material.dart';

import 'history_page.dart';
import 'main.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer(this.state, this.showTab, {super.key});
  final AppState state;
  final void Function(int tab) showTab;

  @override
  Widget build(BuildContext context) {
    final chat = state.chat;

    void go(int tab) {
      Navigator.pop(context);
      showTab(tab);
    }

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
                go(0);
              },
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Все чаты и поиск'),
              onTap: () {
                final navigator = Navigator.of(context);
                go(0);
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
                      go(0);
                    },
                  ),
              ]),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.power),
              title: const Text('Сервер'),
              onTap: () => go(1),
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Настройки'),
              onTap: () => go(2),
            ),
            ListTile(
              leading: const Icon(Icons.terminal),
              title: const Text('Подключить'),
              onTap: () => go(3),
            ),
            const Divider(),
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
