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

## Релизы и обновления

1. Один раз: Settings → Secrets and variables → Actions → New repository secret.
   Добавьте `KEYSTORE_BASE64` и `KEYSTORE_PASSWORD`. Ключ в репозиторий не загружайте.
2. Репозиторий должен быть публичным, иначе приложение не увидит релизы.
3. Новая версия: Releases → Draft a new release → новый тег вида `v1.0.0` → Publish.
   Actions соберёт APK и прикрепит его к релизу.

Приложение проверяет релизы при запуске и каждые 6 часов, пока процесс жив.

## Использование

1. Настройки: провайдер, API-ключ, модель → Сохранить.
2. Сервер: включить.
3. Подключить: выполнить команды в Termux.
4. Чат: запустить мост (шаг 5) и писать в приложении. История чата не сохраняется
   после закрытия процесса приложения.

## Что перенесено

- `/v1/messages` (потоковый и обычный), `count_tokens`, `/v1/models`
- инструменты, картинки, reasoning и `<think>`
- ротация ключей, запасные модели, маршрутизация Opus/Sonnet/Haiku
- OpenAI-совместимые провайдеры и свой Base URL

## Чего нет

Веб-админка, Codex и другие агенты кроме клиентов Anthropic Messages, боты
Discord/Telegram, голос, веб-поиск (серверные инструменты), OAuth-провайдеры
(ChatGPT, Copilot), Azure, Vertex, RTK/Headroom, повторы с паузами и rate limit.
