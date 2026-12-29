# OpenDeck Music

Мультиплатформенный музыкальный агрегатор (**Flutter + Pure-Rust DSP**) с модульной плагинной архитектурой в стиле **DeepSeek Harness / Cordis**.

> 📘 **Полная техническая документация разработчика (архитектура, каждый файл, плагины, плеер, Windows/Android натив, сборка и отладка):** [DEVELOPER_GUIDE.md](DEVELOPER_GUIDE.md)

Поддерживает **Android, iOS, Windows, macOS и Linux** из единой кодовой базы:
* **Источники музыки:** Яндекс.Музыка, YouTube Music, Spotify (OAuth PKCE без `client_secret`, ToS-совместимый `PlaybackSource` без обхода DRM) и локальные файлы (ID3v1 + папки).
* **Фильтрация рекламы внутри плагинов (`_filterAds`):** рекламные вставки, промо-треки, подкасты и UGC отсеиваются до попадания в очередь и медиатеку (переключается в YAML и в Настройках).
* **Бесконечная очередь (`infiniteMix`):** `async*` round-robin чередование всех подключённых источников.
* **Восстановление сессии плеера:** очередь, выбранный трек, громкость, скорость и режимы shuffle/repeat сохраняются между запусками и восстанавливаются без автовоспроизведения; подписанные URL потоков на диск не попадают.
* **Android-надёжность:** обработка асинхронных ошибок ExoPlayer с автоматическим fallback через локальный relay, корректные range/HEAD-запросы, аудиофокус через `audio_session`, чтение HttpOnly-cookie WebView для входа в YouTube Music и доступ к локальной музыке на Android 13+. Медиауведомление и экран блокировки показывают обложку/прогресс, поддерживают перемотку, shuffle и повтор (выкл/очередь/трек).
* **Aurora Glass UI (1.6.0):** единый адаптивный интерфейс для Windows, Android, macOS, Linux и iOS — плавающая стеклянная боковая панель на ПК/планшетах, капсульная нижняя навигация и мини-плеер на телефоне, hero-блок «Моей волны», двухколоночный полноэкранный плеер с glass-панелью управления. Новые настройки: стиль фона (сияние / туман / однотонный), материал карточек (матовые / стекло / контур), стиль мини-плеера (плавающий / встроенный), раскладка плеера (авто / широкий / компактный), 10 акцентных палитр и 8 встроенных стилей.
* **Windows 1.6.1 — обход недоступного `%TEMP%`:** `media_kit` больше не падает с `PathAccessException` при создании временного файла списка — для него выделяется проверенный на запись каталог `media-temp` в Application Cache. Это исправляет ошибку «Не удалось воспроизвести поток: PathAccessException … Temp\\<GUID>» на системах с ограниченным доступом к общей папке Temp.
* **2.0.1 — полный аудит и комплексное исправление багов по всему стеку:** исправлены гонки, утечки ресурсов, падения и ошибки синхронизации во всех слоях — ядро (`EffectScope`, `PluginManager`, `AppContext`), Pure-Rust DSP/FFI (проверка выравнивания и перекрытия указателей, `sample_rate`/downmix, `NaN`), все источники музыки (`local` с `%` в именах файлов, `spotify` refresh/401/PKCE, `yandex` бесконечный цикл волны и таймауты, `youtube` приоритет `SAPISIDHASH` и границы регулярки рекламы), `exporter:zip` (полная проверка и распаковка в `Isolate.run` до записи на диск, лимит PBKDF2), `integration:streamer_overlay` (SSE heartbeat + очистка мёртвых клиентов), `integration:lastfm_scrobbler` (защита от двойного скроббла), Windows-трей (проверка через `NIM_MODIFY`, фикс двойного меню v4, per-monitor DPI, таймер деактивации попапа, очистка хоткеев и таймеров при выходе), Android (`MainActivity` `CookieManager` guard + очистка каналов + сохранение флагов разрешений после результата), плеер и эквалайзер (`lavfi=[volume=...,equalizer=...,dynaudnorm=...]`, кроссфейд, единый подсчёт статистики по `playSessionId`, кэш Android EQ без двойного преампа, отмена стрима в `LocalHttpStreamRelay`), системные модули (duplex Win32 named pipe в `DiscordRpc`, fail-closed защита треков в `CacheManager`, `CachedTrack.streamUrl` для радио/прямых потоков, `parseProxyEndpoint`, UTF-8 и `/api/search` в `LyricsService`, точный выбор ОС-архивов в `UpdateChecker`, безопасный staging в `UpdateInstaller`, расширенная редакция секретов в логах) и UI (точечные `select` подписки в `WaveScreen`, `CollectionsScreen`, `QueueScreen`, `FullPlayerScreen`, `StreamerScreen`, `DiskCoverCache` с `dataSaver`/`proxyUrl`, переполнение AppBar на узких экранах, `StatefulWidget`-диалоги и синхронизация прокси).
* **2.0.0 — исправленный системный трей с Neon Glass мини-плеером, аппаратный Android EQ, кроссфейд, глобальные клавиши, Discord RPC и радио:** полностью переписан Windows-трей (`TaskbarCreated` после перезапуска Explorer, восстановление слота `NIM_DELETE` + `NIM_ADD` и таймер повтора, скрытие окна строго в системный трей со стрелочкой `^`, debounce `WM_ACTIVATE`, учёт автоскрытия панели задач, нативное контекстное меню ПКМ, кнопка Mute и фикс обновлений трека независимо от OBS-плагина), добавлена переработка мини-плеера в трее (380×152, неоновая аура и полоса прогресса). Добавлены `system:hotkeys` (`RegisterHotKey`: медиа-клавиши и `Ctrl+Alt+Space/←/→/M` + легенда в Настройках), `integration:discord_rpc` (pure-Dart IPC без сторонних библиотек, graceful offline fallback), аппаратный Android EQ (`AndroidEqualizer` + `AndroidLoudnessEnhancer`), плавный кроссфейд треков `0–10 сек`, реальный дисковый кэш обложек `DiskCoverCache`, единая прокси-фабрика `system:http_client_factory` для источников (`yandex`, `spotify`, `youtube_music`) с авто-перезагрузкой при смене прокси, добавление онлайн-радио / `M3U` / `PLS` и копирование любого плейлиста в локальный за 1 клик. По умолчанию сразу открывается тема «OpenDeck Неон» без стартового диалога выбора темы.
* **1.9.0 — системные модули ядра, эквалайзер, тексты `.lrc`, безопасный кэш, синхронизация стилей и оптимизация рендера:** добавлены 6 новых модулей без загромождения навигации: `system:cache_manager` (разделение на безопасные временные файлы/обложки/тексты/логи и заблокированный по умолчанию аудиокэш с защитой лайков, плейлистов, закреплённых треков и активного скачивания обновлений), `system:backup_scheduler` (автоснимки метаданных в JSON с ротацией и поддержкой облачной папки), `system:stats` (локальная история и топ артистов без телеметрии), `system:network_proxy` (единый HTTP-прокси/ретраи клиент и экономия трафика), `dsp:equalizer` (10-полосный EQ, 7 пресетов и `dynaudnorm`/ReplayGain на `libmpv`), `integration:lyrics` (синхронизированные тексты `.lrc` / LRCLIB с дисковым кэшем, автопрокруткой и тап-перемоткой в плеере). Выполнены оптимизации: точечные Riverpod `select` подписки в `FullPlayerScreen` и `MiniPlayerBar` (позиция больше не перерисовывает весь плеер), убран оставшийся live `ImageFilter.blur` фона плеера, добавлен DPR-адаптивный `optimalCoverCacheWidth`, предзагрузка следующего трека, горячие клавиши (`L` — текст, `E` — EQ, `Ctrl+K` / `Ctrl+F`), вынесен `settings_chrome.dart`, обновлены `actions/checkout@v5` и `actions/setup-java@v5` в CI. В «Коллекции» появились умные плейлисты, в `exporter:zip` — синхронизация оформления/стилей/видимости/EQ (`settings.json`), а в «Системе и логах» — диагностический ZIP без токенов.
* **1.8.2 — встроенный авто-апдейтер, редизайн кастомизации, UX-улучшения и 120 FPS:** обновление теперь скачивается и ставится прямо внутри приложения с прогресс-баром, скоростью, отменой и проверкой SHA-256 (Android APK через `FileProvider` + разрешение `REQUEST_INSTALL_PACKAGES`, Windows portable ZIP автозамена с перезапуском с сохранением данных, macOS/Linux нативное открытие пакета — браузер больше не нужен). Полностью переработано меню кастомизации (`AppearanceCustomizationPanel` + `AppearanceStudioWindow` + `InterfaceTuningControls`: компактный live mini-app превью, горизонтальная карусель стилей, сегментные переключатели, сворачиваемые группы точных ползунков и кнопка отмены изменений). Добавлены кнопки очистки поиска (Медиатека/Коллекция/Плагины), удаление треков и очистка очереди, исправлен пустой экран фильтрации в Коллекции, убран `AnimatedOpacity` `saveLayer` с карточек плейлистов, добавлена валидация и вставка из буфера в диалоге Spotify. Сохранена 120 FPS оптимизация анимаций (без `BackdropFilter`/`Opacity` `saveLayer`), обновлённый экран «Настройки» и апгрейд системных плагинов (`exporter:zip` в `Isolate.run`, `dsp:bpm` WAV fallback, `Last.fm` re-scrobble + настройки, точный выбор архивов по ОС в `UpdateChecker`).
* **1.8.1 — стиль «OpenDeck Неон» по умолчанию, системный модуль обновлений и плавные анимации:** темой по умолчанию выбран стиль «OpenDeck Неон», проверка обновлений вынесена в системный модуль ядра `system:update_checker` (автопроверка при старте, интервал, настройки в Плагинах и баннер обновлений в `AppShell`), добавлена скользящая анимация вкладок (`AnimatedSlidingTabs`, нижняя панель и сайдбар), плавные переключатели (`SwitchThemeData`) и расширение трека при перетаскивании ползунка.
* **1.8.0 — интерфейс Samsung One UI + Apple Music и шторка Android:** интерфейс обновлён с размытым матовым стеклом (`FrostedGlassBox`), капсульной навигацией и мини-плеером, атмосферным свечением обложки и индикаторами нажатых кнопок в полноэкранном плеере, а также добавлен пресет и палитра «Apple & Samsung Glass». Для шторки Android (`OpenDeckAudioHandler`) добавлены раздельные иконки нажатых/отжатых состояний (`ic_shuffle_on`/`ic_shuffle_off`, `ic_repeat_on`/`ic_repeat_off`/`ic_repeat_one`), защита от исчезновения уведомления при смене трека, поддержка системных команд repeat/shuffle и корректная настройка `notificationColor` и масштабирования обложек.
* **1.7.0 — оффлайн, плейлисты и плагины:** повторное скачивание трека больше не запускает сеть и BPM-анализ заново — реальный файл в кэше проверяется до запроса; повреждённые/исчезнувшие файлы автоматически перекачиваются, а тег «оффлайн» не показывается без настоящего аудио. В «Коллекции» можно скрыть любой загруженный плейлист, вернуть его из вкладки «Скрытые» или удалить локальный плейлист только после явного подтверждения (аудиофайлы при этом сохраняются). В «Плагинах» появились вкладки «Основные / Встроенные / Скрытые», переключатель автозапуска для каждого плагина и перенесённое из Настроек управление ядром; настройки плагинов и автозапуск сохраняются между запусками.
* **Android-уведомление 1.7.0:** стандартные prev/play-next вынесены в валидные компактные слоты, shuffle/repeat идут отдельными дополнительными действиями, убраны перечёркнутые иконки, которые выглядели как наложение. Это устраняет сдвиг/наложение кнопок и сбивание повтора на разных версиях Android.
* **Pure-Rust DSP-ядро (`native/rust_audio_engine`):** `symphonia` (MP3/AAC/FLAC/OGG/WAV) + `rustfft` (60 FPS эквалайзер с пулом C-буферов без аллокаций) + Pure-Rust BPM-анализатор (±2 BPM) + детектор тишины.
* **Оффлайн-кэш и перенос библиотеки:** `isar_community` + атомарная загрузка в `cacheDir/<source>_<sourceId>.<ext>` + кроссплатформенный ZIP-экспорт/импорт (только JSON + кэш, без бинарников Isar, с переписыванием `localPath` и опциональным шифрованием токенов PBKDF2 + Encrypt-then-MAC).

