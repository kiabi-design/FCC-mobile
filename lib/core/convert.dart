import 'dart:convert';

/// Anthropic Messages request -> OpenAI Chat Completions request.
///
/// [extras] keeps provider-specific tool call data (Gemini thought signatures)
/// that the Anthropic format cannot carry, keyed by tool call id.
Map<String, dynamic> toOpenAi(
  Map<String, dynamic> req, {
  required String model,
  bool replayReasoning = false,
  Map<String, Object> extras = const {},
}) {
  final out = <Map<String, dynamic>>[];

  final system = _plainText(req['system']);
  if (system.isNotEmpty) out.add({'role': 'system', 'content': system});

  for (final raw in req['messages'] as List? ?? const []) {
    final msg = raw as Map<String, dynamic>;
    final role = msg['role'] as String? ?? 'user';
    final content = msg['content'];
    if (content is String) {
      out.add({'role': role == 'system' ? 'user' : role, 'content': content});
    } else if (content is List) {
      final blocks = content.cast<Map<String, dynamic>>();
      if (role == 'assistant') {
        out.add(_assistant(blocks, replayReasoning, extras));
      } else {
        _user(blocks, out);
      }
    }
  }

  final body = <String, dynamic>{
    'model': model,
    'messages': _mergeUsers(_order(out)),
  };
  if (req['max_tokens'] != null) body['max_tokens'] = req['max_tokens'];
  if (req['temperature'] != null) body['temperature'] = req['temperature'];
  if (req['top_p'] != null) body['top_p'] = req['top_p'];
  final stop = req['stop_sequences'];
  if (stop is List && stop.isNotEmpty) body['stop'] = stop;

  // Anthropic server tools (web_search etc.) have a "type" and no schema.
  final tools = [
    for (final t in req['tools'] as List? ?? const [])
      if ((t as Map)['input_schema'] != null)
        {
          'type': 'function',
          'function': {
            'name': t['name'],
            'description': t['description'] ?? '',
            'parameters': t['input_schema'],
          },
        },
  ];
  if (tools.isNotEmpty) {
    body['tools'] = tools;
    final choice = req['tool_choice'] as Map?;
    final names = {for (final t in tools) (t['function'] as Map)['name']};
    switch (choice?['type']) {
      case 'any':
        body['tool_choice'] = 'required';
      case 'none':
        body['tool_choice'] = 'none';
      case 'tool' when names.contains(choice!['name']):
        body['tool_choice'] = {
          'type': 'function',
          'function': {'name': choice['name']},
        };
      default:
        body['tool_choice'] = 'auto';
    }
    if (choice?['disable_parallel_tool_use'] == true) {
      body['parallel_tool_calls'] = false;
    }
  }
  return body;
}

String _plainText(Object? content) {
  if (content is String) return content;
  if (content is! List) return '';
  return content
      .whereType<Map>()
      .where((b) => b['type'] == 'text')
      .map((b) => b['text'] as String? ?? '')
      .join('\n\n');
}

Map<String, dynamic> _assistant(List<Map<String, dynamic>> blocks,
    bool replayReasoning, Map<String, Object> extras) {
  final text = <String>[];
  final thinking = <String>[];
  final calls = <Map<String, dynamic>>[];
  for (final b in blocks) {
    switch (b['type']) {
      case 'text':
        text.add(b['text'] as String? ?? '');
      case 'thinking':
        thinking.add(b['thinking'] as String? ?? '');
      case 'tool_use':
        calls.add({
          'id': b['id'],
          'type': 'function',
          'function': {
            'name': b['name'],
            'arguments': jsonEncode(b['input'] ?? {}),
          },
          if (extras[b['id']] != null) 'extra_content': extras[b['id']],
        });
    }
  }
  final joined = text.join('\n\n');
  return {
    'role': 'assistant',
    'content': joined.isEmpty && calls.isEmpty ? ' ' : joined,
    if (calls.isNotEmpty) 'tool_calls': calls,
    if (replayReasoning && thinking.isNotEmpty)
      'reasoning_content': thinking.join('\n'),
  };
}

