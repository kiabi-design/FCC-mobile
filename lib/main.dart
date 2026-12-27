import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'tv.dart';
import 'package:flutter/services.dart';

import 'app_drawer.dart';
import 'chat_page.dart';
import 'ps4.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'core/bridge_script.dart';
import 'core/chat.dart';
import 'core/config.dart';
import 'core/server.dart';
import 'core/store.dart';
import 'core/termux.dart';
import 'model_dialog.dart';
import 'updater.dart';

const platform = MethodChannel('fcc/android');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppConfig config;
  try {
    final saved = await platform.invokeMethod<String>('load');
    config = saved == null
        ? AppConfig(token: newToken())
        : AppConfig.fromJson(jsonDecode(saved) as Map<String, dynamic>);
  } catch (_) {
    config = AppConfig(token: newToken());
  }
  final state = AppState(config);
  await state.save();
  try {
    final dir = await platform.invokeMethod<String>('filesDir');
    final store = ChatStore('$dir/chats');
    state.chat.store = store;
    final saved = store.list();
    if (saved.isNotEmpty) state.chat.open(saved.first);
  } catch (e) {
    state.log('История недоступна: $e');
  }
  state.updater.start();
  unawaited(state.checkBridge());
  runApp(FccApp(state));
}

class AppState extends ChangeNotifier {
  AppState(this.config) {
    server = ProxyServer(config, log);
    // "Stop" pressed in the notification.
    platform.setMethodCallHandler((call) async {
      if (call.method == 'stopped') {
        await server.stop();
        notifyListeners();
      } else if (call.method == 'installError') {
        updater.fail('Не установилось: ${call.arguments}');
      }
    });
  }

  final AppConfig config;
  final updater = Updater(platform);
  late final ProxyServer server;
  late final chat = Chat(config.token, notifyListeners);
  final logs = <String>[];

  var tv = false;
  var connected = false;
  late final ps4 = Ps4Monitor(this);
  var connecting = false;

  bool get remote => config.remoteHost.isNotEmpty;

  Future<void> checkBridge() async {
    chat
      ..host = remote ? config.remoteHost : '127.0.0.1'
      ..token = remote ? config.remoteToken : config.token;
    final alive = await bridgeAlive(chat.token, host: chat.host);
    // With a phone as the server, the proxy runs there.
    connected = alive && (remote || server.running);
    notifyListeners();
  }

  /// Starts the proxy and the bridge. Returns what went wrong, or null.
  Future<String?> connect() async {
    if (connecting) return null;
    connecting = true;
    notifyListeners();
    try {
      if (remote) {
        if (await bridgeAlive(config.remoteToken, host: config.remoteHost)) {
          return null;
        }
        return 'Телефон не отвечает. На нём должны быть включены прокси и '
            'открыт Termux; оба устройства в одной Wi-Fi сети.';
      }
      if (!server.running) await toggle();
      if (!server.running) return 'Прокси не запустился: см. Настройки → Сервер';
      if (await bridgeAlive(config.token)) return null;
      final answer = await platform.invokeMethod<String>(
          'termux', bridgeArguments(config.port, config.token));
      if (answer == 'missing') return 'Termux не установлен';
      if (answer == 'permission') {
        return 'Разрешите приложению запускать команды в Termux и нажмите ещё '
            'раз. Если окна не было: Настройки Android → Приложения → '
            'FCC Android → Разрешения.';
      }
      // Ubuntu inside Termux takes a while to start.
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (await bridgeAlive(config.token)) return null;
      }
      return 'Мост не ответил. Проверьте разовую настройку в '
          'Настройки → Подключить. Журнал в Termux: cat ~/fcc-bridge.log';
    } catch (e) {
      log('Подключение: $e');
      return 'Не удалось запустить Termux: $e';
    } finally {
      connecting = false;
      await checkBridge();
    }
  }

  /// Stops the reply, the bridge in Termux and the proxy.
  Future<String?> disconnect() async {
    if (connecting) return 'Дождитесь окончания подключения';
    if (remote) {
      chat.stop();
      return 'Ответ остановлен. Мост и прокси выключаются на телефоне.';
    }
    String? error;
    try {
      if (chat.busy) {
        chat.stop();
        // Lets the bridge notice and end claude itself.
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      final answer =
          await platform.invokeMethod<String>('termux', stopArguments);
      if (answer == 'permission') {
        error = 'Разрешите запуск команд в Termux и нажмите ещё раз';
      } else if (answer == 'started') {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (await bridgeAlive(config.token)) {
          error = 'Мост всё ещё работает: закройте Termux вручную';
        }
      }
    } catch (e) {
      log('Отключение: $e');
      error = 'Не удалось остановить мост: $e';
    }
    // The proxy is ours, so it stops even if Termux did not answer.
    if (server.running) await toggle();
    await checkBridge();
    return error;
  }

  void log(String line) {
    final time = DateTime.now().toIso8601String().substring(11, 19);
    logs.insert(0, '$time  $line');
    if (logs.length > 200) logs.removeLast();
    notifyListeners();
  }

  Future<void> save() async {
    await platform.invokeMethod('save', jsonEncode(config.toJson()));
    notifyListeners();
  }

  Future<void> toggle() async {
    try {
      if (server.running) {
        await server.stop();
        await platform.invokeMethod('stopService');
      } else {
        await server.start();
        await platform.invokeMethod('startService', config.port);
      }
    } catch (e) {
      log('Ошибка: $e');
    }
    notifyListeners();
  }
}

