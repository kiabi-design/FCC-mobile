// End-to-end check of the proxy against a fake provider.
// Run: dart run tool/selftest.dart
import 'dart:convert';
import 'dart:io';

import '../lib/core/config.dart';
import '../lib/core/server.dart';

var failures = 0;
void check(String name, bool ok, [Object? detail]) {
  stdout.writeln('${ok ? 'ok  ' : 'FAIL'} $name ${ok ? '' : detail ?? ''}');
  if (!ok) failures++;
}

Future<void> main() async {
  final seen = <Map<String, dynamic>>[];
  final auth = <String?>[];
  var mode = 'text';

  final fake = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  fake.listen((r) async {
    final body = jsonDecode(await utf8.decoder.bind(r).join())
        as Map<String, dynamic>;
    seen.add(body);
    auth.add(r.headers.value('authorization'));
    final res = r.response;
    Future<void> fail(int status, String text) async {
      res.statusCode = status;
      res.write(text);
      await res.close();
    }

    if (mode == 'limit' && (body['max_tokens'] as int) > 8000) {
      return fail(400, 'max_tokens is too large');
    }
    if (mode == 'keys' && auth.last == 'Bearer bad') {
      return fail(429, 'slow down');
    }
    if (mode == 'down') return fail(503, 'down');
    res.headers.set('content-type', 'text/event-stream');
    void sse(Map<String, dynamic> delta, [String? finish]) => res.add(utf8
        .encode('data: ${jsonEncode({
              'choices': [
                {'delta': delta, 'finish_reason': finish}
              ]
            })}\n\n'));
    if (mode == 'tools') {
      sse({'reasoning_content': 'hmm'});
      sse({
        'tool_calls': [
          {
            'index': 0,
            'id': 'x',
            'function': {'name': 'Read', 'arguments': '{"path":'},
            'extra_content': {'sig': 'S'}
          },
          {
            'index': 1,
            'id': 'y',
            'function': {'name': 'Bash', 'arguments': '{}'}
          }
        ]
      });
      sse({
        'tool_calls': [
          {
            'index': 0,
            'function': {'arguments': '"a"}'}
          }
        ]
      });
      sse({}, 'tool_calls');
    } else if (mode == 'think') {
      for (final p in ['<th', 'ink>secret</thi', 'nk>Прив', 'ет <b']) {
        sse({'content': p});
      }
      sse({}, 'stop');
    } else if (mode == 'cut') {
      sse({'content': 'part'});
    } else if (mode == 'empty') {
      sse({}, 'stop');
    } else {
      sse({'content': 'Hello'});
      sse({}, 'stop');
    }
    if (mode != 'cut') res.write('data: [DONE]\n\n');
    await res.close();
  });

  final config = AppConfig(
    token: 't',
    port: 0,
    model: 'custom/m1',
    keys: {'custom': 'bad,good'},
    baseUrls: {'custom': 'http://127.0.0.1:${fake.port}'},
  );
  final proxy = ProxyServer(config, (_) {});
  await proxy.start();
  final client = HttpClient();

  Future<(int, String)> post(Map<String, dynamic> body,
      {String token = 't', String path = '/v1/messages'}) async {
    final r = await client
        .postUrl(Uri.parse('http://127.0.0.1:${proxy.port}$path?beta=true'));
    r.headers.set('authorization', 'Bearer $token');
    r.add(utf8.encode(jsonEncode(body)));
    final res = await r.close();
    return (res.statusCode, await utf8.decoder.bind(res).join());
  }

  final base = <String, dynamic>{
    'model': 'claude-sonnet-5',
    'max_tokens': 32000,
    'messages': [
      {'role': 'user', 'content': 'hi'}
    ],
  };

  var (status, text) = await post(base, token: 'wrong');
  check('auth', status == 401 && seen.isEmpty, status);

  (status, text) = await post(base);
  var json = jsonDecode(text) as Map;
  check('non-stream', (json['content'] as List).first['text'] == 'Hello', text);
  check('model routed', seen.last['model'] == 'm1');

  mode = 'tools';
  (status, text) = await post({
    ...base,
    'stream': true,
    'tools': [
      {
        'name': 'Read',
        'input_schema': {'type': 'object'}
      },
      {'type': 'web_search_20250305', 'name': 'web_search'},
    ],
  });
  final events = [
    for (final l in text.split('\n'))
      if (l.startsWith('data: ')) jsonDecode(l.substring(6)) as Map
  ];
  final starts = events
      .where((e) => e['type'] == 'content_block_start')
      .map((e) => e['content_block'] as Map)
      .toList();
  check(
      'block order',
      starts.map((b) => b['type']).join() == 'thinkingtool_usetool_use',
      starts);
  check(
      'tool args joined',
      events.any((e) =>
          (e['delta'] as Map?)?['partial_json'] == '{"path":"a"}'),
      text);
  check('stop reason',
      events.any((e) => (e['delta'] as Map?)?['stop_reason'] == 'tool_use'));
  check('server tool dropped', (seen.last['tools'] as List).length == 1);

  final id = starts[1]['id'];
  mode = 'text';
  await post({
    ...base,
    'system': [
      {'type': 'text', 'text': 'sys'}
    ],
    'messages': [
      {'role': 'user', 'content': 'go'},
      {
        'role': 'assistant',
        'content': [
          {'type': 'tool_use', 'id': id, 'name': 'Read', 'input': {}}
        ]
      },
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': 'note'},
          {'type': 'tool_result', 'tool_use_id': id, 'content': 'data'},
        ]
      },
    ],
  });
  final msgs = seen.last['messages'] as List;
  check('history order',
      msgs.map((m) => m['role']).join(',') == 'system,user,assistant,tool,user',
      msgs);
  check('extra_content replayed',
      msgs[2]['tool_calls'][0]['extra_content']?['sig'] == 'S');

  mode = 'think';
  (status, text) = await post(base);
  final content = (jsonDecode(text) as Map)['content'] as List;
  check(
      'think tags',
      content.length == 2 &&
          content[0]['thinking'] == 'secret' &&
          content[1]['text'] == 'Привет <b',
      content);

  mode = 'limit';
  (status, text) = await post(base);
  check('max_tokens retry', status == 200, text);

  mode = 'keys';
  (status, text) = await post(base);
  check('key rotation', status == 200 && auth.last == 'Bearer good', text);

  mode = 'down';
  (status, text) = await post({...base, 'stream': true});
  check('upstream error', status == 503 && text.contains('error'), text);

  mode = 'cut';
  (status, text) = await post({...base, 'stream': true});
  check('truncated stream', text.contains('event: error'), text);
  (status, text) = await post(base);
  check('truncated non-stream', status == 529, status);

  mode = 'empty';
  (status, text) = await post({...base, 'stream': true});
  check('empty reply', status == 529, status);

  (status, text) = await post(base, path: '/v1/messages/count_tokens');
  check('count_tokens', (jsonDecode(text) as Map)['input_tokens'] > 0, text);

  client.close(force: true);
  await proxy.stop();
  await fake.close(force: true);
  stdout.writeln(failures == 0 ? 'ALL OK' : '$failures FAILED');
  exit(failures == 0 ? 0 : 1);
}
