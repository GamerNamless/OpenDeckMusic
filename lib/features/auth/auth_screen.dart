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

    // For real Spotify PKCE flow on desktop/mobile: ensure a valid Spotify
    // Developer Client ID is configured before launching Spotify OAuth.
    if (service.sourceId == SpotifyMusicSource.sourceKey &&
        presenter is PlatformAuthPresenter) {
      final kernel = await ref.read(kernelProvider.future);
      final source = MusicSourceCatalog(kernel.context).findById('spotify');
      if (source is SpotifyMusicSource && !source.hasCustomClientId) {
        if (!context.mounted) return;
        final setup = await _showSpotifySetupDialog(context);
        if (setup == null || !context.mounted) return;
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
    }

    if (!context.mounted) return;
    await ref
        .read(authControllerProvider.notifier)
        .connect(service.sourceId, presenter);
  }

  Future<({String? clientId, String? manualToken})?> _showSpotifySetupDialog(
    BuildContext context,
  ) async {
    final clientCtrl = TextEditingController();
    final tokenCtrl = TextEditingController();
    var useManualToken = false;
    try {
      return await showDialog<({String? clientId, String? manualToken})?>(
        context: context,
        builder: (dialogCtx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('Настройка Spotify PKCE'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Spotify требует Client ID вашего приложения (бесплатно в Spotify Developer Dashboard, без client_secret):',
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '1. Откройте developer.spotify.com/dashboard → Create App.\n'
                    '2. В Redirect URIs добавьте точно эту ссылку:',
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Expanded(
                        child: SelectableText(
                          SpotifyMusicSource.defaultCallbackUri,
                          style: TextStyle(
                            fontFamily: 'Consolas',
                            fontSize: 12,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Скопировать Redirect URI',
                        onPressed: () {
                          Clipboard.setData(
                            const ClipboardData(
                              text: SpotifyMusicSource.defaultCallbackUri,
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 18),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => launchUrl(
                        Uri.parse('https://developer.spotify.com/dashboard'),
                        mode: LaunchMode.externalApplication,
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Открыть Spotify Dashboard'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!useManualToken)
                    TextField(
                      controller: clientCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Spotify Client ID (32 символа)',
                        border: OutlineInputBorder(),
                      ),
                    )
                  else
                    TextField(
                      controller: tokenCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Spotify Bearer access_token',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  const SizedBox(height: 6),
                  TextButton(
                    onPressed: () => setDialogState(
                      () => useManualToken = !useManualToken,
                    ),
                    child: Text(
                      useManualToken
                          ? 'Использовать Client ID (PKCE)'
                          : 'Или вставить готовый Bearer-токен вручную',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(null),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () {
                  if (useManualToken) {
                    final tok = tokenCtrl.text.trim();
                    if (tok.isEmpty) return;
                    Navigator.of(dialogCtx).pop((
                      clientId: null,
                      manualToken: tok,
                    ));
                  } else {
                    final cid = clientCtrl.text.trim();
                    if (cid.isEmpty) return;
                    Navigator.of(dialogCtx).pop((
                      clientId: cid,
                      manualToken: null,
                    ));
                  }
                },
                child: const Text('Продолжить'),
              ),
            ],
          ),
        ),
      );
    } finally {
      clientCtrl.dispose();
      tokenCtrl.dispose();
    }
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

class _DirectTokenAuthPresenter implements AuthPresenter {
  const _DirectTokenAuthPresenter(this.token);
  final String token;

  @override
  Future<AuthResult?> presentAuth(AuthRequest request) async =>
      AuthResult(manualToken: token);
}
