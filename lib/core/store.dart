import 'dart:convert';
import 'dart:io';

/// Saved chats, one JSON file each.
class ChatStore {
  ChatStore(String path) : _dir = Directory(path)..createSync(recursive: true);
  final Directory _dir;

  File _file(String id) => File('${_dir.path}/$id.json');

  /// Newest first. Damaged files are skipped.
  List<Map<String, dynamic>> list() {
    final chats = <Map<String, dynamic>>[];
    for (final file in _dir.listSync().whereType<File>()) {
      if (!file.path.endsWith('.json')) continue;
      try {
        chats.add(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
      } catch (_) {}
    }
    int updated(Map c) => c['updated'] as int? ?? 0;
    return chats..sort((a, b) => updated(b).compareTo(updated(a)));
  }

  void save(Map<String, dynamic> chat) {
    // Write aside and rename, so a killed process cannot truncate a chat.
    final temp = File('${_dir.path}/${chat['id']}.tmp')
      ..writeAsStringSync(jsonEncode(chat));
    temp.renameSync(_file(chat['id'] as String).path);
  }

  void delete(String id) {
    final file = _file(id);
    if (file.existsSync()) file.deleteSync();
  }
}
