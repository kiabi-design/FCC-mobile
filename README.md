# FCC Android

Android-порт прокси из [Alishahryar1/free-claude-code](https://github.com/Alishahryar1/free-claude-code)
(© 2026 Ali Khokhar, AGPL-3.0). Это изменённая версия: ядро переписано на Dart.
Лицензия та же — AGPL-3.0, см. `LICENSE`. Проект не связан с Anthropic.

## Сборка в GitHub Actions

1. Создайте репозиторий и загрузите **содержимое** этой папки в корень.
2. Проверьте, что есть файл `.github/workflows/build.yml`. Если папка `.github`
   не загрузилась (она скрытая), создайте файл вручную: Add file → Create new file,
   имя `.github/workflows/build.yml`, вставьте текст из архива.
3. Вкладка Actions → Build APK → после сборки скачайте артефакт `fcc-android-apk`,
   внутри `app-release.apk`.

APK подписан отладочным ключом, который на каждом прогоне новый. Перед установкой
следующей сборки старую придётся удалить (настройки пропадут).

## Использование

1. Настройки: провайдер, API-ключ, модель → Сохранить.
2. Сервер: включить.
3. Подключить: выполнить команды в Termux.

## Что перенесено

- `/v1/messages` (потоковый и обычный), `count_tokens`, `/v1/models`
- инструменты, картинки, reasoning и `<think>`
- ротация ключей, запасные модели, маршрутизация Opus/Sonnet/Haiku
- OpenAI-совместимые провайдеры и свой Base URL

## Чего нет

Веб-админка, Codex и другие агенты кроме клиентов Anthropic Messages, боты
Discord/Telegram, голос, веб-поиск (серверные инструменты), OAuth-провайдеры
(ChatGPT, Copilot), Azure, Vertex, RTK/Headroom, повторы с паузами и rate limit.