class FccApp extends StatefulWidget {
  const FccApp(this.state, {super.key});
  final AppState state;

  @override
  State<FccApp> createState() => _FccAppState();
}

class _FccAppState extends State<FccApp> {
  late final AppLifecycleListener lifecycle;

  Future<void> detectTv() async {
    final found = await platform.invokeMethod<bool>('isTv') ?? false;
    if (!found || !mounted) return;
    // A remote needs the focused control to be visible at all times.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    widget.state.tv = true;
    widget.state.chat.device = 'tv';
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    unawaited(detectTv());
    // Android may have stopped Termux while the app was in the background.
    lifecycle = AppLifecycleListener(
        onResume: () => unawaited(widget.state.checkBridge()));
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) => MaterialApp(
        title: 'FCC Android',
        builder: (context, child) =>
            widget.state.tv ? TvFrame(child!) : child!,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        themeMode: switch (widget.state.config.theme) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        home: SwipeMenu(
          widget.state,
          builder: (openMenu) => Scaffold(
          appBar: AppBar(
              leading: IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Меню',
                onPressed: openMenu,
              ),
              title: const Text('FCC'), actions: [
            IconButton(
              icon: const Icon(Icons.add_comment_outlined),
              tooltip: 'Новый чат',
              onPressed: widget.state.chat.reset,
            ),
          ]),
          body: SafeArea(
            child: Column(children: [
              UpdateBanner(widget.state.updater),
              Expanded(
                child: ChatPage(
                    widget.state.chat,
                    widget.state,
                    widget.state.config,
                    widget.state.server.listModels,
                    widget.state),
              ),
            ]),
          ),
        ),
        ),
      ),
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final on = state.server.running;
        return ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: SwitchListTile(
              title: Text(on ? 'Прокси работает' : 'Прокси выключен'),
              subtitle: Text(on
                  ? 'http://127.0.0.1:${state.server.port}\n${state.config.model}'
                  : state.config.model),
              value: on,
              onChanged: (_) => state.toggle(),
            ),
          ),
          TextButton.icon(
            icon: const Icon(Icons.battery_saver),
            label: const Text('Отключить экономию батареи для приложения'),
            onPressed: () => platform.invokeMethod('batterySettings'),
          ),
          ListenableBuilder(
            listenable: state.updater,
            builder: (context, _) => ListTile(
              title: const Text('Версия $appVersion'),
              subtitle: Text(state.updater.status),
              trailing: TextButton(
                onPressed: () => unawaited(state.updater.check(manual: true)),
                child: const Text('Проверить обновления'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('Журнал', style: Theme.of(context).textTheme.titleMedium),
          for (final line in state.logs)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SelectableText(line,
                  style:
                      const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            ),
        ]);
      },
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage(this.state, {super.key});
  final AppState state;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppConfig get config => widget.state.config;

  late var provider = providerById(config.model.split('/').first)?.id ??
      providers.first.id;
  late final key = TextEditingController(text: config.keys[provider] ?? '');
  late final url = TextEditingController(text: config.baseUrlFor(provider));
  late final model = TextEditingController(text: config.model);
  late final opus = TextEditingController(text: config.opus);
  late final sonnet = TextEditingController(text: config.sonnet);
  late final haiku = TextEditingController(text: config.haiku);
  late final fallbacks = TextEditingController(text: config.fallbacks);
  late final maxOutput =
      TextEditingController(text: '${config.maxOutput}');
  late final port = TextEditingController(text: '${config.port}');
  late var lan = config.lan;
  var loading = false;

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  void storeProvider() {
    config.keys[provider] = key.text.trim();
    final custom = url.text.trim();
    if (custom.isEmpty || custom == providerById(provider)!.baseUrl) {
      config.baseUrls.remove(provider);
    } else {
      config.baseUrls[provider] = custom;
    }
  }

  Future<void> save() async {
    storeProvider();
    config
      ..model = model.text.trim()
      ..opus = opus.text.trim()
      ..sonnet = sonnet.text.trim()
      ..haiku = haiku.text.trim()
      ..fallbacks = fallbacks.text.trim()
      ..maxOutput = int.tryParse(maxOutput.text) ?? 0
      ..port = int.tryParse(port.text) ?? 8082
      ..lan = lan;
    await widget.state.save();
    message('Сохранено. Порт и LAN применятся после перезапуска сервера.');
  }

  Future<void> pickModel(TextEditingController target) async {
    storeProvider();
    final id = provider;
    setState(() => loading = true);
    try {
      final models = await widget.state.server.listModels(id);
      if (!mounted) return;
      final chosen = await showDialog<String>(
          context: context, builder: (_) => ModelDialog(models));
      if (chosen != null) target.text = '$id/$chosen';
    } catch (e) {
      message('Не удалось получить список: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget field(TextEditingController c, String label,
          {bool secret = false, int lines = 1, bool pick = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          obscureText: secret,
          maxLines: lines,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            suffixIcon: pick
                ? IconButton(
                    icon: const Icon(Icons.list),
                    tooltip: 'Выбрать из списка',
                    onPressed: loading ? null : () => pickModel(c),
                  )
                : null,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButton<String>(
          isExpanded: true,
          value: provider,
          items: [
            for (final p in providers)
              DropdownMenuItem(value: p.id, child: Text(p.name)),
          ],
          onChanged: (id) {
            if (id == null) return;
            storeProvider();
            setState(() {
              provider = id;
              key.text = config.keys[id] ?? '';
              url.text = config.baseUrlFor(id);
            });
          },
        ),
        const SizedBox(height: 12),
        field(key, 'API-ключ (несколько — через запятую)', secret: true),
        field(url, 'Base URL'),
        if (loading) const LinearProgressIndicator(),
        const SizedBox(height: 8),
        const Text('Модель пишется как provider/model. Кнопка списка берёт '
            'модели выбранного выше провайдера.'),
        const SizedBox(height: 12),
        field(model, 'Основная модель', pick: true),
        field(opus, 'Для Opus / Fable (необязательно)', pick: true),
        field(sonnet, 'Для Sonnet (необязательно)', pick: true),
        field(haiku, 'Для Haiku (необязательно)', pick: true),
        field(fallbacks, 'Запасные модели, по одной в строке', lines: 3),
        field(maxOutput, 'Лимит max_tokens (0 — без лимита)'),
        field(port, 'Порт'),
        SwitchListTile(
          title: const Text('Доступ из локальной сети'),
          subtitle: const Text('Без шифрования: только в своей Wi-Fi сети'),
          value: lan,
          onChanged: (v) => setState(() => lan = v),
        ),
        FilledButton(onPressed: save, child: const Text('Сохранить')),
      ]),
    );
  }
}

