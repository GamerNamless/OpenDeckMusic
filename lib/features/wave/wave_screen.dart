import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_controller.dart';

class WaveScreen extends ConsumerWidget {
  const WaveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final authAsync = ref.watch(authControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Моя волна'),
        actions: [
          IconButton(
            tooltip: 'Подключение сервисов',
            onPressed: () => context.push(AppRoutes.auth),
            icon: const Icon(Icons.key_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tokens.accent.withValues(alpha: 0.22),
                  tokens.surfaceElevated,
                  tokens.surface,
                ],
              ),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.waves_rounded, color: tokens.accent, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Единый поток рекомендаций',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Подключите аккаунты Яндекс.Музыки, YouTube Music и Spotify — '
                  'рекомендации объединяются в round-robin поток без рекламы.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => context.push(AppRoutes.auth),
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('Подключить сервисы'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          authAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const SizedBox.shrink(),
            data: (services) => Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final service in services)
                  _SourceBadge(
                    name: service.displayName,
                    status: service.isConnected ? 'Подключён' : 'Не подключён',
                    connected: service.isConnected,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  const _SourceBadge({
    required this.name,
    required this.status,
    required this.connected,
  });

  final String name;
  final String status;
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: connected ? tokens.accentSecondary : tokens.textSecondary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleMedium),
              Text(status, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}
