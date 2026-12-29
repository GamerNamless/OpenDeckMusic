import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_music_source_spotify/music_source_spotify.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/theme/app_theme.dart';
import 'auth_controller.dart';
import 'platform_auth_presenter.dart';

/// Factory provider allowing widget tests to supply a mock [AuthPresenter].
final authPresenterFactoryProvider =
    Provider<AuthPresenter Function(BuildContext)>(
      (ref) => PlatformAuthPresenter.new,
    );

class AuthScreen extends ConsumerWidget {
  const AuthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final statusesAsync = ref.watch(authControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Подключение сервисов')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: ListTile(
              leading: Icon(Icons.lock_outline_rounded, color: tokens.accent),
              title: const Text('Защищённое хранение токенов'),
              subtitle: const Text(
                'Все OAuth-токены и cookies сохраняются исключительно в '
                'системном хранилище (Keychain / Keystore / Credential Manager / libsecret).',
              ),
            ),
          ),
          const SizedBox(height: 16),
          statusesAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (error, _) => Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: const Text('Не удалось загрузить список сервисов'),
                subtitle: Text('$error'),
              ),
            ),
            data: (services) => Column(
              children: [
                for (final service in services) ...[
                  _AuthServiceCard(service: service),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AuthServiceCard extends ConsumerWidget {
  const _AuthServiceCard({required this.service});

  final AuthServiceStatus service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final statusColor =
        service.isConnected ? tokens.accentSecondary : tokens.textSecondary;

    return Card(
      key: Key('auth-card-${service.sourceId}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        service.displayName,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        service.isConnected ? 'Подключён' : 'Не подключён',
                        key: Key('auth-status-${service.sourceId}'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
                if (service.isBusy)
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (service.isLocalOnly)
                  const Chip(label: Text('Оффлайн'))
                else if (service.isConnected)
                  OutlinedButton(
                    key: Key('auth-action-${service.sourceId}'),
                    onPressed: () {
                      ref
                          .read(authControllerProvider.notifier)
                          .disconnect(service.sourceId);
                    },
                    child: const Text('Отключить'),
                  )
                else
                  FilledButton(
                    key: Key('auth-action-${service.sourceId}'),
                    onPressed: () => _handleConnect(context, ref),
                    child: const Text('Подключить'),
                  ),
              ],
            ),
            if (service.errorMessage != null) ...[
              const SizedBox(height: 10),
              Text(
                service.errorMessage!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final cap in service.capabilities)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(_capabilityLabel(cap)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleConnect(BuildContext context, WidgetRef ref) async {
    final presenter = ref.read(authPresenterFactoryProvider)(context);

    // Free-friendly Spotify connect dialog (NO Premium required!):
    // supports Public Playlist URLs (zero login), Free `sp_dc` cookie, or PKCE Client ID.
    if (service.sourceId == SpotifyMusicSource.sourceKey &&
        presenter is PlatformAuthPresenter) {
      if (!context.mounted) return;
      final setup = await showDialog<_SpotifyConnectChoice?>(
        context: context,
        builder: (_) => const _SpotifyFreeConnectDialog(),
      );
      if (setup == null || !context.mounted) return;
      if (setup.cookies != null && setup.cookies!.isNotEmpty) {
        await ref
            .read(authControllerProvider.notifier)
            .connect(
              service.sourceId,
              _DirectCookieAuthPresenter(setup.cookies!),
            );
        return;
      }
      if (setup.manualToken != null && setup.manualToken!.isNotEmpty) {
        await ref
            .read(authControllerProvider.notifier)
            .connect(
              service.sourceId,
              _DirectTokenAuthPresenter(setup.manualToken!),
            );
        return;
      }
      if (setup.clientId != null && setup.clientId!.isNotEmpty) {
        final vault = ref.read(tokenVaultProvider);
        await vault.saveSession(
          SpotifyMusicSource.clientIdVaultKey,
          AuthSession(accessToken: setup.clientId!),
        );
        await ref
            .read(kernelProvider.notifier)
            .updatePluginConfig(
              SpotifyMusicSourcePlugin.pluginId,
              {'clientId': setup.clientId!},
            );
      }
    }

    if (!context.mounted) return;
    await ref
        .read(authControllerProvider.notifier)
        .connect(service.sourceId, presenter);
  }

  static String _capabilityLabel(PluginCapability capability) =>
      switch (capability) {
        PluginCapability.recommendations => 'Волна',
        PluginCapability.likes => 'Лайки',
        PluginCapability.playlists => 'Плейлисты',
        PluginCapability.search => 'Поиск',
        PluginCapability.directStream => 'Поток',
        PluginCapability.previewOnly => 'Превью',
        PluginCapability.remoteControl => 'Connect',
        PluginCapability.localFiles => 'Локально',
      };
}

class _SpotifyConnectChoice {
  const _SpotifyConnectChoice({
    this.cookies,
    this.clientId,
    this.manualToken,
  });

  final String? cookies;
  final String? clientId;
  final String? manualToken;
}

class _SpotifyFreeConnectDialog extends StatefulWidget {
  const _SpotifyFreeConnectDialog();

  @override
  State<_SpotifyFreeConnectDialog> createState() =>
      _SpotifyFreeConnectDialogState();
}

class _SpotifyFreeConnectDialogState extends State<_SpotifyFreeConnectDialog> {
  int _mode = 0; // 0 = Public Links (no login/no Premium), 1 = Free sp_dc cookie, 2 = PKCE/Token
  String? _validationError;
  final TextEditingController _linksCtrl = TextEditingController();
  final TextEditingController _cookieCtrl = TextEditingController();
  final TextEditingController _clientCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();

  Future<void> _pasteInto(TextEditingController target) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty && mounted) {
      target.text = text;
      setState(() => _validationError = null);
    }
  }

  @override
  void dispose() {
    _linksCtrl.dispose();
    _cookieCtrl.dispose();
    _clientCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Подключение Spotify (без Premium)'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('Публичные ссылки'),
                    selected: _mode == 0,
                    onSelected: (_) => setState(() {
                      _mode = 0;
                      _validationError = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Free cookie (sp_dc)'),
                    selected: _mode == 1,
                    onSelected: (_) => setState(() {
                      _mode = 1;
                      _validationError = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('PKCE / Токен'),
                    selected: _mode == 2,
                    onSelected: (_) => setState(() {
                      _mode = 2;
                      _validationError = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_mode == 0) ...[
                const Text(
                  'Работает БЕЗ Premium и БЕЗ аккаунта разработчика!\n'
                  'Вставьте одну или несколько ссылок на открытые плейлисты или альбомы Spotify — '
                  'треки подгрузятся напрямую, а полная аудиодорожка автоматически найдётся через Яндекс / YouTube Music.',
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _linksCtrl,
                  maxLines: 4,
                  onChanged: (_) {
                    if (_validationError != null) {
                      setState(() => _validationError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Ссылки на плейлисты/альбомы Spotify',
                    hintText: 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Вставить из буфера',
                      onPressed: () => _pasteInto(_linksCtrl),
                      icon: const Icon(Icons.paste_rounded, size: 18),
                    ),
                  ),
                ),
              ] else if (_mode == 1) ...[
                const Text(
                  'Для БЕСПЛАТНОГО аккаунта Spotify (без Developer Dashboard и без Premium):\n'
                  '1. Откройте open.spotify.com и войдите в обычный бесплатный аккаунт.\n'
                  '2. Нажмите F12 → Application → Cookies → open.spotify.com → скопируйте значение sp_dc.\n'
                  '3. Вставьте значение sp_dc ниже.',
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://open.spotify.com/'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('Открыть open.spotify.com'),
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _cookieCtrl,
                  obscureText: true,
                  onChanged: (_) {
                    if (_validationError != null) {
                      setState(() => _validationError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Cookie sp_dc (значение или строка Cookie)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: 'Вставить из буфера',
                      onPressed: () => _pasteInto(_cookieCtrl),
                      icon: const Icon(Icons.paste_rounded, size: 18),
                    ),
                  ),
                ),
              ] else ...[
                const Text(
                  'Для владельцев Spotify Developer App (OAuth PKCE) или готового Bearer-токена:',
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Expanded(
                      child: SelectableText(
                        SpotifyMusicSource.defaultCallbackUri,
                        style: TextStyle(fontFamily: 'Consolas', fontSize: 11.5),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Скопировать Redirect URI',
                      onPressed: () async {
                        await Clipboard.setData(
                          const ClipboardData(
                            text: SpotifyMusicSource.defaultCallbackUri,
                          ),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Redirect URI скопирован в буфер'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded, size: 17),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _clientCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Spotify Client ID (необязательно если есть токен)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _tokenCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Или готовый Bearer access_token',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              if (_validationError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _validationError!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () {
            if (_mode == 0) {
              final raw = _linksCtrl.text.trim();
              if (raw.isEmpty) {
                setState(
                  () => _validationError =
                      'Вставьте хотя бы одну ссылку на плейлист или альбом Spotify.',
                );
                return;
              }
              Navigator.of(context).pop(
                _SpotifyConnectChoice(cookies: 'public_links:$raw'),
              );
            } else if (_mode == 1) {
              final raw = _cookieCtrl.text.trim();
              if (raw.isEmpty) {
                setState(
                  () => _validationError =
                      'Введите значение cookie sp_dc из браузера.',
                );
                return;
              }
              Navigator.of(context).pop(_SpotifyConnectChoice(cookies: raw));
            } else {
              final tok = _tokenCtrl.text.trim();
              final cid = _clientCtrl.text.trim();
              if (tok.isNotEmpty) {
                Navigator.of(context).pop(
                  _SpotifyConnectChoice(manualToken: tok),
                );
              } else if (cid.isNotEmpty) {
                Navigator.of(context).pop(_SpotifyConnectChoice(clientId: cid));
              } else {
                setState(
                  () => _validationError =
                      'Укажите Spotify Client ID или готовый Bearer-токен.',
                );
              }
            }
          },
          child: const Text('Подключить'),
        ),
      ],
    );
  }
}

class _DirectCookieAuthPresenter implements AuthPresenter {
  const _DirectCookieAuthPresenter(this.cookies);
  final String cookies;

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async =>
      AuthResult(cookies: cookies);
}

class _DirectTokenAuthPresenter implements AuthPresenter {
  const _DirectTokenAuthPresenter(this.token);
  final String token;

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async =>
      AuthResult(manualToken: token);
}
