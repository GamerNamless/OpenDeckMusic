Папка Push — отправка OpenDeck Music в публичный репозиторий GitHub
======================================================================

Настроено под аккаунт GitHub: GamerNamless
Целевой репозиторий:          https://github.com/GamerNamless/OpenDeckMusic (public)

Файлы в этой папке:
1. Push_To_GitHub.bat
   Двойной клик -> проверяет авторизацию gh, прогоняет проверку безопасности
   (блокирует секреты, бэкапы ZIP, Rust target/ и файлы > 50 МБ), при первом
   запуске автоматически создаёт ПУБЛИЧНЫЙ репозиторий GamerNamless/OpenDeckMusic
   и пушит весь исходный код в ветку main.

2. Publish_Release_To_GitHub.bat
   Двойной клик -> пушит код и дополнительно публикует GitHub Release (например v1.0.0)
   с прикреплённым портативным архивом из Release\installers\OpenDeckMusic-1.0.0-Windows-x64-Portable.zip,
   чтобы встроенная проверка обновлений в Настройках видела актуальный релиз.

3. push_config.json
   Конфиг с именем владельца (owner), названием репозитория (repo),
   видимостью (public), веткой (main) и флагом runChecksBeforePush.

4. push_to_github.ps1
   Основной PowerShell-скрипт. Поддерживает флаги:
   -DryRun          — пробный прогон без создания репозитория и отправки
   -RunChecks       — запустить flutter analyze перед отправкой
   -CommitMessage   — своё сообщение коммита
   -PublishRelease  — также выгрузить ZIP-релиз в GitHub Releases

5. logs\
   Логи каждого запуска пуша (исключены из Git через .gitignore).
