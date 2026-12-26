import 'dart:async';

import 'package:flutter/material.dart';

import 'core/chat.dart';

class ChatPage extends StatefulWidget {
  const ChatPage(this.chat, this.changes, {super.key});
  final Chat chat;
  final Listenable changes;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final input = TextEditingController();

  Chat get chat => widget.chat;

  void send() {
    final text = input.text;
    if (chat.busy || text.trim().isEmpty) return;
    input.clear();
    unawaited(chat.send(text));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) => Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            FilterChip(
              label: Text(chat.fullAccess
                  ? 'Файлы и команды разрешены'
                  : 'Только чтение'),
              selected: chat.fullAccess,
              onSelected: chat.busy
                  ? null
                  : (v) => setState(() => chat.fullAccess = v),
            ),
            const Spacer(),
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
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: TextField(
                controller: input,
                minLines: 1,
                maxLines: 6,
                decoration: InputDecoration(
                  hintText: 'Напишите задачу',
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              icon: Icon(chat.busy ? Icons.stop : Icons.arrow_upward),
              tooltip: chat.busy ? 'Остановить' : 'Отправить',
              onPressed: chat.busy ? chat.stop : send,
            ),
          ]),
        ),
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
      case 'tool':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Icon(item.failed ? Icons.error_outline : Icons.build_circle_outlined,
                size: 18, color: item.failed ? colors.error : colors.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(item.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            ),
          ]),
        );
      case 'error':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child:
              SelectableText(item.text, style: TextStyle(color: colors.error)),
        );
      default:
        // Odd parts between ``` fences are code.
        final parts = item.text.split('```');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < parts.length; i++)
              if (parts[i].trim().isNotEmpty)
                i.isEven
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: SelectableText(parts[i].trim()),
                      )
                    : Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: SelectableText(parts[i].trim(),
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 12)),
                      ),
          ],
        );
    }
  }
}
