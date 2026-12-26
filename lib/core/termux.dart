import 'dart:io';

import 'bridge_script.dart';

/// Runs in Termux. $1 bridge, $2 proxy URL, $3 token, $4 [_start].
/// Claude Code may live in Termux itself or in the Ubuntu inside it.
const _launcher = r'''
exec > "$HOME/fcc-bridge.log" 2>&1
export PATH="$HOME/.local/bin:$PATH"
command -v termux-wake-lock >/dev/null && termux-wake-lock
pkill -f '^[^ ]*python[0-9.]* [^ ]*fcc-bridge\.py' || true
if command -v claude >/dev/null; then
  exec bash -c "$4" fcc "$1" "$2" "$3"
fi
exec proot-distro login ubuntu -- bash -c "$4" fcc "$1" "$2" "$3"
''';

/// Runs where claude is installed.
const _start = r'''
export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$PATH"
for d in "$HOME"/.nvm/versions/node/*/bin; do [ -d "$d" ] && PATH="$PATH:$d"; done
export ANTHROPIC_BASE_URL="$2" ANTHROPIC_AUTH_TOKEN="$3"
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
export CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1
command -v python3 >/dev/null || pkg install -y python || apt-get install -y python3
[ -f "$HOME/.claude.json" ] || echo '{"hasCompletedOnboarding":true}' > "$HOME/.claude.json"
printf '%s' "$1" > "$HOME/fcc-bridge.py"
mkdir -p "$HOME/project" && cd "$HOME/project" && exec python3 "$HOME/fcc-bridge.py"
''';

/// One-time permission on the Termux side.
const termuxSetup = "mkdir -p ~/.termux && "
    "echo 'allow-external-apps=true' >> ~/.termux/termux.properties && "
    "termux-reload-settings";

List<String> bridgeArguments(int proxyPort, String token) => [
      '-c',
      _launcher,
      'fcc',
      bridgeScript,
      'http://127.0.0.1:$proxyPort',
      token,
      _start,
    ];

/// Ends the bridge and any claude it started. [c] keeps pkill off this shell.
const stopArguments = [
  '-c',
  r'''
pkill -f '^[^ ]*python[0-9.]* [^ ]*fcc-bridge\.py'
pkill -f '[c]laude.* -p --output-format stream-json'
command -v termux-wake-unlock >/dev/null && termux-wake-unlock
true
''',
];

/// True if a bridge that accepts our token is listening.
Future<bool> bridgeAlive(String token,
    {String host = '127.0.0.1', int port = 8083}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request =
        await client.postUrl(Uri.parse('http://$host:$port/ping'));
    request.headers.set('authorization', 'Bearer $token');
    request.contentLength = 0;
    final response =
        await request.close().timeout(const Duration(seconds: 2));
    // The bridge knows only /chat: 404 means the token was accepted.
    return response.statusCode == 404;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
