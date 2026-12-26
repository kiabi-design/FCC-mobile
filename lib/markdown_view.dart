import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/markdown.dart';

class MarkdownView extends StatelessWidget {
  const MarkdownView(this.source, {super.key});
  final String source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    Widget rich(String text, [TextStyle? style]) => SelectableText.rich(
          TextSpan(style: style, children: [
            for (final s in parseSpans(text))
              TextSpan(
                text: s.text,
                style: TextStyle(
                  fontWeight: s.bold ? FontWeight.bold : null,
                  fontFamily: s.code ? 'monospace' : null,
                  backgroundColor:
                      s.code ? theme.colorScheme.surfaceContainerHighest : null,
                ),
              ),
          ]),
        );

    Widget code(String text, {bool copy = true}) => Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(text,
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 12)),
                ),
                if (copy)
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      icon: const Icon(Icons.copy, size: 16),
                      tooltip: 'Копировать',
                      onPressed: () => unawaited(
                          Clipboard.setData(ClipboardData(text: text))),
                    ),
                  ),
              ]),
        );

    Widget block(Block b) {
      switch (b.kind) {
        case 'code':
          return code(b.text);
        case 'table':
          return code(b.text, copy: false);
        case 'heading':
          return Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: rich(
                b.text,
                b.level < 3
                    ? theme.textTheme.titleLarge
                    : theme.textTheme.titleMedium),
          );
        case 'item':
          return Padding(
            padding: EdgeInsets.only(left: 4 + 16.0 * b.level, top: 2),
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 22, child: Text(b.marker)),
              Expanded(child: rich(b.text)),
            ]),
          );
        default:
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: rich(b.text),
          );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final b in parseBlocks(source)) block(b)],
    );
  }
}
