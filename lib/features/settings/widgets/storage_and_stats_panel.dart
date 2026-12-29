import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/di/kernel_provider.dart';
import '../../../core/system/backup_scheduler_plugin.dart';
import '../../../core/system/cache_manager_plugin.dart';
import '../../../core/system/listening_stats_plugin.dart';
import '../../../core/system/network_proxy_plugin.dart';
import '../../../core/theme/app_theme.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 МБ';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1.0) return '${mb.toStringAsFixed(1)} МБ';
  return '${(bytes / 1024).toStringAsFixed(0)} КБ';
}

/// Ultra-safe storage & cache cleaner card:
/// - Safe buckets (temp updates, image cache, logs) are selectable freely.
/// - Offline audio cache is LOCKED & unchecked by default.
/// - Liked tracks, playlist members, and pinned tracks are always protected.
/// - User's own local music folders are NEVER touched.
class CacheManagerCard extends ConsumerStatefulWidget {
  const CacheManagerCard({super.key});

  @override
  ConsumerState<CacheManagerCard> createState() => _CacheManagerCardState();
}

class _CacheManagerCardState extends ConsumerState<CacheManagerCard> {
  final Set<CacheBucketKind> _selected = <CacheBucketKind>{
    CacheBucketKind.tempAndUpdates,
    CacheBucketKind.imageCache,
    CacheBucketKind.logsAndReports,
  };
  bool _unlockAudioCleanup = false;
  bool _initialScanTriggered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialScanTriggered) {
      _initialScanTriggered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(cacheManagerControllerProvider.notifier).scan();
        }
      });
    }
  }

  Future<void> _confirmAndClean(CacheManagerState state) async {
    final wantsAudio =
        _unlockAudioCleanup && _selected.contains(CacheBucketKind.offlineAudio);
    if (wantsAudio) {
      final count = state.summary.unprotectedAudioCount;
      final size = _formatBytes(state.summary.unprotectedAudioBytes);
      final protectedCount = state.summary.protectedAudioCount;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Удалить незакреплённый аудиокэш?'),
          content: Text(
            'Будут удалены скачанные треки из кэша приложения ($count шт., $size), '
            'которые НЕ входят в лайки, плейлисты и закреплённые.\n\n'
            'Защищено и останется: $protectedCount треков.\n'
            'Ваши локальные папки с музыкой НЕ затрагиваются.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Удалить кэш'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    await ref
        .read(cacheManagerControllerProvider.notifier)
        .cleanSelected(
          Set<CacheBucketKind>.from(_selected),
          allowDeleteUnprotectedAudio: wantsAudio,
        );
    if (mounted) {
      setState(() {
        _unlockAudioCleanup = false;
        _selected.remove(CacheBucketKind.offlineAudio);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final state = ref.watch(cacheManagerControllerProvider);
    final ctrl = ref.read(cacheManagerControllerProvider.notifier);

    return Card(
      key: const Key('settings-cache-manager-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.cleaning_services_outlined, color: tokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Безопасная очистка кэша',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Всего: ${_formatBytes(state.summary.totalBytes)} • '
                        'можно безопасно очистить: ${_formatBytes(state.summary.safeCleanableBytes)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Пересчитать',
                  onPressed: state.isScanning ? null : ctrl.scan,
                  icon: state.isScanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.accentSecondary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: tokens.accentSecondary.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: tokens.accentSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Защита треков активна: «Безопасная очистка» никогда не удаляет скачанную музыку и локальные папки.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: tokens.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            for (final kind in CacheBucketKind.values)
              Builder(
                builder: (context) {
                  final report = state.summary.buckets[kind];
                  final isAudio = kind == CacheBucketKind.offlineAudio;
                  final locked = isAudio && !_unlockAudioCleanup;
                  final subtitle = isAudio
                      ? '${kind.description}\nЗащищено: ${report?.protectedFileCount ?? 0} шт. • '
                            'Незащищено: ${report?.cleanableFileCount ?? 0} шт. (${_formatBytes(report?.cleanableBytes ?? 0)})'
                      : '${kind.description} (${report?.fileCount ?? 0} ф.)';

                  return CheckboxListTile(
                    key: Key('cache-bucket-${kind.name}'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: !locked && _selected.contains(kind),
                    onChanged: locked
                        ? null
                        : (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(kind);
                              } else {
                                _selected.remove(kind);
                              }
                            });
                          },
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            kind.title,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          _formatBytes(report?.bytes ?? 0),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isAudio
                                ? tokens.textSecondary
                                : tokens.accent,
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontSize: 11),
                    ),
                  );
                },
              ),
            SwitchListTile(
              key: const Key('cache-unlock-audio-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Разблокировать удаление незакреплённого аудиокэша',
                style: TextStyle(fontSize: 12.5),
              ),
              subtitle: const Text(
                'Требует отдельного подтверждения; лайки и плейлисты останутся нетронутыми',
              ),
              value: _unlockAudioCleanup,
              onChanged: (v) {
                setState(() {
                  _unlockAudioCleanup = v;
                  if (!v) _selected.remove(CacheBucketKind.offlineAudio);
                });
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('cache-clean-safe-btn'),
                  onPressed: state.isCleaning ? null : ctrl.cleanSafeOnly,
                  icon: const Icon(Icons.auto_delete_outlined, size: 17),
                  label: const Text('Безопасная очистка (без треков)'),
                ),
                if (_selected.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('cache-clean-selected-btn'),
                    onPressed: state.isCleaning
                        ? null
                        : () => _confirmAndClean(state),
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: const Text('Очистить выбранное'),
                  ),
              ],
            ),
            if (state.lastMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                state.lastMessage!,
                key: const Key('cache-manager-status'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.accentSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Auto-backup schedule card (`system:backup_scheduler`).
class BackupSchedulerCard extends ConsumerWidget {
  const BackupSchedulerCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final state = ref.watch(backupSchedulerControllerProvider);
    final kernelCtrl = ref.read(kernelProvider.notifier);

    return Card(
      key: const Key('settings-backup-scheduler-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.backup_outlined, color: tokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Авто-бэкап метаданных (JSON)',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Плейлисты, лайки, теги и оформление (без токенов и аудио)',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: state.enabled,
                  onChanged: (enabled) => kernelCtrl.updatePluginConfig(
                    BackupSchedulerPlugin.pluginId,
                    <String, Object?>{'enabled': enabled},
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final days in const [1, 3, 7, 30])
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('Раз в $days дн.'),
                    selected: state.intervalDays == days,
                    onSelected: (_) => kernelCtrl.updatePluginConfig(
                      BackupSchedulerPlugin.pluginId,
                      <String, Object?>{'intervalDays': days},
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              key: const Key('backup-snapshot-now-btn'),
              onPressed: state.isRunning
                  ? null
                  : () => ref
                        .read(backupSchedulerControllerProvider.notifier)
                        .createSnapshotNow(),
              icon: const Icon(Icons.save_outlined, size: 17),
              label: const Text('Сделать снимок сейчас'),
            ),
            if (state.lastBackupPath != null) ...[
              const SizedBox(height: 6),
              Text(
                'Последний снимок: ${state.lastBackupPath}',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.accentSecondary),
              ),
            ],
            if (state.lastError != null) ...[
              const SizedBox(height: 6),
              Text(
                state.lastError!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 100% local listening statistics card (`system:stats`).
class ListeningStatsCard extends ConsumerWidget {
  const ListeningStatsCard({super.key});

  String _formatTotalTime(int seconds) {
    final mins = seconds ~/ 60;
    if (mins < 60) return '$mins мин';
    final hours = mins ~/ 60;
    return '$hours ч ${mins % 60} мин';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final stats = ref.watch(listeningStatsControllerProvider);

    return Card(
      key: const Key('settings-stats-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bar_chart_rounded, color: tokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Локальная статистика',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Хранится только на устройстве, без отправки данных',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (stats.totalPlays > 0)
                  TextButton(
                    onPressed: ref
                        .read(listeningStatsControllerProvider.notifier)
                        .clear,
                    child: const Text('Очистить'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _StatPill(
                    label: 'Прослушиваний',
                    value: '${stats.totalPlays}',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatPill(
                    label: 'Время',
                    value: _formatTotalTime(stats.totalSeconds),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatPill(
                    label: 'В истории',
                    value: '${stats.recent.length}',
                  ),
                ),
              ],
            ),
            if (stats.topArtists.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Топ артистов:',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in stats.topArtists)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${entry.key} (${entry.value})'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: tokens.accent,
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5),
          ),
        ],
      ),
    );
  }
}

/// Network policy & HTTP proxy card (`system:network_proxy`).
class NetworkPolicyCard extends ConsumerStatefulWidget {
  const NetworkPolicyCard({super.key});

  @override
  ConsumerState<NetworkPolicyCard> createState() => _NetworkPolicyCardState();
}

class _NetworkPolicyCardState extends ConsumerState<NetworkPolicyCard> {
  final TextEditingController _proxyCtrl = TextEditingController();
  bool _synced = false;

  @override
  void dispose() {
    _proxyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    ref.listen<String>(
      networkPolicyControllerProvider.select((s) => s.proxyUrl),
      (prev, next) {
        if (next != _proxyCtrl.text.trim()) {
          _proxyCtrl.text = next;
        }
      },
    );
    final state = ref.watch(networkPolicyControllerProvider);
    final kernelCtrl = ref.read(kernelProvider.notifier);
    if (!_synced) {
      _proxyCtrl.text = state.proxyUrl;
      _synced = true;
    }

    return Card(
      key: const Key('settings-network-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.wifi_protected_setup_rounded, color: tokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Сеть и прокси',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Прокси для источников и экономия мобильного трафика',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _proxyCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'HTTP-прокси (например, http://127.0.0.1:7890)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () => kernelCtrl.updatePluginConfig(
                    NetworkPolicyPlugin.pluginId,
                    <String, Object?>{'proxyUrl': _proxyCtrl.text.trim()},
                  ),
                  child: const Text('Применить'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Экономия трафика'),
              subtitle: const Text('Уменьшать фоновые загрузки обложек и метаданных'),
              value: state.dataSaver,
              onChanged: (v) => kernelCtrl.updatePluginConfig(
                NetworkPolicyPlugin.pluginId,
                <String, Object?>{'dataSaver': v},
              ),
            ),
          ],
        ),
      ),
    );
  }
}
