/// What a file tool is about to change, as lines starting with ' ', '-', '+'.
String diffOf(Object? tool, Map input) {
  final out = <String>[];
  switch (tool) {
    case 'Edit':
      _change(out, input['old_string'], input['new_string']);
    case 'MultiEdit':
      for (final e in (input['edits'] as List? ?? const []).whereType<Map>()) {
        _change(out, e['old_string'], e['new_string']);
      }
    case 'Write':
      _change(out, '', input['content']);
    case 'NotebookEdit':
      _change(out, '', input['new_source']);
  }
  if (out.length <= 400) return out.join('\n');
  return [...out.take(400), ' … ещё строк: ${out.length - 400}'].join('\n');
}

void _change(List<String> out, Object? before, Object? after) {
  List<String> lines(Object? text) =>
      text is String && text.isNotEmpty ? text.split('\n') : <String>[];
  final a = lines(before), b = lines(after);
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var end = 0;
  while (end < a.length - start &&
      end < b.length - start &&
      a[a.length - 1 - end] == b[b.length - 1 - end]) {
    end++;
  }
  // Two unchanged lines around the change are enough to place it.
  for (var i = start < 2 ? 0 : start - 2; i < start; i++) {
    out.add(' ${a[i]}');
  }
  for (var i = start; i < a.length - end; i++) {
    out.add('-${a[i]}');
  }
  for (var i = start; i < b.length - end; i++) {
    out.add('+${b[i]}');
  }
  for (var i = a.length - end; i < a.length && i < a.length - end + 2; i++) {
    out.add(' ${a[i]}');
  }
}
