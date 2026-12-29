Папка Push — отправка OpenDeck Music и облачная сборка на GitHub
======================================================================

Настроено под аккаунт GitHub: GamerNamless
Целевой репозиторий:          https://github.com/GamerNamless/OpenDeckMusic (public)

Файлы в этой папке:
1. Build_Cloud_Release.bat / build_cloud_release.ps1
   Запуск полной облачной сборки через GitHub Actions для всех платформ
   (Windows, Android APK, Linux, macOS, iOS) одним двойным кликом:
     - при наличии локальных правок коммитит их и отправляет в main;
     - ставит/обновляет тег vX.Y.Z по текущей версии из pubspec.yaml;
     - запускает workflow release.yml на GitHub и отслеживает прогресс
       (при закрытии окна сборка в облаке всё равно продолжится);
     - все собранные файлы автоматически прикрепляются к GitHub Release.
   Дополнительные флаги build_cloud_release.ps1:
     -BumpMini           — поднять patch-версию (1.8.1 -> 1.8.2) перед сборкой
     -BumpMinor          — поднять minor-версию (1.8.1 -> 1.9.0) перед сборкой
     -Tag vX.Y.Z         — указать тег вручную
     -Watch              — ждать завершения сборки в консоли
     -DownloadArtifacts  — после завершения скачать артефакты в Release\cloud\
     -SkipAnalyze        — пропустить локальный flutter analyze
     -DryRun             — пробный прогон без отправки

2. Push_To_GitHub.bat / Publish_Release_To_GitHub.bat
   Двойной клик открывает интерактивное меню выбора:
     [1] Только отправить код в main (без релиза)
     [2] Мини-обновление / Patch (авто-поднятие X.Y.Z -> X.Y.Z+1 + GitHub Release)
     [3] Минорный релиз / Minor  (авто-поднятие X.Y.Z -> X.Y+1.0 + GitHub Release)
     [4] Крупный релиз / Major   (авто-поднятие X.Y.Z -> X+1.0.0 + GitHub Release)
     [5] Пре-релиз / Бета        (Pre-release тег vX.Y.Z-beta.1)
     [6] Указать тег вручную

3. push_to_github.ps1
   Основной PowerShell-скрипт публикации. Поддерживает флаги:
   -Interactive     — открыть интерактивное меню выбора типа релиза
   -ReleaseType     — code | mini | minor | major | beta | custom
   -PreRelease      — пометить релиз на GitHub как бета (pre-release)
   -RebuildZip      — автоматически пересобрать Windows Release ZIP перед публикацией
   -BuildAllCloud   — отправить тег vX.Y.Z для облачной сборки всех платформ
   -ReleaseNotes    — описание изменений релиза
   -DryRun          — пробный прогон без отправки
   -RunChecks       — запустить flutter analyze перед отправкой
