import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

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
                    onPressed: () {
                      final presenter = ref.read(
                        authPresenterFactoryProvider,
                      )(context);
                      ref
                          .read(authControllerProvider.notifier)
                          .connect(service.sourceId, presenter);
                    },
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
