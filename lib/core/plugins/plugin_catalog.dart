import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

enum PluginCategory {
  musicSource('Источники музыки'),
  audioDsp('Аудио и DSP'),
  ui('Интерфейс'),
  system('Система'),
  tools('Инструменты'),
  debug('Отладка');

  const PluginCategory(this.label);
  final String label;
}

/// Human-readable metadata and description for every built-in plugin.
@immutable
class PluginDescriptor {
  const PluginDescriptor({
    required this.id,
    required this.title,
    required this.category,
    required this.description,
    required this.icon,
    this.isCore = false,
    this.isDebug = false,
    this.isConfigurable = false,
    this.isBuiltIn = true,
  });

  final String id;
  final String title;
  final PluginCategory category;
  final String description;
  final IconData icon;
  final bool isCore;
  final bool isDebug;
  final bool isConfigurable;
  final bool isBuiltIn;
}

/// Complete registry of ALL built-in OpenDeck Music plugins embedded into the
/// application binary, with Russian titles, categories, and descriptions.
abstract final class PluginCatalog {
  static const List<PluginDescriptor> builtInPlugins = <PluginDescriptor>[
    PluginDescriptor(
      id: 'music_source:yandex',
      title: 'Яндекс.Музыка',
      category: PluginCategory.musicSource,
      description:
          'Подключает «Мою волну», все любимые треки, личные/лайкнутые/сгенерированные '
          'плейлисты, поиск, 2-шаговый MP3-поток и встроенный фильтр рекламы (TrackWithAds).',
      icon: Icons.music_note_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'music_source:spotify',
      title: 'Spotify',
      category: PluginCategory.musicSource,
      description:
          'Авторизация OAuth 2.0 PKCE без client_secret, рекомендации, любимые треки, '
          'плейлисты с полной пагинацией и фильтр недоступных/рекламных элементов.',
      icon: Icons.album_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'music_source:youtube_music',
      title: 'YouTube Music',
      category: PluginCategory.musicSource,
      description:
          'InnerTube API с подписью SAPISIDHASH, лента рекомендаций, лайки, плейлисты, '
          'поиск, прямой аудиопоток и фильтр подкастов/UGC/рекламы.',
      icon: Icons.play_circle_outline_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'music_source:local_files',
      title: 'Локальные файлы',
      category: PluginCategory.musicSource,
      description:
          'Сканирует выбранные папки на диске (MP3, FLAC, M4A, OGG, WAV, AAC), '
          'читает ID3v1-теги и позволяет слушать музыку полностью оффлайн.',
      icon: Icons.folder_open_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'player:audio_service',
      title: 'Аудиоплеер (media_kit / audio_service)',
      category: PluginCategory.audioDsp,
      description:
          'Движок воспроизведения: прямой libmpv на Windows/Linux и фоновый '
          'audio_service + just_audio с медиа-кнопками и уведомлениями на Android/iOS.',
      icon: Icons.headphones_rounded,
      isCore: true,
    ),
    PluginDescriptor(
      id: 'dsp:bpm',
      title: 'Анализатор BPM и тишины (Rust DSP)',
      category: PluginCategory.audioDsp,
      description:
          'Нативное Rust-ядро (symphonia + rustfft) для точного определения темпа (±2 BPM) '
          'скачанных треков и фильтрации медиатеки по BPM.',
      icon: Icons.speed_rounded,
    ),
    PluginDescriptor(
      id: 'dsp:visualizer',
      title: 'FFT-эквалайзер 60 FPS (Rust DSP)',
      category: PluginCategory.audioDsp,
      description:
          'Спектральный анализ в реальном времени через Rust rustfft с пулом C-буферов '
          'без аллокаций и настройкой числа полос (16 / 32 / 48).',
      icon: Icons.equalizer_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'ui:theme_dark',
      title: 'Оформление OpenDeck Неон',
      category: PluginCategory.ui,
      description:
          'Оформление OpenDeck Неон и Apple/Samsung Glass: 11 акцентных палитр, '
          '9 встроенных стилей, живая настройка карточек и круговой выбор цветов HSV.',
      icon: Icons.palette_outlined,
      isCore: true,
    ),
    PluginDescriptor(
      id: 'exporter:zip',
      title: 'Перенос библиотеки (ZIP-бэкап)',
      category: PluginCategory.tools,
      description:
          'Кроссплатформенный экспорт и импорт треков, плейлистов, лайков, оффлайн-кэша '
          'в JSON + ZIP с переписыванием localPath и шифрованием токенов (PBKDF2 + HMAC).',
      icon: Icons.archive_outlined,
    ),
    PluginDescriptor(
      id: 'system:update_checker',
      title: 'Модуль обновлений (GitHub Releases)',
      category: PluginCategory.system,
      description:
          'Системный модуль проверки и встроенной установки релизов с GitHub: '
          'прогресс, проверка SHA-256 и обновление без браузера.',
      icon: Icons.system_update_rounded,
      isCore: true,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'system:cache_manager',
      title: 'Менеджер кэша и хранилища',
      category: PluginCategory.system,
      description:
          'Безопасная очистка временных файлов, старых установщиков и обложек. '
          'Оффлайн-треки защищены и заблокированы от случайного удаления.',
      icon: Icons.cleaning_services_outlined,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'system:backup_scheduler',
      title: 'Авто-бэкап метаданных',
      category: PluginCategory.system,
      description:
          'Автоматические снимки плейлистов, лайков, тегов и оформления в JSON '
          '(без токенов и аудиофайлов) с ротацией копий и поддержкой облачной папки.',
      icon: Icons.backup_outlined,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'system:stats',
      title: 'Локальная статистика прослушиваний',
      category: PluginCategory.system,
      description:
          '100% оффлайн-история последних треков, топ артистов и источников '
          'для умного плейлиста «Недавно слушали» без отправки данных наружу.',
      icon: Icons.bar_chart_rounded,
    ),
    PluginDescriptor(
      id: 'system:network_proxy',
      title: 'Сеть, прокси и экономия трафика',
      category: PluginCategory.system,
      description:
          'HTTP-прокси, режим экономии мобильного трафика и политика повторов '
          'для стабильной работы музыкальных источников.',
      icon: Icons.wifi_protected_setup_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'dsp:equalizer',
      title: 'Эквалайзер 10 полос и ReplayGain',
      category: PluginCategory.audioDsp,
      description:
          '10-полосный параметрический эквалайзер с 7 пресетами, предусилением '
          'и выравниванием громкости (dynaudnorm) на ПК (libmpv).',
      icon: Icons.graphic_eq_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'integration:lyrics',
      title: 'Тексты песен (.lrc / LRCLIB)',
      category: PluginCategory.tools,
      description:
          'Синхронизированные тексты прямо в полноэкранном плеере: сначала локальный '
          '.lrc рядом с файлом, затем LRCLIB API с автопрокруткой и переходом по строке.',
      icon: Icons.lyrics_outlined,
    ),
    PluginDescriptor(
      id: 'integration:lastfm_scrobbler',
      title: 'Last.fm Скробблер',
      category: PluginCategory.tools,
      description:
          'Автоматически отслеживает прослушивания через реактивный injectScoped ядра '
          'и отправляет скроббл в Last.fm после 50% трека.',
      icon: Icons.radio_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'system:hotkeys',
      title: 'Глобальные горячие клавиши',
      category: PluginCategory.system,
      description:
          'Медиа-клавиши и сочетания Ctrl+Alt+Space/←/→/M работают даже '
          'при свёрнутом в трей окне (Windows Win32 RegisterHotKey).',
      icon: Icons.keyboard_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'integration:discord_rpc',
      title: 'Discord Rich Presence',
      category: PluginCategory.tools,
      description:
          'Отображает текущий трек и прогресс в статусе Discord Desktop '
          'через локальный IPC без сторонних библиотек (безопасный offline fallback).',
      icon: Icons.headset_mic_outlined,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'integration:streamer_overlay',
      title: 'Алерт для стримеров (OBS Overlay)',
      category: PluginCategory.tools,
      description:
          'Отдельный плагин для стримов (OBS / Twitch / YouTube): локальный HTTP + SSE сервер '
          'с прозрачным анимированным алертом (обложка, автор, название, иконка сервиса, теги и прогресс).',
      icon: Icons.live_tv_rounded,
      isConfigurable: true,
    ),
    PluginDescriptor(
      id: 'dev:stub_probe',
      title: 'Диагностический зонд ядра',
      category: PluginCategory.debug,
      description:
          'Служебный плагин проверки жизненного цикла ядра (mount / dispose и LIFO-очистка '
          'эффектов и таймеров без утечек). Можно скрыть в настройках видимости.',
      icon: Icons.bug_report_outlined,
      isDebug: true,
    ),
  ];

