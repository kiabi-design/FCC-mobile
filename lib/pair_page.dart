import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';

const _lan = 'touch ~/fcc-bridge.lan && pkill -f fcc-bridge.py';

/// Connects a TV to the bridge running on the phone.
class PairPage extends StatefulWidget {
  const PairPage(this.state, {super.key});
  final AppState state;

  @override
  State<PairPage> createState() => _PairPageState();
}

class _PairPageState extends State<PairPage> {
  AppState get state => widget.state;
  late final host = TextEditingController(text: state.config.remoteHost);
  late final code = TextEditingController(text: state.config.remoteToken);
  var addresses = '';

  @override
  void initState() {
    super.initState();
    unawaited(findAddresses());
  }

  Future<void> findAddresses() async {
    final found = await NetworkInterface.list(type: InternetAddressType.IPv4);
    if (!mounted) return;
    setState(() => addresses = [
          for (final i in found)
            for (final a in i.addresses) '${a.address}  (${i.name})',
        ].join('\n'));
  }

  Future<void> save() async {
    state.config
      ..remoteHost = host.text.trim()
      ..remoteToken = code.text.trim();
    await state.save();
    await state.checkBridge();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(state.connected
            ? 'Подключено'
            : 'Сохранено, но телефон пока не отвечает')));
  }

  Widget copy(String title, String value) => ListTile(
        title: Text(title),
        subtitle: SelectableText(value),
        trailing: IconButton(
          icon: const Icon(Icons.copy),
          onPressed: () =>
              unawaited(Clipboard.setData(ClipboardData(text: value))),
        ),
      );

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: state.tv
            ? [
                const Text('Введите данные с телефона. Пустой адрес: '
                    'работать без телефона.'),
                const SizedBox(height: 12),
                TextField(
                  controller: host,
                  autocorrect: false,
                  decoration:
                      const InputDecoration(labelText: 'IP-адрес телефона'),
                ),
                TextField(
                  controller: code,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(labelText: 'Токен'),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: save, child: const Text('Сохранить')),
              ]
            : [
                const Text('Только в своей домашней Wi-Fi сети: связь не '
                    'шифруется, а с токеном можно выполнять команды на этом '
                    'телефоне.'),
                copy('1. Выполнить в Ubuntu, затем перезапустить Termux', _lan),
                copy('2. IP-адрес (тот, что у wlan)', addresses),
                copy('3. Токен', state.config.token),
              ],
      );
}
