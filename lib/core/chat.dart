import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'diff.dart';
import 'progress.dart';
import 'store.dart';

/// One piece of the conversation: user text, reply text, tool call or error.
class ChatItem {
  ChatItem(this.kind, this.text, {this.id = ''});
  final String kind; // user | reply | tool | ask | error
  String text;
  final String id;
  bool failed = false;

  /// Changed lines of a file tool, and whether they are unfolded.
  String diff = '';
  bool open = false;

  /// For kind 'ask': '' while waiting, then 'yes' or 'no'.
  String answer = '';
}

/// Talks to the bridge running next to Claude Code.
class Chat {
  Chat(this.token, this.onChange, {this.port = 8083});

  String token;

  /// Where the bridge is, and what kind of device this app runs on.
  String host = '127.0.0.1';
  String device = 'phone';
  final void Function() onChange;
  int port;

  final items = <ChatItem>[];
  String? session;
  /// 'read', 'ask' (confirm each change) or 'full'.
  String mode = 'read';

  /// Folder inside ~/project that Claude Code works in; empty is ~/project.
  String project = '';

  /// Slash commands Claude Code runs without a terminal. It reports the real
  /// list with every reply; these are shown before the first one.
  List<String> commands = ['compact', 'context', 'init', 'usage'];

  /// "provider/model" for this chat; empty means the one from settings.
  String model = '';
  ChatStore? store;
  String id = _newId();
  String title = '';
  HttpClient? _client;

  /// The running task, for the indicator above the input field.
  final progress = TaskProgress();

  bool get busy => _client != null;

  static String _newId() =>
      '${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32)}';

  /// Starts a new chat; the current one stays in history.
  void reset() {
    stop();
    items.clear();
    progress.clear();
    session = null;
    id = _newId();
    title = '';
    onChange();
  }

  void open(Map<String, dynamic> saved) {
    stop();
    progress.clear();
    id = saved['id'] as String;
    title = saved['title'] as String? ?? '';
    session = saved['session'] as String?;
    model = saved['model'] as String? ?? '';
    // Access is never restored: it has to be switched on each time.
    mode = 'read';
    project = saved['project'] as String? ?? '';
    items
      ..clear()
      ..addAll([
        for (final i in saved['items'] as List? ?? const [])
          ChatItem((i as Map)['kind'] as String, i['text'] as String,
              id: i['id'] as String? ?? '')
            ..failed = i['failed'] == true
            ..diff = i['diff'] as String? ?? ''
            // A question from an earlier run can no longer be answered.
            ..answer = i['answer'] == 'yes' ? 'yes' : 'no',
      ]);
    onChange();
  }

  void rename(Map<String, dynamic> saved, String name) {
    store?.save({...saved, 'title': name});
    if (saved['id'] == id) title = name;
    onChange();
  }

  void delete(String chatId) {
    if (chatId == id) reset();
    store?.delete(chatId);
    onChange();
  }

  void _save() {
    if (items.isEmpty) return;
    try {
      store?.save({
        'id': id,
        'title': title,
        'session': session,
        'model': model,
        'project': project,
        'updated': DateTime.now().millisecondsSinceEpoch,
        'items': [
          for (final i in items)
            {
              'kind': i.kind,
              'text': i.text,
              'id': i.id,
              'failed': i.failed,
              'diff': i.diff,
              'answer': i.answer,
            },
        ],
      });
    } on FileSystemException {
      // A full disk must not break the running chat.
    }
  }

  /// The saved session no longer exists on the Claude Code side.
  void _checkLost(String error) {
    if (session != null && error.contains('No conversation found')) {
      session = null;
      items.add(ChatItem('error',
          'Claude Code не нашёл этот разговор. Следующее сообщение начнёт '
          'новый: прошлый контекст модель помнить не будет.'));
    }
  }

  void _expire() {
    for (final item in items) {
      if (item.kind == 'ask' && item.answer.isEmpty) item.answer = 'no';
    }
  }

