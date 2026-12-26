import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'convert.dart';
import 'translate.dart';

class ApiError implements Exception {
  ApiError(this.status, this.message);
  final int status;
  final String message;

  String get type => switch (status) {
        400 => 'invalid_request_error',
        401 => 'authentication_error',
        403 => 'permission_error',
        404 => 'not_found_error',
        413 => 'request_too_large',
        429 => 'rate_limit_error',
        529 => 'overloaded_error',
        _ => 'api_error',
      };

  Map<String, dynamic> toJson() => {
        'type': 'error',
        'error': {'type': type, 'message': message},
      };

  @override
  String toString() => 'HTTP $status: $message';
}

/// Providers that expect earlier reasoning to be sent back with tool calls.
const _reasoningReplay = {'deepseek', 'kimi', 'kimi_code', 'zai', 'zai_api'};

class ProxyServer {
  ProxyServer(this.config, this.log);

  /// Read on every request, so settings apply without a restart
  /// (except port and LAN access).
  AppConfig config;
  final void Function(String) log;

  HttpServer? _server;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 30);
  final _extras = <String, Object>{};

  bool get running => _server != null;
  int? get port => _server?.port;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(
        config.lan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
        config.port);
    _server = server;
    server.listen((r) => unawaited(_handle(r)));
    log('Сервер слушает порт ${server.port}');
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
    log('Сервер остановлен');
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      if (request.method == 'HEAD' || request.method == 'OPTIONS') {
        await response.close();
        return;
      }
      if (path == '/' || path == '/health') {
        await _json(response, 200, {'status': 'healthy'});
        return;
      }
      _authorize(request);
      if (request.method == 'GET' && path == '/v1/models') {
        await _json(response, 200, _models());
      } else if (request.method == 'POST' &&
          path == '/v1/messages/count_tokens') {
        final body = await _body(request);
        await _json(response, 200, {'input_tokens': estimateTokens(body)});
      } else if (request.method == 'POST' && path == '/v1/messages') {
        await _messages(await _body(request), response);
      } else {
        throw ApiError(404, 'Unknown endpoint $path');
      }
    } catch (e) {
      final error = e is ApiError ? e : ApiError(500, '$e');
      log('$error');
      try {
        await _json(response, error.status, error.toJson());
      } catch (_) {
        // Client is already gone or the stream has started.
      }
    }
  }

  void _authorize(HttpRequest request) {
    final bearer = request.headers.value('authorization') ?? '';
    final given = request.headers.value('x-api-key') ??
        (bearer.startsWith('Bearer ') ? bearer.substring(7) : '');
    if (given != config.token) throw ApiError(401, 'Неверный токен прокси');
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    try {
      return jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
    } on FormatException {
      throw ApiError(400, 'Invalid JSON');
    }
  }

  Future<void> _json(HttpResponse response, int status, Object body) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.add(utf8.encode(jsonEncode(body)));
    await response.close();
  }

  Map<String, dynamic> _models() => {
        'data': [
          for (final ref in <String>{
            ...config.route('default'),
            config.opus,
            config.sonnet,
            config.haiku,
          })
            if (ref.trim().isNotEmpty)
              {
                'type': 'model',
                'id': ref.trim(),
                'display_name': ref.trim(),
                'created_at': '2026-01-01T00:00:00Z',
              },
        ],
        'has_more': false,
      };

  /// Model ids offered by a provider, for the picker in the UI.
  Future<List<String>> listModels(String provider) async {
    final base = config.baseUrlFor(provider);
    final request = await _client.getUrl(Uri.parse('$base/models'));
    final keys = config.keysFor(provider);
    if (keys.isNotEmpty) {
      request.headers.set('authorization', 'Bearer ${keys.first}');
    }
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw ApiError(response.statusCode, _short(text));
    }
    final data = (jsonDecode(text) as Map)['data'] as List;
    return data.map((m) => (m as Map)['id'] as String).toList()..sort();
  }

  String _short(String s) => s.length > 400 ? s.substring(0, 400) : s;

  /// Sends the request upstream, rotating keys and falling back to the next
  /// model. Nothing has been written to the client at this point.
  Future<(HttpClientResponse, HttpClientRequest)> _open(
      Map<String, dynamic> req) async {
    ApiError last = ApiError(400, 'Модель не настроена');
    for (final ref in config.route(req['model'] as String? ?? '')) {
      final slash = ref.indexOf('/');
      if (slash <= 0) {
        last = ApiError(400, 'Модель должна быть вида provider/model: "$ref"');
        continue;
      }
      final provider = ref.substring(0, slash);
      final base = config.baseUrlFor(provider);
      if (base.isEmpty) {
        last = ApiError(400, 'Неизвестный провайдер "$provider"');
        continue;
      }
      final body = toOpenAi(req,
          model: ref.substring(slash + 1),
          replayReasoning: _reasoningReplay.contains(provider),
          extras: _extras);
      body['stream'] = true;
      if (provider == 'gemini') _signToolCalls(body);
      body['stream_options'] = {'include_usage': true};
      final limit = body['max_tokens'];
      if (config.maxOutput > 0 && limit is int && limit > config.maxOutput) {
        body['max_tokens'] = config.maxOutput;
      }
      if (provider == 'openai_api' && body['max_tokens'] != null) {
        body['max_completion_tokens'] = body.remove('max_tokens');
      }

      final keys = config.keysFor(provider);
      for (final key in keys.isEmpty ? <String>[''] : keys) {
        // Up to three corrections for parameters a provider rejects.
        for (var attempt = 0; attempt < 4; attempt++) {
          try {
            final request = await _client
                .postUrl(Uri.parse('$base/chat/completions'));
            request.headers.contentType = ContentType.json;
            if (key.isNotEmpty) {
              request.headers.set('authorization', 'Bearer $key');
            }
            request.add(utf8.encode(jsonEncode(body)));
            final response =
                await request.close().timeout(const Duration(seconds: 180));
            if (response.statusCode == 200) {
              log('-> $ref');
              return (response, request);
            }
            final text = await utf8.decoder.bind(response).join();
            last = ApiError(response.statusCode, '$ref: ${_short(text)}');
            log('$last');
            if (response.statusCode == 400 && _correct(body, text)) continue;
          } on TimeoutException {
            last = ApiError(529, '$ref: провайдер не ответил вовремя');
          } on IOException catch (e) {
            last = ApiError(529, '$ref: $e');
          }
          break;
        }
      }
    }
    throw last;
  }

  /// Gemini rejects replayed tool calls without a thought signature. Signatures
  /// are lost on restart, so Google's documented placeholder stands in.
  void _signToolCalls(Map<String, dynamic> body) {
    for (final m in body['messages'] as List) {
      for (final call in (m as Map)['tool_calls'] as List? ?? const []) {
        (call as Map<String, dynamic>).putIfAbsent(
            'extra_content',
            () => {
                  'google': {
                    'thought_signature': 'skip_thought_signature_validator'
                  }
                });
      }
    }
  }

  bool _correct(Map<String, dynamic> body, String error) {
    final e = error.toLowerCase();
    if (e.contains('stream_options') && body.remove('stream_options') != null) {
      return true;
    }
    if (e.contains('max_tokens') || e.contains('max_completion_tokens')) {
      for (final field in ['max_tokens', 'max_completion_tokens']) {
        final value = body[field];
        if (value is int && value > 4096) {
          body[field] = value ~/ 2;
          return true;
        }
      }
    }
    if (e.contains('reasoning_content')) {
      var changed = false;
      for (final m in body['messages'] as List) {
        if ((m as Map).remove('reasoning_content') != null) changed = true;
      }
      return changed;
    }
    return false;
  }

  Future<void> _messages(
      Map<String, dynamic> req, HttpResponse response) async {
    final streaming = req['stream'] == true;
    final (upstream, upstreamRequest) = await _open(req);

    var clientGone = false;
    var headersSent = false;
    final out = StringBuffer();
    final translator = Translator(
      req['model'] as String? ?? 'unknown',
      estimateTokens(req),
      (event, data) {
        if (streaming) {
          out.write('event: $event\ndata: ${jsonEncode(data)}\n\n');
        }
      },
      extras: _extras,
    );

    void send() {
      if (!streaming || clientGone || out.isEmpty) return;
      if (!headersSent) {
        headersSent = true;
        response.bufferOutput = false;
        response.headers
          ..set('content-type', 'text/event-stream; charset=utf-8')
          ..set('cache-control', 'no-cache');
      }
      response.add(utf8.encode(out.toString()));
      out.clear();
    }

    unawaited(response.done.then((_) {}, onError: (_) {
      clientGone = true;
      upstreamRequest.abort();
    }));

    // Keeps the client connection alive while a slow model is thinking.
    final ping = Timer.periodic(const Duration(seconds: 10), (_) {
      if (headersSent) {
        out.write('event: ping\ndata: {"type":"ping"}\n\n');
        send();
      }
    });

    try {
      final lines = upstream
          .timeout(const Duration(seconds: 300))
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      final plain = StringBuffer();
      var done = false;
      await for (final line in lines) {
        if (clientGone) break;
        if (line.startsWith('data:')) {
          final data = line.substring(5).trim();
          if (data == '[DONE]') {
            done = true;
            break;
          }
          final chunk = jsonDecode(data) as Map<String, dynamic>;
          if (chunk['error'] != null) {
            throw ApiError(529, _short(jsonEncode(chunk['error'])));
          }
          translator.add(chunk);
          send();
        } else if (!line.startsWith(':') && !line.startsWith('event:')) {
          plain.write(line);
        }
      }
      // A provider that ignored "stream": true.
      final rest = plain.toString().trim();
      if (rest.startsWith('{')) {
        translator.add(jsonDecode(rest) as Map<String, dynamic>);
      }
      if (clientGone) return;
      if (!done && !translator.finished) {
        throw ApiError(529, 'Поток провайдера оборвался');
      }
      if (!translator.hasOutput) {
        throw ApiError(529, 'Модель вернула пустой ответ');
      }
      final message = translator.finish();
      if (streaming) {
        send();
        await response.close();
      } else {
        await _json(response, 200, message);
      }
    } catch (e) {
      upstreamRequest.abort();
      if (clientGone) return;
      final error = e is ApiError ? e : ApiError(529, 'Ошибка потока: $e');
      if (!headersSent) throw error;
      log('$error');
      out.write('event: error\ndata: ${jsonEncode(error.toJson())}\n\n');
      send();
      await response.close();
    } finally {
      ping.cancel();
    }
  }
}