  static final Map<String, PluginDescriptor> _byId = {
    for (final d in builtInPlugins) d.id: d,
  };

  static List<String> get allBuiltInIds =>
      builtInPlugins.map((d) => d.id).toList(growable: false);

  static PluginDescriptor describe(String pluginId) {
    final known = _byId[pluginId];
    if (known != null) return known;
    return PluginDescriptor(
      id: pluginId,
      title: pluginId,
      category: pluginId.startsWith('music_source:')
          ? PluginCategory.musicSource
          : pluginId.startsWith('dsp:')
          ? PluginCategory.audioDsp
          : pluginId.startsWith('ui:')
          ? PluginCategory.ui
          : pluginId.startsWith('system:')
          ? PluginCategory.system
          : pluginId.startsWith('dev:')
          ? PluginCategory.debug
          : PluginCategory.tools,
      description: 'Пользовательский плагин, подключённый через YAML-профиль.',
      icon: Icons.extension_rounded,
      isBuiltIn: false,
    );
  }
}

/// Controls visibility of the Plugins tab, Settings plugin block, debug plugins,
/// and individually hidden plugins.
@immutable
class PluginVisibilityState {
  const PluginVisibilityState({
    this.showPluginsTab = true,
    this.showStreamerTab = true,
    this.showPluginsInSettings = true,
    this.showHiddenPlugins = false,
    this.hideDebugPlugins = false,
    this.hiddenPluginIds = const <String>{},
  });

