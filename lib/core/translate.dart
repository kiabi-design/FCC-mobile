import 'dart:convert';
import 'dart:math';

final _random = Random.secure();

/// 9 alphanumerics: the strictest tool call id format (Mistral) accepts it.
String shortId() {
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  return List.generate(9, (_) => chars[_random.nextInt(chars.length)]).join();
}

class _ToolCall {
  String name = '';
  final arguments = StringBuffer();
  Object? extra;
}

/// Turns OpenAI stream chunks into Anthropic SSE events and, at the same time,
/// builds the complete message for non-streaming requests.
///
/// Text and thinking are forwarded live. Tool calls are buffered and emitted at
/// the end, because providers may interleave fragments of parallel calls.
class Translator {
  Translator(this.model, this.inputTokens, this.emit,
      {Map<String, Object>? extras})
      : extras = extras ?? {};

  final String model;
  final int inputTokens;
  final void Function(String event, Map<String, dynamic> data) emit;
  final Map<String, Object> extras;

  final content = <Map<String, dynamic>>[];
  final _tools = <int, _ToolCall>{};
  Map<String, dynamic>? _open;
  final _buffer = StringBuffer();
  var _pending = '';
  var _inThinkTag = false;
  var _started = false;
  var _sawText = false;
  String? _finish;
  Map? _usage;

  bool get started => _started;

  /// True once anything that counts as a reply has arrived.
  bool get hasOutput => _sawText || _tools.isNotEmpty;
  bool get finished => _finish != null;

  void _start() {
    if (_started) return;
    _started = true;
    emit('message_start', {
      'type': 'message_start',
      'message': _message(const [], null, {
        'input_tokens': inputTokens,
        'output_tokens': 0,
      }),
    });
  }

  Map<String, dynamic> _message(
          List content, String? stop, Map<String, dynamic> usage) =>
      {
        'id': 'msg_${shortId()}',
        'type': 'message',
        'role': 'assistant',
        'model': model,
        'content': content,
        'stop_reason': stop,
        'stop_sequence': null,
        'usage': usage,
      };

  void add(Map<String, dynamic> chunk) {
    if (chunk['usage'] is Map) _usage = chunk['usage'] as Map;
    final choices = chunk['choices'];
    if (choices is! List || choices.isEmpty) return;
    final choice = choices.first as Map;
    // Streaming responses use "delta", plain ones use "message".
    final delta = (choice['delta'] ?? choice['message']) as Map? ?? const {};

    final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
    if (reasoning is String && reasoning.isNotEmpty) {
      _write('thinking', reasoning);
    }
    final text = delta['content'];
    if (text is String && text.isNotEmpty) _text(text);

    final calls = delta['tool_calls'];
    if (calls is List) {
      for (var i = 0; i < calls.length; i++) {
        final call = calls[i] as Map;
        final function = call['function'] as Map? ?? const {};
        var index = call['index'] as int?;
        // Some gateways omit "index": a new name then starts a new call.
        index ??= function['name'] != null || _tools.isEmpty
            ? _tools.length
            : _tools.length - 1;
        final tool = _tools.putIfAbsent(index, _ToolCall.new);
        final name = function['name'];
        if (name is String && name.isNotEmpty) tool.name = name;
        final args = function['arguments'];
        if (args is String) tool.arguments.write(args);
        if (args is Map) tool.arguments.write(jsonEncode(args));
        tool.extra ??= call['extra_content'];
      }
    }
    final finish = choice['finish_reason'];
    if (finish is String && finish.isNotEmpty) _finish = finish;
  }

  /// Splits inline <think>...</think> reasoning out of the visible text.
  void _text(String chunk) {
    _pending += chunk;
    while (_pending.isNotEmpty) {
      final tag = _inThinkTag ? '</think>' : '<think>';
      // A <think> tag only counts before any visible text.
      final at = (!_inThinkTag && _sawText) ? -1 : _pending.indexOf(tag);
      final kind = _inThinkTag ? 'thinking' : 'text';
      if (at >= 0) {
        _write(kind, _pending.substring(0, at));
        _pending = _pending.substring(at + tag.length);
        _inThinkTag = !_inThinkTag;
        continue;
      }
      var keep = 0;
      if (_inThinkTag || !_sawText) {
        for (var n = min(tag.length - 1, _pending.length); n > 0; n--) {
          if (tag.startsWith(_pending.substring(_pending.length - n))) {
            keep = n;
            break;
          }
        }
      }
      _write(kind, _pending.substring(0, _pending.length - keep));
      _pending = _pending.substring(_pending.length - keep);
      break;
    }
  }

  void _write(String kind, String value) {
    if (value.isEmpty) return;
    // Whitespace before the first real text would become an empty text block.
    if (kind == 'text' && !_sawText && value.trim().isEmpty) return;
    _start();
    if (_open?['type'] != kind) {
      _close();
      _open = kind == 'text'
          ? {'type': 'text', 'text': ''}
          : {'type': 'thinking', 'thinking': '', 'signature': ''};
      emit('content_block_start', {
        'type': 'content_block_start',
        'index': content.length,
        'content_block': _open,
      });
    }
    if (kind == 'text') _sawText = true;
    _buffer.write(value);
    emit('content_block_delta', {
      'type': 'content_block_delta',
      'index': content.length,
      'delta': {'type': '${kind}_delta', kind: value},
    });
  }

  void _close() {
    final open = _open;
    if (open == null) return;
    emit('content_block_stop',
        {'type': 'content_block_stop', 'index': content.length});
    content.add({...open, open['type'] as String: _buffer.toString()});
    _buffer.clear();
    _open = null;
  }

  /// Emits the tail of the stream and returns the complete message.
  Map<String, dynamic> finish() {
    if (_pending.isNotEmpty) {
      _write(_inThinkTag ? 'thinking' : 'text', _pending);
      _pending = '';
    }
    _start();
    _close();
    for (final tool in _tools.values) {
      if (tool.name.isEmpty) continue;
      final id = shortId();
      if (tool.extra != null) extras[id] = tool.extra!;
      Map input = {};
      final raw = tool.arguments.toString().trim();
      if (raw.isNotEmpty) {
        try {
          input = jsonDecode(raw) as Map;
        } catch (_) {
          // Claude Code reports the schema error and the model retries.
          input = {'_invalid_json': raw};
        }
      }
      final index = content.length;
      emit('content_block_start', {
        'type': 'content_block_start',
        'index': index,
        'content_block': {
          'type': 'tool_use',
          'id': id,
          'name': tool.name,
          'input': {},
        },
      });
      emit('content_block_delta', {
        'type': 'content_block_delta',
        'index': index,
        'delta': {
          'type': 'input_json_delta',
          'partial_json': jsonEncode(input),
        },
      });
      emit('content_block_stop',
          {'type': 'content_block_stop', 'index': index});
      content.add(
          {'type': 'tool_use', 'id': id, 'name': tool.name, 'input': input});
    }
    final stop = content.any((b) => b['type'] == 'tool_use')
        ? 'tool_use'
        : _finish == 'length'
            ? 'max_tokens'
            : 'end_turn';
    final usage = <String, dynamic>{
      'input_tokens': _usage?['prompt_tokens'] ?? inputTokens,
      'output_tokens': _usage?['completion_tokens'] ??
          jsonEncode(content).length ~/ 4,
    };
    emit('message_delta', {
      'type': 'message_delta',
      'delta': {'stop_reason': stop, 'stop_sequence': null},
      'usage': usage,
    });
    emit('message_stop', {'type': 'message_stop'});
    return _message(content, stop, usage);
  }
}
