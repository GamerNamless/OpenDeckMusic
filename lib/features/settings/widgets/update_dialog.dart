import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/update/system_update_plugin.dart';
import '../../../core/update/update_checker.dart';
import '../../../core/update/update_installer.dart';

/// Opens the in-app update dialog so users can review release notes, download
/// the update inside OpenDeck Music with live progress, and launch the native
/// installer without opening a browser.
Future<void> showInAppUpdateDialog(
  BuildContext context,
  WidgetRef ref, {
  bool autoStartDownload = false,
}) {
  if (autoStartDownload) {
    final current = ref.read(systemUpdateControllerProvider);
    if (current.hasUpdate &&
        !current.installState.isBusy &&
        current.lastResult?.hasDirectBinaryAsset == true) {
      ref.read(systemUpdateControllerProvider.notifier).downloadAndInstall();
    }
  }
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _InAppUpdateDialog(),
  );
}

class _InAppUpdateDialog extends ConsumerWidget {
  const _InAppUpdateDialog();

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 МБ';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1.0) return '${mb.toStringAsFixed(1)} МБ';
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(0)} КБ';
  }

  static String _formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '';
    final mb = bytesPerSec / (1024 * 1024);
    if (mb >= 0.5) return '${mb.toStringAsFixed(1)} МБ/с';
    final kb = bytesPerSec / 1024;
    return '${kb.toStringAsFixed(0)} КБ/с';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final updateState = ref.watch(systemUpdateControllerProvider);
    final controller = ref.read(systemUpdateControllerProvider.notifier);
    final result = updateState.lastResult;
    final install = updateState.installState;
    final latest = result?.latestVersion?.toString() ?? 'новая';
    final canDownload = result?.hasDirectBinaryAsset == true;
    final fallbackPageUrl = result?.releasePageUrl ?? result?.downloadUrl;

    return AlertDialog(
      key: const Key('in-app-update-dialog'),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 14, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  tokens.accent.withValues(alpha: 0.28),
                  tokens.accentSecondary.withValues(alpha: 0.20),
                ],
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: tokens.accent.withValues(alpha: 0.45)),
            ),
            child: Icon(
              Icons.system_update_rounded,
              color: tokens.accent,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Обновление OpenDeck $latest',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Текущая: v${UpdateChecker.currentAppVersion}'
                  '${result?.assetSizeBytes != null && result!.assetSizeBytes! > 0 ? ' • ${_formatBytes(result.assetSizeBytes!)}' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Свернуть',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (result?.assetName != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.inventory_2_outlined,
                        size: 15,
                        color: tokens.accentSecondary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          result!.assetName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'Consolas',
                          ),
                        ),
                      ),
                      if (result.expectedSha256 != null)
                        Icon(
                          Icons.verified_user_outlined,
                          size: 15,
                          color: tokens.accentSecondary,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (install.stage == UpdateInstallStage.downloading ||
                  install.stage == UpdateInstallStage.verifying ||
                  install.stage == UpdateInstallStage.installing) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              install.message ?? 'Обновление…',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          if (install.fraction != null &&
                              install.stage == UpdateInstallStage.downloading)
                            Text(
                              '${(install.fraction! * 100).round()}%',
                              key: const Key('update-progress-percent'),
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: tokens.accent,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          key: const Key('update-progress-bar'),
                          value: install.stage == UpdateInstallStage.downloading
                              ? install.fraction
                              : null,
                          minHeight: 7,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              install.totalBytes > 0
                                  ? '${_formatBytes(install.receivedBytes)} из ${_formatBytes(install.totalBytes)}'
                                  : _formatBytes(install.receivedBytes),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          if (install.bytesPerSecond > 0 &&
                              install.stage == UpdateInstallStage.downloading)
                            Text(
                              _formatSpeed(install.bytesPerSecond),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: tokens.accentSecondary),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (install.stage == UpdateInstallStage.needsPermission) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Требуется разрешение Android',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        install.message ??
                            'Разрешите установку из OpenDeck Music и нажмите «Установить».',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (install.stage == UpdateInstallStage.readyToOpen) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.accentSecondary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: tokens.accentSecondary.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        color: tokens.accentSecondary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          install.message ?? 'Файл готов к установке.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (install.stage == UpdateInstallStage.error) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.error
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: Theme.of(context).colorScheme.error,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          install.errorMessage ?? 'Не удалось скачать обновление.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (result?.releaseNotes != null &&
                  result!.releaseNotes!.trim().isNotEmpty) ...[
                Text(
                  'Что нового:',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      result.releaseNotes!.trim(),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
              if (fallbackPageUrl != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => launchUrl(
                      fallbackPageUrl,
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 14),
                    label: const Text(
                      'Открыть релиз в браузере (запасной вариант)',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (install.stage == UpdateInstallStage.downloading)
          OutlinedButton(
            key: const Key('update-cancel-btn'),
            onPressed: controller.cancelDownload,
            child: const Text('Отмена загрузки'),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(install.isBusy ? 'В фоне' : 'Закрыть'),
          ),
        if (install.stage == UpdateInstallStage.needsPermission) ...[
          OutlinedButton.icon(
            onPressed: controller.openInstallPermissionSettings,
            icon: const Icon(Icons.settings_outlined, size: 16),
            label: const Text('Разрешить'),
          ),
          FilledButton.icon(
            onPressed: controller.retryInstallDownloaded,
            icon: const Icon(Icons.install_mobile_rounded, size: 16),
            label: const Text('Установить'),
          ),
        ] else if (install.stage == UpdateInstallStage.readyToOpen)
          FilledButton.icon(
            onPressed: controller.retryInstallDownloaded,
            icon: const Icon(Icons.install_desktop_rounded, size: 16),
            label: const Text('Открыть снова'),
          )
        else if (!install.isBusy && canDownload)
          FilledButton.icon(
            key: const Key('update-download-install-btn'),
            onPressed: controller.downloadAndInstall,
            icon: const Icon(Icons.download_rounded, size: 17),
            label: Text(
              install.stage == UpdateInstallStage.error
                  ? 'Повторить загрузку'
                  : 'Скачать и обновить',
            ),
          ),
      ],
    );
  }
}
