import 'package:flutter/material.dart';

class ModelDialog extends StatefulWidget {
  const ModelDialog(this.models, {super.key});
  final List<String> models;

  @override
  State<ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<ModelDialog> {
  var query = '';

  @override
  Widget build(BuildContext context) {
    final found = widget.models
        .where((m) => m.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Dialog(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          TextField(
            decoration: const InputDecoration(labelText: 'Поиск'),
            onChanged: (v) => setState(() => query = v),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: found.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(found[i]),
                onTap: () => Navigator.pop(context, found[i]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