  Future<Map> _post(String path, Object body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request =
          await client.postUrl(Uri.parse('http://$host:$port$path'));
      final data = utf8.encode(jsonEncode(body));
      request.headers.set('authorization', 'Bearer $token');
      request.contentLength = data.length;
      request.add(data);
      final response = await request.close();
      if (response.statusCode != 200) {
        throw 'Мост старый или не принял токен: обновите его';
      }
      return jsonDecode(await response.transform(utf8.decoder).join()) as Map;
    } finally {
      client.close(force: true);
    }
  }

  /// Folders inside ~/project.
  Future<List<String>> projects() async =>
      ((await _post('/projects', {}))['projects'] as List).cast<String>();

  /// Answers a question of the 'ask' mode.
  Future<void> decide(ChatItem item, bool allow) async {
    if (item.answer.isNotEmpty) return;
    item.answer = allow ? 'yes' : 'no';
    onChange();
    try {
      await _post('/allow', {'id': item.id, 'allow': allow});
    } catch (e) {
      items.add(ChatItem('error', 'Ответ не дошёл до моста: $e'));
      onChange();
    }
  }

  void stop() {
    if (busy) {
      _expire();
      _save();
    }
    final client = _client;
    _client = null;
    client?.close(force: true);
    onChange();
  }

  /// [files] maps a file name to its path on this device.
  Future<void> send(String prompt,
      {Map<String, String> files = const {}}) async {
    if (busy || (prompt.trim().isEmpty && files.isEmpty)) return;
    final shown = [
      if (prompt.trim().isNotEmpty) prompt.trim(),
      for (final name in files.keys) '📎 $name',
    ].join('\n');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _client = client;
    items.add(ChatItem('user', shown));
    if (title.isEmpty) {
      final line = shown.split('\n').first;
      title = line.length > 60 ? '${line.substring(0, 60)}…' : line;
    }
    progress.start(shown.split('\n').first);
    _save();
    onChange();
    var finished = false;
    var streamed = false;
    var received = false;
    try {
      final request =
          await client.postUrl(Uri.parse('http://$host:$port/chat'));
      request.headers
        ..set('authorization', 'Bearer $token')
        ..contentType = ContentType.json;
      final attached = [
        for (final file in files.entries)
          {
            'name': file.key,
            'data': base64Encode(await File(file.value).readAsBytes()),
          },
      ];
      final body = utf8.encode(jsonEncode({
        'files': attached,
        'prompt': prompt.trim(),
        'session': session,
        'mode': mode,
        'device': device,
        'project': project,
        'model': model,
      }));
      // Without a length Dart sends chunks, which the bridge does not read.
      request.contentLength = body.length;
      request.add(body);
      final response = await request.close();
      if (response.statusCode != 200) {
        throw response.statusCode == 401
            ? 'Мост не принял токен: повторите шаг настройки и перезапустите мост'
            : response.statusCode == 409
                ? 'Предыдущий запрос ещё выполняется'
                : 'Мост ответил ${response.statusCode}';
      }
      await for (final line in response
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        if (_client != client) return;
        Map event;
        try {
          event = jsonDecode(line) as Map;
        } on FormatException {
          continue;
        }
        if (event['session_id'] is String && event['is_error'] != true) {
          session = event['session_id'] as String;
        }
        // Messages of subagents would interleave with the main reply.
        if (event['parent_tool_use_id'] != null) {
          // Still shown in the indicator: the task is busy with them.
          final content = (event['message'] as Map?)?['content'];
          if (event['type'] == 'assistant' && content is List) {
            for (final block in content.whereType<Map>()) {
              if (block['type'] != 'tool_use') continue;
              progress.tool(block, subagent: true);
              onChange();
            }
          }
          continue;
        }
        switch (event['type']) {
          case 'system':
            final list = event['slash_commands'];
            if (event['subtype'] == 'init' && list is List) {
              commands = list.whereType<String>().toList();
            }
          case 'permission':
            final input = event['input'] as Map? ?? const {};
            items.add(ChatItem(
                'ask', _describe({'name': event['tool'], 'input': input}),
                id: event['id'] as String? ?? '')
              ..diff = diffOf(event['tool'], input)
              ..open = true);
          case 'files':
            received = true;
          case 'stream_event':
            final delta = (event['event'] as Map?)?['delta'] as Map?;
            if (delta?['type'] == 'text_delta') {
              streamed = true;
              _append(delta!['text'] as String);
            }
          case 'assistant':
          case 'user':
            final content = (event['message'] as Map?)?['content'];
            if (content is! List) break;
            for (final block in content.whereType<Map>()) {
              if (block['type'] == 'tool_result') progress.result(block);
              if (block['type'] == 'tool_use') {
                progress.tool(block);
                items.add(ChatItem('tool', _describe(block),
                    id: block['id'] as String? ?? '')
                  ..diff =
                      diffOf(block['name'], block['input'] as Map? ?? const {}));
              } else if (block['type'] == 'tool_result' &&
                  block['is_error'] == true) {
                for (final item in items) {
                  if (item.id == block['tool_use_id']) item.failed = true;
                }
              }
            }
          case 'result':
            finished = true;
            final text = event['result'];
            if (event['is_error'] == true) {
              final detail = '${text ?? event['errors'] ?? event['subtype']}';
              items.add(ChatItem('error', detail));
              _checkLost(detail);
            } else if (!streamed && text is String && text.isNotEmpty) {
              _append(text);
            }
          case 'bridge_error':
            // The result event has usually reported the same failure already.
            if (!finished) {
              finished = true;
              items.add(ChatItem('error', '${event['message']}'));
              _checkLost('${event['message']}');
            }
        }
        if (event['type'] != 'stream_event' && event['type'] != 'ping') _save();
        onChange();
      }
      // An old bridge ignores files without saying so.
      if (files.isNotEmpty && !received && _client == client) {
        items.add(ChatItem('error',
            'Файлы не дошли: мост старый. Обновите его (Настройки → Подключить, '
            'шаг 4) и перезапустите Termux.'));
      }
      if (!finished && _client == client) {
        items.add(ChatItem('error', 'Связь с мостом оборвалась'));
      }
    } on SocketException {
      if (_client == client) {
        items.add(ChatItem('error',
            'Нет связи с мостом. Нажмите «Подключить».'));
      }
    } catch (e) {
      if (_client == client) items.add(ChatItem('error', '$e'));
    } finally {
      if (_client == client) {
        _expire();
        _save();
        _client = null;
      }
      client.close(force: true);
      onChange();
    }
  }

  void _append(String text) {
    if (items.isEmpty || items.last.kind != 'reply') {
      items.add(ChatItem('reply', ''));
    }
    items.last.text += text;
  }

  String _describe(Map block) {
    final input = block['input'] as Map? ?? const {};
    final detail = input['command'] ??
        input['file_path'] ??
        input['pattern'] ??
        input['description'] ??
        input['url'] ??
        '';
    return '${block['name']}  $detail'.trim();
  }
}