---

## Архитектура: ядро + плагины (Dart Pub Workspace)

Проект построен как **Dart Pub Workspace** (`workspace:` в корневом `pubspec.yaml`). Ядро (`kernel/`) является pure-Dart пакетом и **не содержит бизнес-логики или Flutter-зависимостей**. Все возможности монтируются из YAML-профилей ([profile.mobile.yaml](profiles/profile.mobile.yaml), [profile.desktop.yaml](profiles/profile.desktop.yaml)).

Ключевые примитивы ядра (`kernel/`):
* `EffectScope` — регистрация обратимых побочных эффектов (`add`, `addAsync`, `trackTimer`, `trackSubscription`, `createChild`) с гарантированной отменой в строгом **LIFO**-порядке.
* `AppContext` — `provide` / `get` / `tryGet`, реактивная инъекция `inject` / `injectScoped`, обратимая обёртка `intercept`, изоляция пространств имён `isolate`, блоковый `effect()` и шина событий `emit` / `on` / `listen`.
* `PluginManager` — транзакционное монтирование (`mount`, `mountProfile`) с откатом эффектов при ошибке и LIFO `disposeAll()`.
* `ProfileLoader` — pure-Dart парсер и валидатор YAML-профилей.

### Как добавить новый источник музыки (например, Deezer)

