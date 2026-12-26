/// A small Markdown subset: enough for coding agent replies.
class Block {
  Block(this.kind, this.text, {this.level = 0, this.marker = ''});
  final String kind; // text | heading | item | code | table
  final String text;
  final int level;
  final String marker;
}

class Span {
  Span(this.text, {this.bold = false, this.code = false});
  final String text;
  final bool bold, code;
}

List<Block> parseBlocks(String source) {
  final blocks = <Block>[];
  final paragraph = <String>[];
  final raw = <String>[];
  var inCode = false;

  void flush() {
    if (paragraph.isNotEmpty) {
      blocks.add(Block('text', paragraph.join('\n')));
      paragraph.clear();
    }
  }

  void flushTable() {
    if (raw.isNotEmpty) {
      blocks.add(Block('table', raw.join('\n')));
      raw.clear();
    }
  }

  for (final line in source.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('```')) {
      if (inCode) {
        blocks.add(Block('code', raw.join('\n')));
        raw.clear();
      } else {
        flush();
        flushTable();
      }
      inCode = !inCode;
      continue;
    }
    if (inCode) {
      raw.add(line);
      continue;
    }
    if (trimmed.startsWith('|')) {
      flush();
      raw.add(trimmed);
      continue;
    }
    flushTable();
    final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(trimmed);
    final item = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(line);
    if (trimmed.isEmpty) {
      flush();
    } else if (heading != null) {
      flush();
      blocks.add(Block('heading', heading[2]!, level: heading[1]!.length));
    } else if (item != null) {
      flush();
      final marker = item[2]!;
      blocks.add(Block('item', item[3]!,
          level: item[1]!.length ~/ 2,
          marker: marker.length == 1 ? '•' : marker));
    } else {
      paragraph.add(line);
    }
  }
  // A code block that is still streaming has no closing fence yet.
  if (inCode) {
    blocks.add(Block('code', raw.join('\n')));
    raw.clear();
  }
  flush();
  flushTable();
  return blocks;
}

List<Span> parseSpans(String text) {
  final spans = <Span>[];
  var last = 0;
  for (final m in RegExp(r'`([^`\n]+)`|\*\*([^\n]+?)\*\*').allMatches(text)) {
    if (m.start > last) spans.add(Span(text.substring(last, m.start)));
    spans.add(m[1] != null
        ? Span(m[1]!, code: true)
        : Span(m[2]!, bold: true));
    last = m.end;
  }
  if (last < text.length) spans.add(Span(text.substring(last)));
  return spans;
}