class ConnectPage extends StatelessWidget {
  const ConnectPage(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final c = state.config;
        final steps = <(String, String)>[
          (
            '1. Если claude ещё не установлен: Ubuntu в Termux',
            'pkg update && pkg upgrade -y\n'
                'pkg install proot-distro -y\n'
                'proot-distro install ubuntu\n'
                'proot-distro login ubuntu'
          ),
          (
            '2. Внутри Ubuntu: Claude Code (если ещё нет)',
            'apt update && apt install -y curl git ca-certificates\n'
                'curl -fsSL https://claude.ai/install.sh | bash'
          ),
          (
            '3. Там, где работает claude: направить его на приложение',
            "cat >> ~/.bashrc <<'EOF'\n"
                'export PATH="\$HOME/.local/bin:\$PATH"\n'
                'export ANTHROPIC_BASE_URL=http://127.0.0.1:${c.port}\n'
                'export ANTHROPIC_AUTH_TOKEN=${c.token}\n'
                'export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1\n'
                'export CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1\n'
                'EOF\n'
                "[ -f ~/.claude.json ] || echo '{\"hasCompletedOnboarding\":true}' > ~/.claude.json\n"
                'source ~/.bashrc'
          ),
          (
            '4. Один раз: записать мост для чата (там же, где работает claude)',
            "command -v python3 || pkg install -y python 2>/dev/null || apt install -y python3\n"
                "cat > ~/fcc-bridge.py <<'FCC_EOF'\n"
                '${bridgeScript}FCC_EOF'
          ),
          (
            '5. Запуск моста перед чатом (прокси в приложении включён)',
            'mkdir -p ~/project && cd ~/project\npython3 ~/fcc-bridge.py'
          ),
        ];
        steps.insert(0, (
          'Для кнопки «Подключить»: выполнить в Termux один раз',
          termuxSetup
        ));
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Если claude уже установлен, нужен только первый '
                'блок. Остальное кнопка «Подключить» в чате сделает сама. '
                'Шаги 3–5 — для запуска вручную.'),
          ),
          for (final (title, command) in steps)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Text(command,
                          maxLines: 8,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12)),
                      TextButton.icon(
                        icon: const Icon(Icons.copy),
                        label: const Text('Копировать'),
                        onPressed: () => unawaited(Clipboard.setData(
                            ClipboardData(text: command))),
                      ),
                    ]),
              ),
            ),
        ]);
      },
    );
  }
}
