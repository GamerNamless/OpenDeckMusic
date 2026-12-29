# 📘 OpenDeck Music — Полное техническое руководство разработчика

> Актуально для версии **2.0.1** (единая кодовая база **Flutter + Pure-Rust DSP** для **Windows, Android, Linux, macOS, iOS**).

---

## 📑 Оглавление

1. [Общая архитектура и стек технологий](#1-общая-архитектура-и-стек-технологий)
2. [Дерево проекта и назначение всех папок](#2-дерево-проекта-и-назначение-всех-папок)
3. [Ядро (`kernel/`) и плагинная модель (Cordis-style)](#3-ядро-kernel-и-плагинная-модель-cordis-style)
4. [Справочник всех встроенных плагинов (`plugins/`)](#4-справочник-всех-встроенных-плагинов-plugins)
5. [Основное приложение (`lib/`) — послойный разбор](#5-основное-приложение-lib--послойный-разбор)
   - [5.1. Точка входа и маршрутизация (`main.dart`, `app.dart`, `core/router/`)](#51-точка-входа-и-маршрутизация)
   - [5.2. DI, логирование и автообновления (`core/`)](#52-di-логирование-и-автообновления)
   - [5.3. База данных Isar и репозитории (`data/`)](#53-база-данных-isar-и-репозитории)
   - [5.4. Сценарии использования (`domain/usecases/`)](#54-сценарии-использования)
   - [5.5. Аудиоплеер, очередь, история и стриминг (`features/player/`, `features/queue/`)](#55-аудиоплеер-очередь-история-и-стриминг)
   - [5.6. Авторизация и хранилище токенов (`features/auth/`)](#56-авторизация-и-хранилище-токенов)
   - [5.7. Экраны UI: Волна, Коллекция, Медиатека, Стример, Плагины, Настройки](#57-экраны-ui)
   - [5.8. Кастомизация внешнего вида и круговой выбор цвета (`ColorWheel`)](#58-кастомизация-внешнего-вида-и-круговой-выбор-цвета)
6. [Нативное аудио-ядро на Rust (`native/rust_audio_engine/`)](#6-нативное-аудио-ядро-на-rust)
7. [Платформенная часть: Windows (Win32 / GDI+) и Android (Kotlin / ExoPlayer)](#7-платформенная-часть-windows-и-android)
8. [Как добавить новый источник музыки или плагин](#8-как-добавить-новый-источник-музыки-или-плагин)
9. [Сборка, тестирование, папка `Release/` и публикация в GitHub (`Push/`)](#9-сборка-тестирование-release-и-push)
10. [Типовые проблемы и где их чинить](#10-типовые-проблемы-и-где-их-чинить)

---

## 1. Общая архитектура и стек технологий

Приложение построено как **Dart Pub Workspace** (`workspace:` в корневом `pubspec.yaml`), где ядро (`kernel/`) и каждый модуль (`plugins/*`) оформлены как отдельные локальные пакеты, а сам клиент на Flutter связывает их через **Riverpod** и **GoRouter**.

| Слой | Технология | Зачем используется |
|---|---|---|
| **UI / Кроссплатформа** | Flutter `>=3.50`, Dart `>=3.14` | Единая кодовая база под Windows, Android, Linux, macOS, iOS |
| **Плагинное ядро** | `opendeck_kernel` (`kernel/`) | Контейнер сервисов (`AppContext`), жизненный цикл (`PluginManager`), откат эффектов (`EffectScope`), YAML-профили |
| **State Management** | `flutter_riverpod` (`NotifierProvider` / `AsyncNotifierProvider`) | Реактивное управление очередью, плеером, фильтрами, логами и темой |
| **Навигация** | `go_router` (`StatefulShellRoute.indexedStack`) | Сохранение состояния вкладок + модальные роуты `/player`, `/auth` |
| **Локальная БД** | `isar_community` + `isar_community_flutter_libs` | Быстрое NoSQL-хранилище кэша, плейлистов, лайков и тегов с JSON-экспортом |
| **Плеер (Desktop)** | `media_kit` (`libmpv`) через `DirectMediaKitPlayerService` | Прямое неблокирующее воспроизведение потоков и локальных файлов на Windows/Linux |
| **Плеер (Mobile)** | `just_audio` + `audio_service` + встроенный `LocalHttpStreamRelay` | Воспроизведение на Android/iOS, системные медиа-уведомления и локальный прокси-ретранслятор для подписанных потоков |
| **DSP / BPM / Декодер** | Rust (`symphonia`, `rustfft`) + `dart:ffi` (`plugins/dsp_engine`) | Анализ BPM (при скачивании в кэш), детекция тишины. На Android без `cargo-ndk` автоматически включается Pure-Dart fallback |
| **Секреты / Токены** | `flutter_secure_storage` (`SecureTokenVault`) | Безопасное хранение OAuth-токенов и cookies в OS Keystore / Credential Manager |
| **OBS-оверлей** | Встроенный HTTP + SSE сервер (`integration_streamer_overlay`) | Отдача живого виджета «Сейчас играет» для OBS Studio |

---

## 2. Дерево проекта и назначение всех папок

```text
OpenDeckMusic/
├── kernel/                          # Pure-Dart ядро (нет зависимости от Flutter!)
├── plugins/                         # 14 независимых workspace-пакетов (источники, DSP, плеер, UI, экспорт, OBS)
├── profiles/                        # YAML-профили плагинов для mobile и desktop
├── native/rust_audio_engine/        # Rust-крейт (DLL/.so/.dylib) с C-ABI для BPM, FFT и декодирования
├── lib/                             # Основное Flutter-приложение
│   ├── core/                        # Инфраструктура: DI, роутер, тема, трей, логи, каталог плагинов, апдейтер
│   ├── data/                        # Модели Isar и репозитории (MusicRepository, QueueRepository)
│   ├── domain/                      # Сущности и UseCases (скачивание, экспорт, импорт)
│   ├── features/                    # Фичи (экраны + контроллеры): auth, wave, collections, library, queue, player, streamer, plugins, settings
│   └── shared/widgets/              # Общие виджеты: AppShell (навигация), MiniPlayerBar, OpenDeckLogo, анимации
├── windows/                         # Нативный Windows C++ Runner (Win32, single-instance mutex, иконка, GDI+ мини-плеер в трее)
├── android/                         # Нативный Android Gradle + Kotlin Runner (MainActivity, Manifest, Build_Android.bat/ps1)
├── Release/                         # Готовая переносимая сборка Windows (`app/`), APK (`android/`), установщики (`installers/`)
├── Push/                            # Интерактивные скрипты отправки кода в GitHub и публикации релизов
├── test/                            # Unit-, Widget-, Golden- и интеграционные тесты
├── .github/workflows/release.yml    # GitHub Actions мультиплатформенная сборка по тегу v*
└── pubspec.yaml                     # Корневой манифест и Dart Pub Workspace
```

---

## 3. Ядро (`kernel/`) и плагинная модель (Cordis-style)

Ядро не знает ничего ни о Яндексе, ни о Spotify, ни о UI. Оно отвечает только за жизненный цикл модулей:

* [context.dart](kernel/lib/context.dart) — **`AppContext`**:
  * `provide<T>(name, service)` — регистрация сервиса в контексте плагина (видно родительскому/корневому контексту, если не вызван `isolate()`).
  * `get<T>(name)` / `tryGet<T>(name)` — получение сервиса.
  * `inject<T>(name, onReady)` / `injectScoped(...)` — реактивная подписка на появление сервиса (используется, например, в `integration:lastfm_scrobbler`).
  * `effect(fn)` / `onDispose(cb)` / `onDisposeAsync(cb)` — привязка побочных эффектов (подписки, таймеры, серверы, HTTP-клиенты) к текущему плагину.
  * `emit(event, payload)` / `listen(event, fn)` — внутренняя шина событий ядра (`kernel:plugin:mounted`, `kernel:plugin:unmounted`).
* [effect.dart](kernel/lib/effect.dart) — **`EffectScope`**:
  * Хранит все ресурсы плагина и при вызове `dispose()` откатывает их в строгом **LIFO-порядке** (Last-In, First-Out).
* [plugin.dart](kernel/lib/plugin.dart) — **`Plugin`, `PluginRegistry`, `PluginManager`**:
  * `mount(plugin, config)` — создаёт изолированный дочерний `AppContext` (`rootContext.fork(...)`), вызывает `plugin.apply(ctx)`. Если `apply` бросает исключение — все уже зарегистрированные эффекты автоматически откатываются.
  * `unmount(id)` / `disposeAll()` — вызывает `plugin.dispose()`, затем сворачивает `EffectScope`.
  * `mountProfile(profile, registry, strict: false)` — монтирует весь список плагинов из YAML-профиля.
* [profile_loader.dart](kernel/lib/profile_loader.dart) — **`ProfileLoader`**:
  * Читает [profile.desktop.yaml](profiles/profile.desktop.yaml) или [profile.mobile.yaml](profiles/profile.mobile.yaml) и превращает в `ProfileConfig` (список `PluginEntry` с `id`, `enabled`, `config`).

---

## 4. Справочник всех встроенных плагинов (`plugins/`)

| ID плагина | Пакет | Сервис в `AppContext` | Что делает |
|---|---|---|---|
| — | [music_source_api](plugins/music_source_api/lib/music_source_api.dart) | Контракт `MusicSource` | Сущности (`Track`, `Playlist`, `PlaybackSource`), `MusicSourceCatalog` для динамического поиска источников, `TokenVault` |
| `music_source:yandex` | [music_source_yandex](plugins/music_source_yandex/lib/music_source_yandex.dart) | `music_source:yandex` | Авторизация OAuth, «Моя волна» (бесконечный курсор `?queue=`), все любимые треки (пачками по 150 в 4 потока), плейлисты (личные + сгенерированные + лайкнутые), поиск, 2-шаговое подписание `download-info` (MD5 salt), фильтр рекламы `TrackWithAds` |
| `music_source:youtube_music` | [music_source_youtube](plugins/music_source_youtube/lib/music_source_youtube.dart) | `music_source:youtube_music` | InnerTube API (`SAPISIDHASH` по cookie), рекомендации, лайки, плейлисты (`FEmusic_liked_playlists` + `FEmusic_library_landing`), поиск, извлечение прямого аудиопотока (включая `IOS` player fallback), фильтр подкастов/UGC/коротких роликов |
| `music_source:spotify` | [music_source_spotify](plugins/music_source_spotify/lib/music_source_spotify.dart) | `music_source:spotify` | 3 режима работы без обязательного Premium: 1) Публичные ссылки (парсинг `__NEXT_DATA__` из `open.spotify.com/embed/...`), 2) Free cookie `sp_dc` через `get_access_token`, 3) OAuth 2.0 PKCE. Полная пагинация без лимита 50/100 |
| `music_source:local_files` | [music_source_local](plugins/music_source_local/lib/music_source_local.dart) | `music_source:local_files` | Рекурсивное сканирование локальных папок (`.mp3`, `.flac`, `.m4a`, `.ogg`, `.wav`, `.aac`, `.opus`), чтение ID3v1-тегов и воспроизведение оффлайн |
| `player:audio_service` | [player_audio_service](plugins/player_audio_service/lib/player_audio_service.dart) | `player:audio_service` (`PlayerService`) | На Windows/Linux создаёт `DirectMediaKitPlayerService` (`libmpv`), на Android/iOS/macOS — `AudioServicePlayerService` (`just_audio` + `OpenDeckAudioHandler` + `LocalHttpStreamRelay`) |
| — | [dsp_engine](plugins/dsp_engine/lib/audio_engine.dart) | Контракт `BpmAnalyzerService`, `VisualizerDspService` | Прямой `dart:ffi` биндинг к `rust_audio_engine.dll` / `.so` / `.dylib` |
| `dsp:bpm` | [dsp_bpm](plugins/dsp_bpm/lib/dsp_bpm.dart) | `dsp:bpm` | Анализ BPM и тишины через Rust FFI; при отсутствии нативной библиотеки автоматически использует Pure-Dart fallback |
| `dsp:visualizer` | [dsp_visualizer](plugins/dsp_visualizer/lib/dsp_visualizer.dart) | `dsp:visualizer` | Исторический FFT-плагин (визуализация в UI отключена по требованию пользователя; оставлен как опциональный сервис с fallback) |
| `exporter:zip` | [exporter_zip](plugins/exporter_zip/lib/exporter_zip.dart) | `exporter:zip` | Экспорт и импорт библиотеки в кроссплатформенный ZIP (JSON + кэш аудио), шифрование токенов (PBKDF2 + HMAC) |
| `ui:theme_dark` | [ui_theme_dark](plugins/ui_theme_dark/lib/ui_theme_dark.dart) | `ui:theme` | `DesignTokens`, `ThemeData`, `CoverArtShape`, `UiDensity`, глобальные стили чипов и карточек |
| `integration:streamer_overlay` | [integration_streamer_overlay](plugins/integration_streamer_overlay/lib/integration_streamer_overlay.dart) | `integration:streamer_overlay` | Встроенный локальный HTTP + SSE-сервер (`127.0.0.1:43830`) с готовой HTML-страницей алерта для OBS Browser Source (4 темы оформления) |
| `integration:lastfm_scrobbler` | [integration_lastfm](plugins/integration_lastfm/lib/integration_lastfm.dart) | `integration:lastfm_scrobbler` | Подключается к `PlayerService` через `injectScoped` и скробблит треки (Desktop-профиль) |
| `dev:stub_probe` | [plugin_stub](plugins/plugin_stub/lib/plugin_stub.dart) | `stub:probe` | Диагностический плагин для проверки LIFO-демонтирования и утечек таймеров в Настройках |

---

## 5. Основное приложение (`lib/`) — послойный разбор

### 5.1. Точка входа и маршрутизация

* [lib/main.dart](lib/main.dart):
  * Инициализирует `WidgetsFlutterBinding`, перехватывает ошибки `FlutterError.onError` и `PlatformDispatcher.instance.onError` в `AppLogHub`.
  * На Windows/Linux вызывает `JustAudioMediaKit.ensureInitialized()`.
  * Запускает `ProviderScope(child: OpenDeckMusicApp())`.
* [lib/app.dart](lib/app.dart):
  * Следит за `appearanceProvider`, `kernelProvider` и `routerProvider`.
  * Применяет глобальный масштаб `MediaQuery.textScaler` (`appearance.uiScaleFactor`) и тему `AppTheme.build(...)`.
  * На старте асинхронно запускает `UpdateChecker`.
* [lib/core/router/app_router.dart](lib/core/router/app_router.dart):
  * Ветки `StatefulShellRoute`:
    * `0` → `/wave` ([WaveScreen](lib/features/wave/wave_screen.dart))
    * `1` → `/collections` ([CollectionsScreen](lib/features/collections/collections_screen.dart))
    * `2` → `/library` ([LibraryScreen](lib/features/library/library_screen.dart))
    * `3` → `/queue` ([QueueScreen](lib/features/queue/queue_screen.dart))
    * `4` → `/streamer` ([StreamerScreen](lib/features/streamer/streamer_screen.dart))
    * `5` → `/plugins` ([PluginsScreen](lib/features/plugins/plugins_screen.dart))
    * `6` → `/settings` ([SettingsScreen](lib/features/settings/settings_screen.dart))
  * Полноэкранные маршруты поверх shell: `/player` ([FullPlayerScreen](lib/features/player/full_player_screen.dart)) и `/auth` ([AuthScreen](lib/features/auth/auth_screen.dart)).
* [lib/shared/widgets/app_shell.dart](lib/shared/widgets/app_shell.dart):
  * На ширине `>= 800 px` рисует боковой `NavigationRail` (с настраиваемой шириной `tokens.sidebarWidth`) + нижний [MiniPlayerBar](lib/shared/widgets/mini_player_bar.dart).
  * На мобильных экранах (`< 800 px`) рисует `MiniPlayerBar` + нижний `NavigationBar` с вкладками **Волна, Коллекция, Медиатека, Очередь, Плагины, Настройки** (вкладка «Плагины» скрывается/показывается настройкой `pluginVisibilityProvider`).

### 5.2. DI, логирование и автообновления

* [lib/core/di/kernel_provider.dart](lib/core/di/kernel_provider.dart):
  * `KernelController`: создаёт `PluginManager`, регистрирует все 12 встроенных фабрик в `PluginRegistry`, загружает `profiles/profile.desktop.yaml` или `profiles/profile.mobile.yaml`.
  * Методы `setPluginEnabled(id, enabled)`, `reloadPlugin(id)`, `updatePluginConfig(id, patch)`, `setSourceAdFilter(id, filterAds)` — горячее переключение и перенастройка плагинов без перезапуска приложения.
  * `setPluginAutostart(id, enabled)` сохраняет индивидуальный переключатель автозапуска. `pluginPreferencesFileProvider` в `main.dart` указывает на `opendeck_plugin_preferences.json` (в тестах по умолчанию in-memory/null); файл также хранит `config`-оверрайды всех плагинов, поэтому настройки источников, DSP и интеграций переживают перезапуск.
* [lib/core/di/database_provider.dart](lib/core/di/database_provider.dart) — провайдеры `isarServiceProvider` и `cacheDirectoryProvider`.
* [lib/core/plugins/plugin_catalog.dart](lib/core/plugins/plugin_catalog.dart) — каталог метаданных всех плагинов на русском языке (`PluginCatalog`) и `PluginVisibilityNotifier` (скрытие плагинов, показ вкладки «Плагины» / «Стример», сохранение в `opendeck_plugin_visibility.json`).
* [lib/core/logging/app_logger.dart](lib/core/logging/app_logger.dart) — `AppLogHub` с кольцевым буфером на 1000 записей и **автоматической цензурой секретов** (`access_token`, `refresh_token`, `Bearer ...`, `SAPISID=...`, `sp_dc=...`, `passphrase=...` заменяются на `[REDACTED]`).
* [lib/core/system/background_mode.dart](lib/core/system/background_mode.dart) — связь с Windows C++ через `MethodChannel('opendeck/background_tray')`: сворачивание в трей, передача событий `skipPrevious` / `togglePlayPause` / `skipNext`, обновление заголовка, исполнителя и прогресса в GDI+ мини-плеере трея.
* [lib/core/update/update_checker.dart](lib/core/update/update_checker.dart) — проверка свежих релизов через GitHub Releases API (`GamerNamless/OpenDeckMusic`).

### 5.3. База данных Isar и репозитории

* Модели Isar ([lib/data/local/isar_models/](lib/data/local/isar_models/cached_track.dart)):
  * `CachedTrack` — метаданные трека (`sourceId`, `source`, `title`, `artist`, `album`, `coverUrl`, `localPath`, `bpm`, `tags`, `year`, `explicit`, `label`, `bitrateKbps`, `cachedAt`).
  * `PlaylistRecord` — пользовательские/локальные плейлисты и список треков.
  * `LikeRecord` — локальная копия лайков (для оффлайна и бэкапа).
* [lib/data/local/isar_service.dart](lib/data/local/isar_service.dart) — обёртка над `Isar` (открытие, фильтрация `bpmBetween`, upsert без дубликатов по `trackKey`, экспорт/импорт JSON).
* [lib/data/repositories/music_repository.dart](lib/data/repositories/music_repository.dart) — фасад над всеми подключёнными `MusicSource` + синхронизация лайков в Isar и удалённый сервис.
* [lib/data/repositories/queue_repository.dart](lib/data/repositories/queue_repository.dart) — `infiniteMix()`: `async*`-генератор, собирающий бесконечный поток рекомендаций методом **round-robin** по всем подключённым источникам с изоляцией сбоев.

### 5.4. Сценарии использования

* [lib/domain/usecases/download_track.dart](lib/domain/usecases/download_track.dart) — атомарная загрузка аудиофайла (`*.part` → переименование), проверка что файл не HTML/XML/JSON, вызов `DspService.analyzeFileBpmAsync()`, запись в Isar.
* [lib/domain/usecases/export_library.dart](lib/domain/usecases/export_library.dart) и [import_library.dart](lib/domain/usecases/import_library.dart) — упаковка `manifest.json`, `tracks.json`, `playlists.json`, `likes.json` и файлов из `cache/` в единый ZIP + восстановление с переписыванием `localPath` под новое устройство.

### 5.5. Аудиоплеер, очередь, история и стриминг

Ключевой файл: [lib/features/player/player_controller.dart](lib/features/player/player_controller.dart) (`PlayerController` + `PlayerUiState`).

* **История переключения назад/вперёд (`_backHistory` и `_forwardHistory`):**
  * При нажатии «Назад» (`skipPrevious`) индекс текущего трека кладётся в стек `_forwardHistory`.
  * При нажатии «Вперёд» (`skipNext`) или естественном окончании трека (`PlaybackStatus.completed`) сначала проверяется `_forwardHistory`: если вы откатились на 1–3 трека назад, плеер строго вернёт вас обратно по тем же трекам, а не перескочит на случайный/следующий.
  * Защита `_awaitingNewTrackPlayback` и `_handledCompletedRequestId` предотвращает двойное срабатывание `completed` при смене источника или буферизации.
* **Перестановка треков в очереди (`reorderQueue`):**
  * Доступна и на экране [QueueScreen](lib/features/queue/queue_screen.dart), и в шторке очереди внутри [FullPlayerScreen](lib/features/player/full_player_screen.dart) через `ReorderableListView.builder` (перетаскивание за ручку `☰`). При перетаскивании `currentIndex` и оба стека истории автоматически пересчитываются, чтобы воспроизведение не сбивалось.
* **Cross-Source мост для Spotify Free (`_tryCrossSourceFullStream`):**
  * Если трек из Spotify (режим публичных ссылок или бесплатный аккаунт) возвращает только 30-секундное превью или Connect URI, плеер автоматически ищет этот же трек (`"$artist $title"`) в подключённых Яндекс.Музыке / YouTube Music / локальных файлах и стримит **полную версию**, откатываясь к 30-сек превью лишь при отсутствии альтернатив.
* **Android HTTP-ретранслятор (`LocalHttpStreamRelay` в [player_audio_service.dart](plugins/player_audio_service/lib/player_audio_service.dart)):**
  * На Android подписанные URL с кастомными заголовками (`X-Yandex-Music-Client`, `Authorization`) или редиректами иногда вызывают в ExoPlayer ошибку `(0) Source error`. Если прямой запуск падает, сервис поднимает локальный loopback-поток `http://127.0.0.1:<port>/stream/<id>.<ext>` поверх `dart:io HttpClient` с пробросом `Range` и заголовков — онлайн-воспроизведение работает без предварительного скачивания.
* **Android-уведомление и экран блокировки (`OpenDeckAudioHandler`):** `audio_service` публикует обложку, название, исполнителя и активную позицию. В компактном виде — «назад / пауза-плей / вперёд», в развёрнутом добавляются кнопки shuffle и повтора (выкл → очередь → один трек). Три стандартных транспорта идут первыми в `controls`, а `mediaNotificationCompactIndices = [0, 1, 2]` указывает на нативный список действий audio_service — это исправляет сдвиг/наложение кнопок на Android <13. Иконки `ic_shuffle`/`ic_repeat` постоянные (без перечёркнутых off-вариантов), `ic_repeat_one` выбирается для повтора одного трека. `MediaAction.seek` плюс `MediaItem.duration` включают системный ползунок перемотки; длительность синхронизируется из `AudioPlayer.durationStream`. Нажатия shuffle/repeat приходят в `PlayerController` через `customAction`, меняют его состояние и сразу зеркалируются обратно в `PlaybackState.repeatMode` / `shuffleMode`.
* **Windows temp fallback (`runWithMediaTempDirectory`):** `media_kit` при каждом `Player.open()` создаёт UUID-файл списка в `Directory.systemTemp`. На машинах, где `%TEMP%` запрещает создание файлов (`PathAccessException`, errno 5), любой трек падал бы ещё до сетевого запроса. `resolveMediaTempDirectory()` выбирает и проверяет на запись каталог `media-temp` в Application Cache (запасные варианты — Application Support и подпапка в системе), а `IOOverrides.runZoned` перенаправляет `Directory.systemTemp` на него на время создания `mk.Player` и каждого `open()`.
* **Визуализация ритма:** полностью удалена из UI плеера и цикла `PlayerController` на всех платформах.
* **Восстановление сессии (`playback_session.dart`):** `PlayerController` сохраняет очередь, `currentIndex`, громкость, скорость, shuffle и repeat в `opendeck_playback_session.json` (атомарная запись через временный файл, до 2000 треков). При запуске очередь восстанавливается без автовоспроизведения; подписанные URL и заголовки потоков не сериализуются и запрашиваются источником заново. `PlayerController` подписывается на изменения `kernelProvider` через `ref.listen`, поэтому переключение плагинов и фильтра рекламы не сбрасывает текущую очередь.
* **Оффлайн-кэш без дублей (`OfflineCachePolicy`, `DownloadTrackUseCase`):** перед сетевым запросом проверяется запись Isar и реальный файл: он существует, имеет аудио-сигнатуру и достаточный размер. Повторный `execute(track)` возвращает уже скачанный файл без HTTP-запроса и повторного BPM-анализа. Повреждённый HTML/JSON-кэш очищается в метаданных и перекачивается; `WaveFeedController` обогащает свежие треки из `localPath` только валидного кэша, поэтому кнопка «Скачать» блокируется, а тег `#оффлайн` не появляется без настоящего файла.
* **Плейлисты (`HiddenPlaylistsNotifier` в `playlist_preferences.dart`):** любую загруженную карточку можно скрыть локально (не затрагивая облачный сервис), вернуть из вкладки «Скрытые» или восстановить все. Удаление локального custom-плейлиста идёт только через `confirmDeletePlaylistDialog`: диалог показывает название и явно предупреждает, что аудиофайлы/скачанные треки останутся. Скрытые ключи хранятся в `opendeck_hidden_playlists.json`, подключаемом в `main.dart`.

### 5.6. Авторизация и хранилище токенов

* [lib/features/auth/secure_token_vault.dart](lib/features/auth/secure_token_vault.dart) — реализация `TokenVault` поверх `flutter_secure_storage` (`SecureTokenVault`) и `InMemoryTokenVault` для тестов.
* [lib/features/auth/auth_screen.dart](lib/features/auth/auth_screen.dart) + [auth_controller.dart](lib/features/auth/auth_controller.dart):
  * **Яндекс.Музыка:** WebView / браузерная авторизация с перехватом токена или ручной ввод OAuth-токена.
  * **YouTube Music:** извлечение cookies (`SAPISID`, `SID`, ...) через встроенный WebView или ручной импорт cookies.
  * **Spotify (`_SpotifyFreeConnectDialog`):** 3 вкладки — *Публичные ссылки (без Premium и входа)*, *Free cookie (`sp_dc`)* и *OAuth PKCE / Токен*.
* [lib/features/auth/loopback_oauth_server.dart](lib/features/auth/loopback_oauth_server.dart) — локальный HTTP-сервер `127.0.0.1` для приёма OAuth-редиректа на десктопе.

### 5.7. Экраны UI

* **Волна (`WaveScreen`)** — [lib/features/wave/wave_screen.dart](lib/features/wave/wave_screen.dart) + [wave_controller.dart](lib/features/wave/wave_controller.dart):
  * Бесконечная лента рекомендаций, быстрый доступ к любимым трекам и плейлистам, создание локальных плейлистов ([playlist_dialogs.dart](lib/features/wave/playlist_dialogs.dart)).
* **Коллекция (`CollectionsScreen`)** — [lib/features/collections/collections_screen.dart](lib/features/collections/collections_screen.dart):
  * Сетка всех плейлистов (облачных и локальных) с обложками, счётчиком треков и открытием состава плейлиста.
* **Медиатека (`LibraryScreen`)** — [lib/features/library/library_screen.dart](lib/features/library/library_screen.dart) + [library_controller.dart](lib/features/library/library_controller.dart):
  * Сверху компактная строка поиска + кнопка **«☰ Фильтры»** + сортировка. Весь список треков свободно прокручивается.
  * Меню **«☰ Фильтры»** (`_LibraryFiltersMenuContent`) открывается диалогом (ПК) или шторкой (Android) со сворачиваемыми подпунктами: *Статус (Оффлайн/Любимые)*, *Источники*, *Ритм (BPM-слайдер + пресеты)* и *Теги и жанры*.
  * Нажатие на информацию о треке открывает редактор метаданных и пользовательских `#тегов`.
* **Очередь (`QueueScreen`)** — [lib/features/queue/queue_screen.dart](lib/features/queue/queue_screen.dart):
  * Текущая очередь с перетаскиванием порядка (`ReorderableListView`) и кнопкой «Микс».
* **Стример (`StreamerScreen`)** — [lib/features/streamer/streamer_screen.dart](lib/features/streamer/streamer_screen.dart):
  * Управление OBS-сервером (`port`, автозапуск, выбор стиля оверлея, копирование URL для OBS Browser Source, живой предпросмотр и тестовый алерт).
* **Плагины (`PluginsScreen`)** — [lib/features/plugins/plugins_screen.dart](lib/features/plugins/plugins_screen.dart) + [plugin_config_dialogs.dart](lib/features/plugins/plugin_config_dialogs.dart):
  * Вкладки `Основные` (только дополнительные плагины), `Встроенные` (все вшитые плагины с поиском/категориями) и `Скрытые`. У каждой карточки: включение/остановка в реальном времени, **автозапуск с приложением** (`plugins-autostart-<id>`), настройка конфига, перезагрузка, скрытие/возврат. Карточка «Ядро и управление плагинами» со статусом сервисов и кнопкой монтажа stub перенесена сюда из Настроек.
* **Настройки (`SettingsScreen`)** — [lib/features/settings/settings_screen.dart](lib/features/settings/settings_screen.dart):
  * Вкладки: *Все*, *Внешний вид*, *Фон и трей*, *Сервисы*, *Видимость вкладок*, *Логи и бэкап* ([log_viewer_card.dart](lib/features/settings/widgets/log_viewer_card.dart)). В «Видимости вкладок» остались только переключатели показа вкладок «Плагины»/«Стример» и переход в PluginsScreen; управление жизненным циклом и конфигами плагинов вынесено на саму страницу «Плагины».

### 5.8. Кастомизация внешнего вида и круговой выбор цвета

* [lib/core/theme/app_theme.dart](lib/core/theme/app_theme.dart) — `AppearanceSettings`, `AppearanceNotifier` (хранит профиль в `opendeck_appearance.json`), `SavedStylesNotifier` (галерея сохранённых стилей пользователя + экспорт/импорт JSON).
  * Формат `opendeck_style_v5` добавляет `backgroundStyle` (`aurora` / `mesh` / `solid`), `surfaceStyle` (`solid` / `glass` / `outline`), `miniPlayerStyle` (`floating` / `docked`) и `playerLayoutStyle` (`auto` / `split` / `compact`). В галерее 10 акцентных палитр и 8 встроенных стилей; старые JSON-файлы читаются с безопасными значениями по умолчанию.
* [lib/shared/widgets/app_backdrop.dart](lib/shared/widgets/app_backdrop.dart) — статичный многослойный фон (`AppBackdrop`) без анимационного расхода батареи: полярное сияние, неоновый туман или однотонный холст.
* [lib/shared/widgets/app_shell.dart](lib/shared/widgets/app_shell.dart) — адаптивная оболочка **Aurora Glass**: на ПК/планшете — плавающая стеклянная боковая панель и скруглённая рабочая область, на телефоне — капсульная нижняя навигация с плавающим мини-плеером. Экраны внутри оболочки используют прозрачный Scaffold, поэтому фон и стекло видны сквозь контент.
* [lib/shared/widgets/mini_player_bar.dart](lib/shared/widgets/mini_player_bar.dart) — mini-player получил обложку с градиентом, акцентную круглую кнопку Play/Pause, время позиции на широких экранах и выбор плавающего/встроенного стиля.
* [lib/features/player/full_player_screen.dart](lib/features/player/full_player_screen.dart) — полноэкранный плеер: на широком экране обложка и метаданные в двух колонках, управление в glass-панели; на телефоне — вертикальная компоновка. Клавиатурные сокращения и все ключи управления сохранены.
* [lib/features/wave/wave_screen.dart](lib/features/wave/wave_screen.dart) — hero-блок «Моей волны» с приветствием, кнопками «Играть»/«Обновить» и компактный сегментированный переключатель «Волна / Любимые / Плейлисты».
* [lib/features/settings/widgets/color_wheel_picker.dart](lib/features/settings/widgets/color_wheel_picker.dart) — **`showColorWheelDialog`**:
  * Интерактивный **круговой HSV-выбор цвета** (`SweepGradient` оттенков + `RadialGradient` насыщенности + полоса яркости + HEX-ввод + быстрые образцы).
* [lib/features/settings/widgets/appearance_studio_window.dart](lib/features/settings/widgets/appearance_studio_window.dart) — **Отдельный «Редактор внешнего вида OpenDeck»**:
  * На ПК открывается отдельным широким окном-диалогом с живым предпросмотром справа, на телефоне — отдельным полноэкранным редактором с 5 вкладками: **Стили**, **Палитра** (8 цветовых слотов через круговой выбор, свечение, прозрачность стекла, фоновый градиент), **Плеер** (форма и размер обложки, высота мини-плеера, бейджи), **Геометрия** (скругления, толщина рамок, плотность, ширина боковой панели, видимость рамок), **Шрифты и UI** (масштаб 80–120%, скорость анимаций, показ `#тегов`).
* [lib/features/settings/widgets/appearance_customization_panel.dart](lib/features/settings/widgets/appearance_customization_panel.dart) — встроенная панель «Внешний вид» в Настройках с быстрым запуском отдельного окна редактора.
* [lib/features/settings/widgets/interface_tuning_controls.dart](lib/features/settings/widgets/interface_tuning_controls.dart) — общие для панели и Studio переключатели «Атмосфера и компоновка» (фон, материал карточек, стиль мини-плеера, раскладка плеера).

---

## 6. Нативное аудио-ядро на Rust (`native/rust_audio_engine/`)

* `Cargo.toml` — крейт типа `cdylib` + `rlib` (`symphonia`, `rustfft`, `libc`/`std::ffi`).
* [src/lib.rs](native/rust_audio_engine/src/lib.rs) — C-ABI экспорт (`engine_abi_version() -> 1`, `analyze_bpm`, `analyze_file_bpm`, `compute_fft`, `compute_raw_fft`, `compute_file_fft_at`, `detect_silence`).
* [src/decoder.rs](native/rust_audio_engine/src/decoder.rs) — декодирование аудиофайлов через `symphonia` в моно `f32` PCM.
* [src/bpm.rs](native/rust_audio_engine/src/bpm.rs) — оценка темпа (BPM).
* [src/dsp.rs](native/rust_audio_engine/src/dsp.rs) — вычисление логарифмических полос спектра через `rustfft` и RMS-детектор тишины.

> **Важно для сборки:** на Windows DLL автоматически копируется в `Release/app/rust_audio_engine.dll`. На Android, если `cargo-ndk` не установлен, плагины `dsp:bpm` и `dsp:visualizer` автоматически переходят на Pure-Dart реализацию без падения приложения.

---

## 7. Платформенная часть: Windows и Android

### Windows (`windows/runner/`)
* [main.cpp](windows/runner/main.cpp):
  * `Local\OpenDeckMusic_SingleInstance_Mutex_v1` — **блокировка запуска нескольких копий `.exe`**: при повторном запуске находит существующее окно, отправляет `kActivateExistingMsg`, разворачивает (даже из трея) и выводит на передний план.
* [flutter_window.h](windows/runner/flutter_window.h) / [flutter_window.cpp](windows/runner/flutter_window.cpp):
  * `ApplyWindowIcons()` — принудительно назначает иконку OpenDeck (`48x48` и `16x16`) через `WM_SETICON`.
  * Системный трей (`Shell_NotifyIconW`) + собственное всплывающее окно **тёмного мини-плеера на GDI+** с Windows 11 DWM-скруглением (`DWMWCP_ROUND`):
    * Кнопки: `⏮`, `▶/⏸`, `⏭`, динамическая кнопка **«Скрыть» / «Открыть»**, кнопка **`✕`** (скрывает только всплывающую карточку) и отдельная кнопка питания **`⏻`** (полный выход из приложения).
* [Runner.rc](windows/runner/Runner.rc) + [app_icon.ico](windows/runner/resources/app_icon.ico) — 7-слойная Win32-иконка (`16–64px` 32-bit DIB BMP + `128/256px` PNG).
* [CMakeLists.txt](windows/runner/CMakeLists.txt) — линковка `dwmapi.lib` и `gdiplus.lib`.

### Android (`android/`)
* [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml):
  * Разрешения: `INTERNET`, `WAKE_LOCK`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`.
  * `android:usesCleartextTraffic="true"` (для локального HTTP-ретранслятора `127.0.0.1` и локальных потоков).
  * `AudioService` (`foregroundServiceType="mediaPlayback"`) и `MediaButtonReceiver`.
* [MainActivity.kt](android/app/src/main/kotlin/org/opendeck/opendeck_music/MainActivity.kt):
  * Наследуется от `com.ryanheise.audioservice.AudioServiceActivity` (обязательно для работы медиа-кнопок и уведомлений!).
  * При первом запуске запрашивает `POST_NOTIFICATIONS` (Android 13+), `READ_MEDIA_AUDIO` (13+) или `READ_EXTERNAL_STORAGE` (до 12) для локальной музыки. Флаги в `SharedPreferences` не дают повторно показывать один и тот же системный запрос при каждом старте.
  * `MethodChannel('opendeck/webview_cookies')` читает полный cookie-jar Android WebView через `CookieManager.getCookie(url)`, включая недоступные для `document.cookie` HttpOnly-куки (`SAPISID`) для входа в YouTube Music. В экране входа также есть ручной ввод Cookie/токена как резервный путь.
  * В `AndroidManifest.xml` отключён автобэкап (`allowBackup=false`), чтобы восстановленные зашифрованные токены не ломали `flutter_secure_storage` после переустановки.
  * Локальный источник на Android по умолчанию сканирует `/storage/emulated/0/Music`, `Audio` и `Download` (с учётом runtime-разрешения).
* [build.gradle.kts](android/build.gradle.kts) и [app/build.gradle.kts](android/app/build.gradle.kts):
  * Отключён `lintVitalAnalyzeRelease` (обход бага AGP 9.x `List.removeLast()` на JDK 17 и ускорение сборки).
* [gradle/wrapper/gradle-wrapper.properties](android/gradle/wrapper/gradle-wrapper.properties) — использует компактный `gradle-9.5.0-bin.zip`.

---

## 8. Как добавить новый источник музыки или плагин

Благодаря ядру `kernel/` добавлять новые источники музыки (например, **Deezer** или **SoundCloud**) можно **без правки UI, плеера и очереди**:

1. **Создайте пакет** `plugins/music_source_deezer/` с `pubspec.yaml` (зависимости `opendeck_kernel`, `opendeck_music_source_api`, `http`).
2. **Реализуйте `Plugin` и `MusicSource`:**
   * В методе `apply(AppContext ctx)` зарегистрируйте сервис:
     ```dart
     final service = DeezerMusicSource(...);
     ctx.effect(() {
       ctx.onDispose(service.dispose);
       ctx.provide<MusicSource>('music_source:deezer', service);
     });
     ```
   * Внутри `getRecommendations()` обязательно пропустите поток через собственный `_filterAds(...)`.
3. **Подключите пакет в workspace:**
   * Добавьте `- plugins/music_source_deezer` в `workspace:` и в `dependencies:` корневого `pubspec.yaml`.
   * Зарегистрируйте фабрику в `PluginRegistry` в [lib/core/di/kernel_provider.dart](lib/core/di/kernel_provider.dart).
   * Добавьте описание плагина в [PluginCatalog](lib/core/plugins/plugin_catalog.dart).
4. **Включите в профиль:**
   * Допишите `- id: music_source:deezer` в [profiles/profile.desktop.yaml](profiles/profile.desktop.yaml) и [profiles/profile.mobile.yaml](profiles/profile.mobile.yaml).

После этого новый источник автоматически появится в Настройках, Авторизации, Волновом миксе (`infiniteMix`), Поиске и Медиатеке!

---

## 9. Сборка, тестирование, `Release/` и `Push/`

### Локальные проверки
```powershell
# Статический анализ всего workspace
flutter analyze

# Основные тесты (unit + widget + golden + Isar + ZIP + E2E)
flutter test

# Тесты отдельных плагинов и ядра
dart test kernel/test
dart test plugins/music_source_youtube/test plugins/music_source_spotify/test
```

### Сборка под Windows x64
* Запустите [windows/Build_Windows.bat](windows/Build_Windows.bat) или напрямую:
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File Release\installers\Rebuild_Release_Folder.ps1
  ```
* Скрипт пропускает пересборку Rust, если исходники не менялись, сбрасывает устаревший `Runner.res` при изменении иконки, обновляет [Release/app/opendeck_music.exe](Release/app/opendeck_music.exe), ярлык и быстро пакует Portable ZIP.

### Сборка под Android (APK)
* Запустите [android/Build_Android.bat](android/Build_Android.bat) или напрямую:
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File android\build_android.ps1
  ```
* Готовый файл сохраняется в `Release/android/OpenDeckMusic-<version>-Android.apk`.

### Публикация в GitHub и мультиплатформенный CI/CD
* Запустите [Push/Push_To_GitHub.bat](Push/Push_To_GitHub.bat) (или [Publish_Release_To_GitHub.bat](Push/Publish_Release_To_GitHub.bat)) — интерактивное меню в [push_to_github.ps1](Push/push_to_github.ps1) само:
  1. Проверит репозиторий на отсутствие секретов и тяжёлых build-артефактов;
  2. Поднимет версию в `pubspec.yaml`, `update_checker.dart` и `install_helper.ps1`;
  3. Загрузит код в `main`, создаст тег `vX.Y.Z` и прикрепит локальные артефакты к GitHub Release;
  4. Запустит [.github/workflows/release.yml](.github/workflows/release.yml), который соберёт сборки для **Windows, Android, Linux, macOS и iOS**.

---

## 10. Типовые проблемы и где их чинить

| Симптом | Причина | Где искать решение |
|---|---|---|
| На Windows остаётся старая синяя иконка у `.exe` | MSBuild кэширует `Runner.res` и игнорирует дату `.ico` | Удалить `build/windows/**/Runner.res` (делается автоматически в `Rebuild_Release_Folder.ps1`) |
| Открывается несколько окон `.exe` | Отсутствует или не захвачен mutex | [windows/runner/main.cpp](windows/runner/main.cpp) (`OpenDeckMusic_SingleInstance_Mutex_v1`) |
| На Android ошибка `(0) Source error` при онлайн-стриминге | ExoPlayer отклоняет прямые подписанные URL / заголовки | [LocalHttpStreamRelay](plugins/player_audio_service/lib/player_audio_service.dart) + `usesCleartextTraffic` в `AndroidManifest.xml` |
| Windows: `PathAccessException: Cannot create file … Temp\<GUID>`, не играет ни один трек | `media_kit` не может создать временный файл списка в системном `%TEMP%`; это ошибка доступа к файлу, а не токен сервиса | `resolveMediaTempDirectory()` + `runWithMediaTempDirectory()` в [player_audio_service.dart](plugins/player_audio_service/lib/player_audio_service.dart): используется `media-temp` в Application Cache, системный Temp обходится |
| На Android нет пуш-уведомлений с кнопками плеера | Нет разрешения `POST_NOTIFICATIONS` на Android 13+ | [AndroidManifest.xml](android/app/src/main/AndroidManifest.xml) + [MainActivity.kt](android/app/src/main/kotlin/org/opendeck/opendeck_music/MainActivity.kt) |
| После возврата назад (`⏮`) следующий трек перескакивает вперёд | Не сохранён стек возврата или повторное событие `completed` | `_forwardHistory` и `_awaitingNewTrackPlayback` в [player_controller.dart](lib/features/player/player_controller.dart) |
| Ошибка Android Lint `List.removeLast()` при сборке APK | Баг AGP 9.x на JDK 17 в `:webview_flutter_android:lintVitalAnalyzeRelease` | Отключение `lintVital` в [android/build.gradle.kts](android/build.gradle.kts) |
| Поломка `.bat` скриптов в Windows с кириллицей | UTF-8/LF или неэкранированный `&` в `cmd.exe` | `.bat` хранить строго в ASCII + CRLF, а русскую логику выносить в `.ps1` (UTF-8 BOM + CRLF) |

---

## 11. Что нового в v2.0.0

- **Windows-трей и Neon Glass мини-плеер** (`windows/runner/flutter_window.*`): `TaskbarCreated` после перезапуска Explorer, retry-таймер `NIM_ADD` с восстановлением слота, скрытие окна (`SW_HIDE`) строго в системный трей (`^`), debounce `WM_ACTIVATE`, учёт автоскрытия панели задач, контекстное меню ПКМ, кнопка Mute, карточка 380×152 и фикс потери обновлений в `PlayerController._pushToStreamerOverlay()`.
- **Новые модули ядра**: `system:hotkeys` (Win32 `RegisterHotKey` + легенда в Настройках) и `integration:discord_rpc` (pure-Dart IPC для Discord Desktop без падений в офлайне).
- **Единый прокси для источников**: `system:network_proxy` экспортирует `system:http_client_factory`, монтируется раньше источников в YAML и при изменении настроек автоматически перезагружает `yandex` / `spotify` / `youtube_music`.
- **Звук и кэш**: аппаратный `AndroidEqualizer` + `AndroidLoudnessEnhancer`, плавный кроссфейд `0–10 сек`, реальный дисковый кэш обложек `DiskCoverCache`.
- **Коллекция и UX**: добавление онлайн-радио (`http/https`, `M3U`, `PLS`) и копирование плейлиста в локальный за 1 клик. По умолчанию всегда запускается стиль «OpenDeck Неон» без стартового окна выбора темы.
