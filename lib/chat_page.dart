import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/chat.dart';
import 'core/config.dart';
import 'history_page.dart';
import 'main.dart';
import 'markdown_view.dart';
import 'model_dialog.dart';

class ChatPage extends StatefulWidget {
  const ChatPage(this.chat, this.changes, this.config, this.listModels,
      this.app,
      {super.key});
  final AppState app;
  final Chat chat;
  final AppConfig config;
  final Future<List<String>> Function(String provider) listModels;
  final Listenable changes;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final input = TextEditingController();

  Chat get chat => widget.chat;

  /// Attached and not yet sent: file name -> path.
  final files = <String, String>{};

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  /// Commands the app handles itself: Claude Code's own need a terminal.
  static const local = {
    'model': 'Выбрать модель',
    'clear': 'Новый чат',
    'history': 'Все чаты',
  };

  void runLocal(String name) {
    input.clear();
    switch (name) {
      case 'model':
        if (!chat.busy) unawaited(pickModel());
      case 'clear':
        chat.reset();
      case 'history':
        unawaited(Navigator.push<void>(context,
            MaterialPageRoute(builder: (_) => HistoryPage(chat))));
    }
  }

  /// The list that opens while a command is being typed.
  Widget commandMenu() => ValueListenableBuilder(
        valueListenable: input,
        builder: (context, value, _) {
          final text = value.text;
          if (!text.startsWith('/') || text.contains(RegExp(r'\s'))) {
            return const SizedBox.shrink();
          }
          final names = <String>{...local.keys, ...chat.commands}
              .where((name) => name.startsWith(text.substring(1)))
              .toList();
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
              for (final name in names)
                ListTile(
                  dense: true,
                  title: Text('/$name'),
                  subtitle: local[name] == null ? null : Text(local[name]!),
                  onTap: () {
                    if (local.containsKey(name)) {
                      runLocal(name);
                    } else {
                      input.value = TextEditingValue(
                        text: '/$name ',
                        selection:
                            TextSelection.collapsed(offset: name.length + 2),
                      );
                    }
                  },
                ),
            ]),
          );
        },
      );

  void send() {
    final text = input.text;
    final typed = text.trim();
    if (typed.startsWith('/') && local.containsKey(typed.substring(1))) {
      runLocal(typed.substring(1));
      return;
    }
    if (chat.busy || (text.trim().isEmpty && files.isEmpty)) return;
    if (files.isNotEmpty && !widget.app.connected) {
      message('Сначала нажмите «Подключить»');
      return;
    }
    final sent = Map.of(files);
    input.clear();
    setState(files.clear);
    // A failed request may mean the bridge is gone: show the button again.
    unawaited(chat
        .send(text, files: sent)
        .then((_) => widget.app.checkBridge()));
  }

  Future<void> attach() async {
    final type = await choose('Прикрепить',
        {'image/*': '🖼  Фото', '*/*': '📄  Файл'});
    if (type == null) return;
    try {
      final picked = await platform.invokeListMethod<Map>('pickFiles', type);
      if (!mounted) return;
      setState(() {
        for (final file in picked ?? const []) {
          files[file['name'] as String] = file['path'] as String;
        }
      });
    } on PlatformException catch (e) {
      message(e.message ?? 'Не удалось прикрепить');
    }
  }

  /// Speech is turned into text: the model cannot listen to audio.
  Future<void> dictate() async {
    try {
      final said = await platform.invokeMethod<String>('dictate');
      if (said == null || !mounted) return;
      input.text = '${input.text} $said'.trim();
    } on PlatformException catch (e) {
      message(e.message ?? 'Голосовой ввод недоступен');
    }
  }

  Widget composer(ColorScheme colors) => Container(
        margin: const EdgeInsets.all(8),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          commandMenu(),
          if (files.isNotEmpty)
            Wrap(spacing: 6, children: [
              for (final name in files.keys)
                InputChip(
                  label: Text(name, overflow: TextOverflow.ellipsis),
                  onDeleted: () => setState(() => files.remove(name)),
                ),
            ]),
          TextField(
            controller: input,
            minLines: 1,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: 'Напишите задачу',
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            ),
          ),
          Row(children: [
            IconButton.filledTonal(
              icon: const Icon(Icons.add),
              tooltip: 'Прикрепить',
              onPressed: attach,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: chat.busy ? null : pickModel,
                  child: Text(
                      chat.model.isEmpty
                          ? 'Модель из настроек'
                          : chat.model.split('/').last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.mic_none),
              tooltip: 'Сказать голосом',
              onPressed: dictate,
            ),
            IconButton.filled(
              icon: Icon(chat.busy ? Icons.stop : Icons.arrow_upward),
              tooltip: chat.busy ? 'Остановить' : 'Отправить',
              onPressed: chat.busy ? chat.stop : send,
            ),
          ]),
        ]),
      );

  Future<void> connect() async {
    final error = await widget.app.connect();
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(error), duration: const Duration(seconds: 10)));
  }

  static const modes = {
    'read': 'Чтение',
    'ask': 'Спрашивать',
    'full': 'Всё можно',
  };

  Future<void> pickProject() async {
    try {
      final names = await chat.projects();
      if (!mounted) return;
      final picked = await choose('Папка проекта', {
        '': 'project (общая)',
        for (final name in names) name: name,
      });
      if (picked == null || picked == chat.project || !mounted) return;
      // A Claude Code session belongs to its folder, so a new chat starts.
      chat.reset();
      setState(() => chat.project = picked);
    } catch (e) {
      message(e is String ? e : 'Нет связи с мостом: нажмите «Подключить»');
    }
  }

  /// Removed lines in red, added in green.
  Widget diffView(String diff, ColorScheme colors) => Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxHeight: 320),
        margin: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: SelectableText.rich(TextSpan(
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            children: [
              for (final line in diff.split('\n'))
                TextSpan(
                  text: '$line\n',
                  style: line.startsWith('+')
                      ? TextStyle(
                          backgroundColor: Colors.green.withValues(alpha: 0.2))
                      : line.startsWith('-')
                          ? TextStyle(
                              backgroundColor:
                                  Colors.red.withValues(alpha: 0.2))
                          : null,
                ),
            ],
          )),
        ),
      );

  Widget question(ChatItem item, ColorScheme colors) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Разрешить действие?'),
            const SizedBox(height: 4),
            // In full: nobody should approve a command they cannot read.
            SelectableText(item.text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            if (item.diff.isNotEmpty) diffView(item.diff, colors),
            const SizedBox(height: 8),
            if (item.answer.isEmpty)
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(
                  onPressed: () => unawaited(chat.decide(item, false)),
                  child: const Text('Отклонить'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => unawaited(chat.decide(item, true)),
                  child: const Text('Разрешить'),
                ),
              ])
            else
              Text(item.answer == 'yes' ? 'Разрешено' : 'Не разрешено',
                  style: TextStyle(color: colors.outline)),
          ]),
        ),
      );

  Future<String?> choose(String title, Map<String, String> options) =>
      showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(title: Text(title), children: [
          for (final o in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, o.key),
              child: Text(o.value),
            ),
        ]),
      );

  /// Configured models first, then everything a provider with a key offers.
  Future<void> pickModel() async {
    final config = widget.config;
    final configured = {
      config.model,
      config.opus,
      config.sonnet,
      config.haiku,
      ...config.fallbacks.split('\n'),
    }.map((m) => m.trim()).where((m) => m.isNotEmpty);
    var picked = await choose('Модель для этого чата', {
      '': 'Из настроек',
      // Claude Code's names; the proxy sends each to the model set for it.
      for (final (alias, name, target) in [
        ('opus', 'Opus', config.opus),
        ('fable', 'Fable', config.opus),
        ('sonnet', 'Sonnet', config.sonnet),
        ('haiku', 'Haiku', config.haiku),
      ])
        alias: '$name → '
            '${(target.trim().isEmpty ? config.model : target.trim()).split('/').last}',
      for (final m in configured) m: m,
      '*': 'Другая…',
    });
    if (picked == '*' && mounted) {
      final provider = await choose('Провайдер', {
        for (final p in providers)
          if (config.keysFor(p.id).isNotEmpty || p.id == 'custom') p.id: p.name,
      });
      if (provider == null || !mounted) return;
      try {
        final models = await widget.listModels(provider);
        if (!mounted) return;
        final model = await showDialog<String>(
            context: context, builder: (_) => ModelDialog(models));
        picked = model == null ? null : '$provider/$model';
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось получить список: $e')));
        return;
      }
    }
    if (picked == null || !mounted) return;
    setState(() => chat.model = picked!);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) => Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [
            IconButton(
              icon: const Icon(Icons.history),
              tooltip: 'История',
              onPressed: () => unawaited(Navigator.push<void>(context,
                  MaterialPageRoute(builder: (_) => HistoryPage(chat)))),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.folder_outlined),
                  label: Text(chat.project.isEmpty ? 'project' : chat.project,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: chat.busy ? null : pickProject,
                ),
              ),
            ),
            PopupMenuButton<String>(
              enabled: !chat.busy,
              initialValue: chat.mode,
              onSelected: (v) => setState(() => chat.mode = v),
              itemBuilder: (_) => [
                for (final m in modes.entries)
                  PopupMenuItem(value: m.key, child: Text(m.value)),
              ],
              child: Chip(label: Text(modes[chat.mode]!)),
            ),
            IconButton(
              icon: const Icon(Icons.add_comment_outlined),
              tooltip: 'Новый чат',
              onPressed: chat.reset,
            ),
          ]),
        ),
        Expanded(
          child: chat.items.isEmpty
              ? const Center(child: Text('Чем займёмся?'))
              : ListView.builder(
                  // Reversed: the view stays pinned to the newest text.
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: chat.items.length,
                  itemBuilder: (context, i) =>
                      item(chat.items[chat.items.length - 1 - i], colors),
                ),
        ),
        if (chat.busy) const LinearProgressIndicator(),
        if (!widget.app.connected)
          FilledButton.tonalIcon(
            icon: widget.app.connecting
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.link),
            label: Text(widget.app.connecting ? 'Подключаюсь…' : 'Подключить'),
            onPressed: widget.app.connecting ? null : connect,
          ),
        composer(colors),
      ]),
    );
  }

  Widget item(ChatItem item, ColorScheme colors) {
    switch (item.kind) {
      case 'user':
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(left: 48, top: 12, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: SelectableText(item.text),
          ),
        );
      case 'ask':
        return question(item, colors);
      case 'tool':
        final foldable = item.diff.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Column(children: [
            InkWell(
              onTap: foldable
                  ? () => setState(() => item.open = !item.open)
                  : null,
              child: Row(children: [
                Icon(
                    item.failed
                        ? Icons.error_outline
                        : Icons.build_circle_outlined,
                    size: 18,
                    color: item.failed ? colors.error : colors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(item.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 12)),
                ),
                if (foldable)
                  Icon(item.open ? Icons.expand_less : Icons.expand_more,
                      size: 18),
              ]),
            ),
            if (foldable && item.open) diffView(item.diff, colors),
          ]),
        );
      case 'error':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child:
              SelectableText(item.text, style: TextStyle(color: colors.error)),
        );
      default:
        return MarkdownView(item.text);
    }
  }
}
