import 'package:flutter/material.dart';

import 'core/chat.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage(this.chat, {super.key});
  final Chat chat;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  var query = '';

  Chat get chat => widget.chat;

  Future<void> rename(Map<String, dynamic> saved) async {
    var title = saved['title'] as String? ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Название чата'),
        content: TextFormField(
          initialValue: title,
          autofocus: true,
          onChanged: (v) => title = v,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, title),
              child: const Text('Сохранить')),
        ],
      ),
    );
    if (result == null || result.trim().isEmpty || !mounted) return;
    setState(() => chat.rename(saved, result.trim()));
  }

  Future<void> remove(Map<String, dynamic> saved) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить чат?'),
        content: Text(saved['title'] as String? ?? ''),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Удалить')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => chat.delete(saved['id'] as String));
  }

  String date(Map<String, dynamic> saved) {
    final t = DateTime.fromMillisecondsSinceEpoch(saved['updated'] as int? ?? 0);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)}.${t.year} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final needle = query.toLowerCase();
    // Search covers titles and message texts.
    final found = (chat.store?.list() ?? [])
        .where((c) =>
            '${c['title']}'.toLowerCase().contains(needle) ||
            (c['items'] as List? ?? const [])
                .any((i) => '${(i as Map)['text']}'.toLowerCase().contains(needle)))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('История')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Поиск по чатам',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        Expanded(
          child: found.isEmpty
              ? const Center(child: Text('Пусто'))
              : ListView.builder(
                  itemCount: found.length,
                  itemBuilder: (context, i) {
                    final saved = found[i];
                    return ListTile(
                      selected: saved['id'] == chat.id,
                      title: Text('${saved['title']}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(date(saved)),
                      onTap: () {
                        chat.open(saved);
                        Navigator.pop(context);
                      },
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) => action == 'rename'
                            ? rename(saved)
                            : remove(saved),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                              value: 'rename', child: Text('Переименовать')),
                          PopupMenuItem(
                              value: 'delete', child: Text('Удалить')),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