Ядро, `MusicRepository`, `QueueRepository` и UI **не меняются**:
1. Создайте пакет `plugins/music_source_deezer/` с реализацией `Plugin` + `MusicSource` (включая собственный `_filterAds`) и вызовите `ctx.provide<MusicSource>('music_source:deezer', ...)`.
2. Добавьте пакет в `workspace:` в `pubspec.yaml`, зарегистрируйте фабрику в `PluginRegistry` и допишите одну строку `- id: music_source:deezer` в `profiles/profile.*.yaml`.

---

## Структура проекта

```text
OpenDeckMusic/
├── kernel/                             # Pure-Dart ядро (AppContext, PluginManager, EffectScope, ProfileLoader)
├── plugins/
│   ├── plugin_stub/                    # Диагностический плагин-заглушка (dev:stub_probe)
│   ├── dsp_engine/                     # Прямой dart:ffi мост к Rust (audio_engine.dart)
│   ├── dsp_bpm/                        # Плагин анализа BPM и тишины (dsp:bpm)
│   ├── dsp_visualizer/                 # Плагин 60 FPS FFT с пулом C-буферов (dsp:visualizer)
│   ├── music_source_api/               # Доменные сущности, PlaybackSource, MusicSourceCatalog
│   ├── music_source_yandex/            # Яндекс.Музыка + _filterAds (music_source:yandex)
│   ├── music_source_youtube/           # YouTube Music + _filterAds (music_source:youtube_music)
│   ├── music_source_spotify/           # Spotify PKCE + _filterAds (music_source:spotify)
│   ├── music_source_local/             # Локальные аудиофайлы + ID3v1 (music_source:local_files)
│   ├── player_audio_service/           # audio_service + just_audio + media_kit (player:audio_service)
│   ├── exporter_zip/                   # ZIP JSON-бэкап + PBKDF2/HMAC шифрование (exporter:zip)
│   ├── ui_theme_dark/                  # Dark / AMOLED-dark ThemeData & DesignTokens (ui:theme_dark)
│   └── integration_lastfm/             # Desktop Last.fm scrobbler через injectScoped
├── profiles/
│   ├── profile.mobile.yaml
│   └── profile.desktop.yaml
├── native/rust_audio_engine/           # Pure-Rust DSP крейт (symphonia + rustfft + BPM + C-ABI)
├── lib/
│   ├── main.dart, app.dart
│   ├── core/                           # di/, router/, theme/, update/ (UpdateChecker)
│   ├── data/                           # local/ (isar_community модели + IsarService), repositories/
│   ├── domain/                         # entities/, audio/, usecases/ (download, export, import)
│   ├── features/                       # auth/, player/, library/, queue/, wave/, settings/
│   └── shared/widgets/                 # AppShell, MiniPlayerBar
├── test/                               # Unit, widget, golden FFT, Isar, ZIP, E2E integration tests
├── .github/workflows/release.yml       # Мультиплатформенный CI/CD (Windows, Linux, macOS, Android, iOS)
├── config.yaml                         # Конфигурация flutter_release_x (FRX)
└── pubspec.yaml
```

