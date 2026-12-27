// End-to-end check of the proxy against a fake provider.
// Run: dart run tool/selftest.dart
import 'dart:convert';
import 'dart:io';

import '../lib/core/bridge_script.dart';
import '../lib/core/chat.dart';
import '../lib/core/config.dart';
import '../lib/core/markdown.dart';
import '../lib/core/progress.dart';
import '../lib/core/server.dart';
import '../lib/core/store.dart';
import '../lib/core/update.dart';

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
  await chatTest();
  await updateTest();
  await proxy.stop();
  await fake.close(force: true);
  stdout.writeln(failures == 0 ? 'ALL OK' : '$failures FAILED');
  exit(failures == 0 ? 0 : 1);
}

/// Real bridge script and chat client, with a stand-in for the claude binary.
Future<void> chatTest() async {
  final dir = await Directory.systemTemp.createTemp('fcc');
  final bridge = File('${dir.path}/bridge.py')..writeAsStringSync(bridgeScript);
  final claude = File('${dir.path}/claude')..writeAsStringSync(r"""#!/usr/bin/env python3
import json, sys, time
prompt = sys.stdin.read()
def out(o): print(json.dumps(o), flush=True)
out({"type": "system", "session_id": "abcdef12-3456"})
if prompt == "slow":
    time.sleep(60)
out({"type": "assistant", "message": {"content": [
    {"type": "tool_use", "id": "t1", "name": "Read", "input": {"file_path": "a.txt"}}]}})
out({"type": "stream_event", "event": {"delta": {"type": "text_delta", "text": " ".join(sys.argv[1:])}}})
out({"type": "result", "is_error": False, "result": "x"})
""");
  await Process.run('chmod', ['+x', claude.path]);
  const port = 18083;
  final process = await Process.start('python3', [bridge.path], environment: {
    'ANTHROPIC_AUTH_TOKEN': 't',
    'CLAUDE_BIN': claude.path,
    'FCC_BRIDGE_PORT': '$port',
  });
  await process.stdout.first;

  final chat = Chat('t', () {}, port: port);
  await chat.send('hi');
  check('chat reply', chat.items.map((i) => i.kind).join() == 'usertoolreply',
      chat.items.map((i) => i.text).toList());
  check('read-only flags', chat.items.last.text.contains('--disallowedTools'));
  chat.mode = 'full';
  await chat.send('again');
  check('resume + full access',
      chat.items.last.text.contains('--resume abcdef12-3456') &&
          chat.items.last.text.contains('acceptEdits'));

  final pending = chat.send('slow');
  await Future<void>.delayed(const Duration(seconds: 1));
  chat.stop();
  await pending;
  await Future<void>.delayed(const Duration(seconds: 6));
  await chat.send('hi');
  check('stop frees the bridge', chat.items.last.kind == 'reply',
      chat.items.last.text);

  final store = ChatStore('${dir.path}/chats');
  chat.reset();
  chat.store = store;
  chat.model = 'groq/llama';
  await chat.send('remember me\nsecond line');
  check('model flag', chat.items.last.text.contains('--model groq/llama'));
  final saved = store.list().single;
  check('history title', saved['title'] == 'remember me', saved);
  final restored = Chat('t', () {}, port: port)..store = store;
  restored.open(saved);
  check(
      'history restored',
      restored.items.length == chat.items.length &&
          restored.session == 'abcdef12-3456' &&
          restored.model == 'groq/llama' &&
          restored.mode == 'read');
  restored.rename(saved, 'new name');
  check('rename', store.list().single['title'] == 'new name');
  restored.delete(restored.id);
  check('delete', store.list().isEmpty && restored.items.isEmpty);

  final md = parseBlocks('# T\n\ntext **b**\n- one\n2. two\n```\ncode\n# no');
  check('markdown blocks',
      md.map((b) => b.kind).join(',') == 'heading,text,item,item,code', md.map((b) => b.kind));
  check('markdown spans',
      parseSpans('a `x` **y**').map((s) => s.text).join('|') == 'a |x| |y');

  final progress = TaskProgress()..start('task');
  progress.tool({
    'name': 'TaskCreate',
    'id': 'a',
    'input': {'subject': 'one'}
  });
  progress.result({'tool_use_id': 'a', 'content': 'Task #1 created'});
  progress.tool({
    'name': 'TaskUpdate',
    'input': {'taskId': '1', 'status': 'completed'}
  });
  progress.tool({
    'name': 'Bash',
    'input': {'command': 'ls', 'description': 'List files'}
  });
  check('progress plan', progress.done == 1 && progress.plan.length == 1);
  check('progress action', progress.current == 'List files');
  check('elapsed label',
      elapsedLabel(const Duration(seconds: 98)) == '1 мин 38 с');

  final bad = Chat('wrong', () {}, port: port);
  await bad.send('hi');
  check('bridge auth', bad.items.last.kind == 'error');
  process.kill();
  await dir.delete(recursive: true);
}

Future<void> updateTest() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final base = 'http://127.0.0.1:${server.port}';
  server.listen((r) async {
    if (r.uri.path == '/app.apk') {
      r.response.write('APKDATA');
    } else {
      r.response.write(jsonEncode({
        'tag_name': 'v1.10.0',
        'body': 'notes',
        'assets': [
          {'name': 'app.apk', 'size': 7, 'browser_download_url': '$base/app.apk'}
        ],
      }));
    }
    await r.response.close();
  });
  check('version compare',
      isNewer('v1.10.0', '1.9.9') && !isNewer('v1.0.0', '1.0.0'));
  final found = await findUpdate('a/b', '1.9.0', api: base);
  check('update found', found?.version == '1.10.0');
  check('no update when current',
      await findUpdate('a/b', '1.10.0', api: base) == null);
  final file = File('${Directory.systemTemp.path}/fcc-update.apk');
  await download(found!, file, (_) {});
  check('download', file.readAsStringSync() == 'APKDATA');
  file.deleteSync();
  await server.close(force: true);
}
