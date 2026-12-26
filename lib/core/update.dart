import 'dart:convert';
import 'dart:io';

class Release {
  Release(this.version, this.apkUrl, this.size, this.notes);
  final String version, apkUrl, notes;
  final int size;
}

/// Compares "1.2.3" style versions; a leading "v" is ignored.
bool isNewer(String candidate, String current) {
  List<int> parse(String v) => v
      .replaceFirst(RegExp('^v'), '')
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final a = parse(candidate), b = parse(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// The latest GitHub release of [repo] if it is newer and carries an APK.
Future<Release?> findUpdate(String repo, String current,
    {String api = 'https://api.github.com'}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request =
        await client.getUrl(Uri.parse('$api/repos/$repo/releases/latest'));
    request.headers
      ..set('accept', 'application/vnd.github+json')
      ..set('user-agent', 'fcc-android');
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode == 404) return null; // No releases yet.
    if (response.statusCode != 200) {
      throw HttpException('GitHub ответил ${response.statusCode}');
    }
    final json = jsonDecode(text) as Map;
    final tag = json['tag_name'] as String;
    if (!isNewer(tag, current)) return null;
    for (final asset in json['assets'] as List) {
      if (((asset as Map)['name'] as String).endsWith('.apk')) {
        return Release(
            tag.replaceFirst(RegExp('^v'), ''),
            asset['browser_download_url'] as String,
            asset['size'] as int,
            json['body'] as String? ?? '');
      }
    }
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<void> download(
    Release release, File target, void Function(double) progress) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final request = await client.getUrl(Uri.parse(release.apkUrl));
    request.headers.set('user-agent', 'fcc-android');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw HttpException('Скачивание: ответ ${response.statusCode}');
    }
    final sink = target.openWrite();
    var received = 0;
    var shown = 0.0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        received += chunk.length;
        final done = received / release.size;
        if (done - shown >= 0.01) progress(shown = done);
      }
    } finally {
      await sink.close();
    }
    if (received != release.size) {
      throw const HttpException('Файл скачался не полностью');
    }
  } finally {
    client.close(force: true);
  }
}