---

## Локальная сборка

### Предварительные требования
* **Flutter SDK** `>= 3.50` (`Dart >= 3.14`)
* **Rust toolchain** (`rustup`, `cargo`, MSVC на Windows)
* **Windows:** Visual Studio с C++ Desktop workload и CMake
* **Android:** JDK 17, Android SDK (`cmdline-tools`, NDK), `rustup target add aarch64-linux-android armv7-linux-androideabi`, `cargo install cargo-ndk`

### Сборка под Windows
```powershell
# 1. Собрать нативную Rust DSP библиотеку (rust_audio_engine.dll)
.\native\rust_audio_engine\build_windows.ps1

# 2. Установить зависимости workspace и сгенерировать Isar-схемы
flutter pub get
dart run build_runner build

# 3. Запустить в debug или собрать release (DLL копируется CMake автоматически)
flutter run -d windows
flutter build windows --release
```

### Сборка под Android
```powershell
# 1. Собрать librust_audio_engine.so для arm64-v8a и armeabi-v7a
.\native\rust_audio_engine\build_android.ps1

# 2. Собрать релизный APK
flutter pub get
dart run build_runner build
flutter build apk --release
```

---

## План тестирования и запуск

| Уровень | Что проверяется | Команда |
|---|---|---|
| **Rust Unit** | 11 темпов BPM (75–174 BPM, ±2 BPM), FFT-бин 1000 Гц, silence detector, Symphonia WAV decode | `cargo test --manifest-path native/rust_audio_engine/Cargo.toml` |
| **Kernel & Stub Unit** | `EffectScope` LIFO, `provide`/`get`/`injectScoped`/`intercept`/`isolate`, транзакционный `mountProfile`, 0 утечек | `dart test kernel/test` и `dart test plugins/plugin_stub/test` |
| **FFI & DSP Plugins** | C-ABI, BPM/FFT/silence через `dart:ffi`, `Isolate.run` WAV, 60 FPS пул C-буферов + освобождение памяти | `dart test plugins/dsp_engine/test` и `dart test plugins/dsp_visualizer/test` |
| **Ad-Filter Unit (70+)** | `_filterAds` по 24+ реальных кейсов на Яндекс, YouTube Music, Spotify + локальный ID3v1 сканер | `dart test plugins/music_source_*/test` |
| **Isar, Auth PKCE, Player, Cache, ZIP, Update, E2E** | Нативный Isar, `infiniteMix` (36 треков + горячий 4-й источник), RFC 7636 PKCE, `LoopbackOAuthServer`, оффлайн-плеер + Rust BPM, ZIP round-trip + Zip-Slip + шифрование токенов, `UpdateChecker`, сквозной E2E | `flutter test` |
| **Golden FFT** | Детерминированный PCM → Rust `rustfft` → попиксельный эталон `CustomPainter` | `flutter test test/fft_visualizer_golden_test.dart` |
