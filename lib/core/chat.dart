import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One piece of the conversation: user text, reply text, tool call or error.
class ChatItem {
  ChatItem(this.kind, this.text, {this.id = ''});
  final String kind; // user | reply | tool | error
  String text;
  final String id;
  bool failed = false;
}

/// Talks to the bridge running next to Claude Code.
class Chat {
  Chat(this.token, this.onChange, {this.port = 8083});

  final String token;
  final void Function() onChange;
  int port;

  final items = <ChatItem>[];
  String? session;
  bool fullAccess = false;
  HttpClient? _client;

  bool get busy => _client != null;

  void reset() {
    stop();
    items.clear();
    session = null;
    onChange();
  }

  void stop() {
    final client = _client;
    _client = null;
    client?.close(force: true);
    onChange();
  }

  Future<void> send(String prompt) async {
    if (busy || prompt.trim().isEmpty) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _client = client;
    items.add(ChatItem('user', prompt.trim()));
    onChange();
    var finished = false;
    var streamed = false;
    try {
      final request =
          await client.postUrl(Uri.parse('http://127.0.0.1:$port/chat'));
      request.headers
        ..set('authorization', 'Bearer $token')
        ..contentType = ContentType.json;
      final body = utf8.encode(jsonEncode({
        'prompt': prompt.trim(),
        'session': session,
        'mode': fullAccess ? 'full' : 'read',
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
        if (event['session_id'] is String) {
          session = event['session_id'] as String;
        }
        // Messages of subagents would interleave with the main reply.
        if (event['parent_tool_use_id'] != null) continue;
        switch (event['type']) {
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
              if (block['type'] == 'tool_use') {
                items.add(ChatItem('tool', _describe(block),
                    id: block['id'] as String? ?? ''));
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
              items.add(ChatItem('error', '${text ?? event['subtype']}'));
            } else if (!streamed && text is String && text.isNotEmpty) {
              _append(text);
            }
          case 'bridge_error':
            finished = true;
            items.add(ChatItem('error', '${event['message']}'));
        }
        onChange();
      }
      if (!finished) items.add(ChatItem('error', 'Связь с мостом оборвалась'));
    } on SocketException {
      if (_client == client) {
        items.add(ChatItem('error',
            'Нет связи с мостом. Запустите его в Termux (вкладка «Подключить»).'));
      }
    } catch (e) {
      if (_client == client) items.add(ChatItem('error', '$e'));
    } finally {
      if (_client == client) _client = null;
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
