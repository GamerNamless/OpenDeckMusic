import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/app_theme.dart';

/// Interactive in-app event & error log console embedded inside Settings.
class LogViewerCard extends ConsumerStatefulWidget {
  const LogViewerCard({super.key});

  @override
  ConsumerState<LogViewerCard> createState() => _LogViewerCardState();
}

class _LogViewerCardState extends ConsumerState<LogViewerCard> {
  AppLogLevel? _levelFilter;
  String _searchQuery = '';
  String? _exportMessage;

  Future<void> _copyLogs(List<AppLogEntry> entries) async {
    final text = entries.map((e) => e.formatLine()).join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      setState(() => _exportMessage = 'Скопировано записей: ${entries.length}');
    }
  }

  Future<void> _saveLogsToFile(List<AppLogEntry> entries) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final file = File(
        '${dir.path}${Platform.pathSeparator}opendeck_logs_$stamp.log',
      );
      await file.writeAsString(
        entries.map((e) => e.formatLine()).join('\n'),
        flush: true,
      );
      if (mounted) {
        setState(() => _exportMessage = 'Сохранено: ${file.path}');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _exportMessage = 'Ошибка сохранения лога: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final allEntries = ref.watch(appLogsProvider);
    final errorCount =
        allEntries.where((e) => e.level == AppLogLevel.error).length;

    final query = _searchQuery.trim().toLowerCase();
    final filtered = allEntries.reversed.where((entry) {
      if (_levelFilter != null && entry.level != _levelFilter) return false;
      if (query.isNotEmpty) {
        final hay =
            '${entry.category} ${entry.message} ${entry.details ?? ''}'
                .toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();

    return Card(
      key: const Key('settings-log-viewer-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.terminal_rounded,
                    color: errorCount > 0
                        ? Theme.of(context).colorScheme.error
                        : tokens.accent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Журнал событий и ошибок',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'Всего: ${allEntries.length} • Ошибок: $errorCount (токены автоматически скрыты)',
                        key: const Key('log-viewer-summary'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('log-copy-btn'),
                  tooltip: 'Копировать логи',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed:
                      filtered.isEmpty ? null : () => _copyLogs(filtered),
                  icon: const Icon(Icons.copy_rounded, size: 19),
                ),
                IconButton(
                  key: const Key('log-save-btn'),
                  tooltip: 'Сохранить в .log файл',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: filtered.isEmpty
                      ? null
                      : () => _saveLogsToFile(filtered),
                  icon: const Icon(Icons.save_alt_rounded, size: 19),
                ),
                IconButton(
                  key: const Key('log-clear-btn'),
                  tooltip: 'Очистить журнал',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: allEntries.isEmpty
                      ? null
                      : () {
                          ref.read(appLogsProvider.notifier).clear();
                          setState(() => _exportMessage = null);
                        },
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('log-filter-all'),
                  label: const Text('Все'),
                  selected: _levelFilter == null,
                  onSelected: (_) => setState(() => _levelFilter = null),
                ),
                ChoiceChip(
                  key: const Key('log-filter-error'),
                  label: Text('Ошибки ($errorCount)'),
                  selected: _levelFilter == AppLogLevel.error,
                  onSelected: (_) =>
                      setState(() => _levelFilter = AppLogLevel.error),
                ),
                ChoiceChip(
                  key: const Key('log-filter-warning'),
                  label: const Text('Предупреждения'),
                  selected: _levelFilter == AppLogLevel.warning,
                  onSelected: (_) =>
                      setState(() => _levelFilter = AppLogLevel.warning),
                ),
                ChoiceChip(
                  key: const Key('log-filter-info'),
                  label: const Text('Инфо'),
                  selected: _levelFilter == AppLogLevel.info,
                  onSelected: (_) =>
                      setState(() => _levelFilter = AppLogLevel.info),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('log-search-field'),
              onChanged: (value) => setState(() => _searchQuery = value),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Поиск по логам (модуль, текст ошибки)…',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                filled: true,
                fillColor: tokens.canvas,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: tokens.borderSubtle),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: tokens.borderSubtle),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              height: 220,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF08090C),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        allEntries.isEmpty
                            ? 'Журнал пуст — ошибок не зафиксировано.'
                            : 'Нет записей по выбранному фильтру.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  : ListView.separated(
                      key: const Key('log-viewer-list'),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 10,
                        color: tokens.borderSubtle.withValues(alpha: 0.4),
                      ),
                      itemBuilder: (context, index) {
                        final entry = filtered[index];
                        final levelColor = switch (entry.level) {
                          AppLogLevel.error => const Color(0xFFFF5A6E),
                          AppLogLevel.warning => const Color(0xFFFFB84D),
                          AppLogLevel.info => tokens.accentSecondary,
                          AppLogLevel.debug => tokens.textSecondary,
                        };
                        return SelectableText.rich(
                          TextSpan(
                            style: TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 12,
                              color: tokens.textPrimary,
                              height: 1.35,
                            ),
                            children: [
                              TextSpan(
                                text: '[${entry.level.label}] ',
                                style: TextStyle(
                                  color: levelColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(
                                text: '[${entry.category}] ',
                                style: TextStyle(color: tokens.accent),
                              ),
                              TextSpan(text: entry.message),
                              if (entry.details != null &&
                                  entry.details!.isNotEmpty)
                                TextSpan(
                                  text: '\n${entry.details}',
                                  style: TextStyle(
                                    color: tokens.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            if (_exportMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _exportMessage!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
