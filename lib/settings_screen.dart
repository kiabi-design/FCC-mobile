import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';
import 'pair_page.dart';

/// Tells Claude Code how to reach PhoneService.
const teach = "echo 'Для управления телефоном сначала выполни: "
    "curl -s -H \"Authorization: Bearer \$ANTHROPIC_AUTH_TOKEN\" "
    "http://127.0.0.1:8084/help' >> /root/project/CLAUDE.md";

/// Everything that is not the chat.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    Widget link(IconData icon, String title, String subtitle, Widget page) =>
        ListTile(
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => unawaited(Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: Text(title)),
                  body: SafeArea(child: page),
                ),
              ))),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) => ListView(children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('Оформление'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'system', label: Text('Авто')),
                ButtonSegment(value: 'light', label: Text('Светлая')),
                ButtonSegment(value: 'dark', label: Text('Тёмная')),
              ],
              selected: {state.config.theme},
              onSelectionChanged: (picked) {
                state.config.theme = picked.first;
                unawaited(state.save());
              },
            ),
          ),
          const Divider(height: 32),
          link(Icons.tune, 'Модели и ключи', 'Провайдер, API-ключ, модели',
              SettingsPage(state)),
          link(Icons.power, 'Сервер', 'Прокси, обновления, журнал',
              HomePage(state)),
          link(Icons.terminal, 'Подключить', 'Команды для Termux',
              ConnectPage(state)),
          link(Icons.tv, 'Телефон и телевизор',
              'Телевизор работает через Termux телефона', PairPage(state)),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.touch_app_outlined),
            title: const Text('Управление телефоном'),
            subtitle: const Text(
                'Включить службу «FCC» в спец. возможностях. Агент увидит '
                'всё на экране, это уйдёт провайдеру модели.'),
            onTap: () => unawaited(platform.invokeMethod('accessibility')),
          ),
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('Скопировать команду для агента'),
            subtitle: const Text('Выполнить один раз в Ubuntu'),
            onTap: () {
              unawaited(Clipboard.setData(const ClipboardData(text: teach)));
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Скопировано')));
            },
          ),
        ]),
      ),
    );
  }
}