  final bool showPluginsTab;
  final bool showStreamerTab;
  final bool showPluginsInSettings;
  final bool showHiddenPlugins;
  final bool hideDebugPlugins;
  final Set<String> hiddenPluginIds;

  bool isHidden(String pluginId) {
    if (hiddenPluginIds.contains(pluginId)) return true;
    if (hideDebugPlugins && PluginCatalog.describe(pluginId).isDebug) {
      return true;
    }
    return false;
  }

  bool isVisibleInList(String pluginId) {
    if (showHiddenPlugins) return true;
    return !isHidden(pluginId);
  }

  PluginVisibilityState copyWith({
    bool? showPluginsTab,
    bool? showStreamerTab,
    bool? showPluginsInSettings,
    bool? showHiddenPlugins,
    bool? hideDebugPlugins,
    Set<String>? hiddenPluginIds,
  }) {
    return PluginVisibilityState(
      showPluginsTab: showPluginsTab ?? this.showPluginsTab,
      showStreamerTab: showStreamerTab ?? this.showStreamerTab,
      showPluginsInSettings:
          showPluginsInSettings ?? this.showPluginsInSettings,
      showHiddenPlugins: showHiddenPlugins ?? this.showHiddenPlugins,
      hideDebugPlugins: hideDebugPlugins ?? this.hideDebugPlugins,
      hiddenPluginIds: hiddenPluginIds ?? this.hiddenPluginIds,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'showPluginsTab': showPluginsTab,
    'showStreamerTab': showStreamerTab,
    'showPluginsInSettings': showPluginsInSettings,
    'showHiddenPlugins': showHiddenPlugins,
    'hideDebugPlugins': hideDebugPlugins,
    'hiddenPluginIds': hiddenPluginIds.toList(),
  };

  static PluginVisibilityState fromJson(Map<String, dynamic> json) {
    final rawHidden = json['hiddenPluginIds'];
    return PluginVisibilityState(
      showPluginsTab: (json['showPluginsTab'] as bool?) ?? true,
      showStreamerTab: (json['showStreamerTab'] as bool?) ?? true,
      showPluginsInSettings: (json['showPluginsInSettings'] as bool?) ?? true,
      showHiddenPlugins: (json['showHiddenPlugins'] as bool?) ?? false,
      hideDebugPlugins: (json['hideDebugPlugins'] as bool?) ?? false,
      hiddenPluginIds: rawHidden is List
          ? Set<String>.unmodifiable(rawHidden.whereType<String>())
          : const <String>{},
    );
  }
}

class PluginVisibilityNotifier extends Notifier<PluginVisibilityState> {
  static const _fileName = 'opendeck_plugin_visibility.json';

  @override
  PluginVisibilityState build() {
    _loadPersisted();
    return const PluginVisibilityState();
  }

  Future<void> _loadPersisted() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$_fileName');
      if (!file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic> && ref.mounted) {
        state = PluginVisibilityState.fromJson(decoded);
      }
    } catch (_) {
      // Safe fallback in headless tests where path_provider is unavailable.
    }
  }

  Future<void> _savePersisted(PluginVisibilityState next) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$_fileName');
      file.writeAsStringSync(jsonEncode(next.toJson()), flush: true);
    } catch (_) {
      // Ignore persistence errors in sandboxed/headless environments.
    }
  }

  void _update(PluginVisibilityState next) {
    state = next;
    _savePersisted(next);
  }

  void setShowPluginsTab(bool value) =>
      _update(state.copyWith(showPluginsTab: value));

  void setShowStreamerTab(bool value) =>
      _update(state.copyWith(showStreamerTab: value));

  void setShowPluginsInSettings(bool value) =>
      _update(state.copyWith(showPluginsInSettings: value));

  void setShowHiddenPlugins(bool value) =>
      _update(state.copyWith(showHiddenPlugins: value));

  void setHideDebugPlugins(bool value) =>
      _update(state.copyWith(hideDebugPlugins: value));

  void togglePluginHidden(String pluginId) {
    final next = Set<String>.from(state.hiddenPluginIds);
    if (!next.remove(pluginId)) {
      next.add(pluginId);
    }
    _update(state.copyWith(hiddenPluginIds: Set<String>.unmodifiable(next)));
  }

  void unhideAll() {
    _update(
      state.copyWith(
        hiddenPluginIds: const <String>{},
        hideDebugPlugins: false,
      ),
    );
  }

  void resetDefaults() => _update(const PluginVisibilityState());

  void applyState(PluginVisibilityState next) => _update(next);
}

final pluginVisibilityProvider =
    NotifierProvider<PluginVisibilityNotifier, PluginVisibilityState>(
      PluginVisibilityNotifier.new,
    );