Map<String, dynamic>? _image(Map block) {
  final source = block['source'] as Map?;
  if (source == null) return null;
  final url = source['type'] == 'url'
      ? source['url']
      : source['type'] == 'base64'
          ? 'data:${source['media_type']};base64,${source['data']}'
          : null;
  if (url == null) return null;
  return {
    'type': 'image_url',
    'image_url': {'url': url},
  };
}

void _user(
    List<Map<String, dynamic>> blocks, List<Map<String, dynamic>> out) {
  final results = <Map<String, dynamic>>[];
  final parts = <Map<String, dynamic>>[];
  for (final b in blocks) {
    switch (b['type']) {
      case 'text':
        parts.add({'type': 'text', 'text': b['text'] ?? ''});
      case 'image':
        final image = _image(b);
        if (image != null) parts.add(image);
      case 'document':
        parts.add({
          'type': 'text',
          'text': '[Документ не передан: провайдер не поддерживает этот формат]',
        });
      case 'tool_result':
        final content = b['content'];
        var text = content is String ? content : _plainText(content);
        if (content is List) {
          final images = content
              .whereType<Map>()
              .where((c) => c['type'] == 'image')
              .map(_image)
              .whereType<Map<String, dynamic>>()
              .toList();
          if (images.isNotEmpty) {
            parts.add({
              'type': 'text',
              'text': 'Images from tool call ${b['tool_use_id']}:',
            });
            parts.addAll(images);
            if (text.isEmpty) text = '(image attached below)';
          }
        }
        if (b['is_error'] == true) text = 'Error: $text';
        results.add({
          'role': 'tool',
          'tool_call_id': b['tool_use_id'],
          'content': text,
        });
    }
  }
  // Tool results must directly follow the assistant message with the calls.
  out.addAll(results);
  if (parts.isEmpty) return;
  final textOnly = parts.every((p) => p['type'] == 'text');
  out.add({
    'role': 'user',
    'content': textOnly ? parts.map((p) => p['text']).join('\n') : parts,
  });
}

/// Moves each tool result right behind the assistant turn that requested it
/// (inline system turns may sit in between).
List<Map<String, dynamic>> _order(List<Map<String, dynamic>> messages) {
  final results = <Object?, Map<String, dynamic>>{
    for (final m in messages)
      if (m['role'] == 'tool') m['tool_call_id']: m,
  };
  final ordered = <Map<String, dynamic>>[];
  for (final m in messages) {
    if (m['role'] == 'tool') continue;
    ordered.add(m);
    for (final call in m['tool_calls'] as List? ?? const []) {
      final id = (call as Map)['id'];
      ordered.add(results[id] ??
          {
            'role': 'tool',
            'tool_call_id': id,
            'content': 'Error: tool call was interrupted',
          });
    }
  }
  return ordered;
}

/// Claude Code adds reminders as extra user turns; strict chat templates reject
/// two user messages in a row.
List<Map<String, dynamic>> _mergeUsers(List<Map<String, dynamic>> messages) {
  List<Object?> parts(Object? content) => content is List
      ? content
      : [
          {'type': 'text', 'text': content},
        ];
  final merged = <Map<String, dynamic>>[];
  for (final m in messages) {
    if (m['role'] == 'user' &&
        merged.isNotEmpty &&
        merged.last['role'] == 'user') {
      final a = merged.last['content'];
      final b = m['content'];
      merged.last['content'] = a is String && b is String
          ? '$a\n\n$b'
          : [...parts(a), ...parts(b)];
    } else {
      merged.add(m);
    }
  }
  return merged;
}

/// Rough estimate, good enough for Claude Code context accounting.
int estimateTokens(Map<String, dynamic> req) {
  var chars = 0;
  var images = 0;
  void walk(Object? v) {
    if (v is String) {
      chars += v.length;
    } else if (v is List) {
      v.forEach(walk);
    } else if (v is Map) {
      if (v['type'] == 'image') {
        images++;
      } else {
        v.values.forEach(walk);
      }
    }
  }

  walk(req['system']);
  walk(req['messages']);
  walk(req['tools']);
  return chars ~/ 4 + images * 1600 + 1;
}
