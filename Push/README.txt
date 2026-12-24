Папка Push — интерактивная отправка OpenDeck Music на GitHub
======================================================================

Настроено под аккаунт GitHub: GamerNamless
Целевой репозиторий:          https://github.com/GamerNamless/OpenDeckMusic (public)

Файлы в этой папке:
1. Push_To_GitHub.bat / Publish_Release_To_GitHub.bat
   Двойной клик открывает удобное интерактивное меню выбора:
     [1] Только отправить код в main (без релиза)
     [2] Мини-обновление / Patch (авто-поднятие 1.7.0 -> 1.7.1 + GitHub Release)
     [3] Минорный релиз / Minor  (авто-поднятие 1.7.0 -> 1.8.0 + GitHub Release)
     [4] Крупный релиз / Major   (авто-поднятие 1.7.0 -> 2.0.0 + GitHub Release)
     [5] Пре-релиз / Бета        (Pre-release тег vX.Y.Z-beta.1)
     [6] Указать тег вручную

   Перед публикацией релиза скрипт автоматически обновляет версию в
   pubspec.yaml, update_checker.dart и install_helper.ps1, предлагает
   пересобрать свежий Windows Portable ZIP и прикрепляет его к релизу.

2. push_to_github.ps1
   Основной PowerShell-скрипт. Поддерживает флаги для автоматизации:
   -Interactive     — открыть интерактивное меню выбора типа релиза
   -ReleaseType     — code | mini | minor | major | beta | custom
   -PreRelease      — пометить релиз на GitHub как бета (pre-release)
   -RebuildZip      — автоматически пересобрать Release ZIP перед публикацией
   -ReleaseNotes    — описание изменений релиза
   -DryRun          — пробный прогон без отправки
   -RunChecks       — запустить flutter analyze перед отправкой
