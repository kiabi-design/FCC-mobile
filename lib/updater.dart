import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/update.dart';

/// Both are set by the build workflow.
const appVersion = String.fromEnvironment('VERSION', defaultValue: '0.0.0');
const appRepo = String.fromEnvironment('REPO');

class Updater extends ChangeNotifier {
  Updater(this.platform);
  final MethodChannel platform;

  Release? release;
  double? progress;
  String status = '';
  String _announced = '';

  void start() {
    unawaited(check());
    Timer.periodic(const Duration(hours: 6), (_) => unawaited(check()));
  }

  void fail(String message) {
    progress = null;
    status = message;
    notifyListeners();
  }

  Future<void> check({bool manual = false}) async {
    if (appRepo.isEmpty || progress != null) return;
    try {
      release = await findUpdate(appRepo, appVersion);
      status = manual && release == null ? 'Обновлений нет' : '';
      final found = release;
      if (found != null && found.version != _announced) {
        _announced = found.version;
        await platform.invokeMethod('notifyUpdate', found.version);
      }
    } catch (e) {
      if (manual) status = 'Не удалось проверить: $e';
    }
    notifyListeners();
  }

  Future<void> install() async {
    final found = release;
    if (found == null || progress != null) return;
    progress = 0;
    status = '';
    notifyListeners();
    try {
      final dir = await platform.invokeMethod<String>('cacheDir');
      final file = File('$dir/update.apk');
      await download(found, file, (value) {
        progress = value;
        notifyListeners();
      });
      final result =
          await platform.invokeMethod<String>('install', file.path);
      if (result == 'permission') {
        status = 'Разрешите установку для этого приложения, '
            'вернитесь и нажмите «Обновить» ещё раз';
      }
    } catch (e) {
      status = 'Ошибка обновления: $e';
    }
    progress = null;
    notifyListeners();
  }
}

class UpdateBanner extends StatelessWidget {
  const UpdateBanner(this.updater, {super.key});
  final Updater updater;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final release = updater.release;
        if (release == null) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.all(8),
          child: Column(children: [
            ListTile(
              title: Text('Доступна версия ${release.version}'),
              subtitle: Text(
                  updater.status.isEmpty ? release.notes : updater.status,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis),
              trailing: FilledButton(
                onPressed: updater.progress == null ? updater.install : null,
                child: const Text('Обновить'),
              ),
            ),
            if (updater.progress != null)
              LinearProgressIndicator(value: updater.progress),
          ]),
        );
      },
    );
  }
}
