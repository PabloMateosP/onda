import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di/providers.dart';
import '../../core/settings/app_settings.dart';
import '../../core/storage/storage_manager.dart';
import '../player/player_providers.dart';
import '../search/search_providers.dart';
import 'maintenance_service.dart';

class DiagnosticsPage extends ConsumerStatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  ConsumerState<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends ConsumerState<DiagnosticsPage> {
  int? _draftLimitGb;
  bool _busy = false;

  Future<void> _refreshAll() async {
    ref.invalidate(foundationDiagnosticsProvider);
    ref.invalidate(storageBreakdownProvider);
    await Future.wait([
      ref.read(foundationDiagnosticsProvider.future),
      ref.read(storageBreakdownProvider.future),
    ]);
  }

  Future<void> _saveLimitGb(int gb) async {
    setState(() => _draftLimitGb = gb);
    await ref.read(appSettingsProvider).setStorageLimitGb(gb);
    ref.invalidate(foundationDiagnosticsProvider);
    ref.invalidate(storageBreakdownProvider);
    if (!mounted) return;
    setState(() => _draftLimitGb = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Límite de Onda actualizado a $gb GB')),
    );
  }

  Future<void> _setCodec(String codec) async {
    await ref.read(appSettingsProvider).setPreferredCodec(codec);
    ref.invalidate(foundationDiagnosticsProvider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Códec preferido: ${codec.toUpperCase()}'),
      ),
    );
  }

  Future<void> _cleanTemp() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result =
          await ref.read(maintenanceServiceProvider).cleanTempFiles();
      ref.invalidate(foundationDiagnosticsProvider);
      ref.invalidate(storageBreakdownProvider);
      if (!mounted) return;
      final message = result.removedFiles == 0
          ? 'No había archivos temporales pendientes.'
          : 'Eliminados ${result.removedFiles} temporales · ${StorageManager.formatBytes(result.freedBytes)} liberados';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cleanOrphans(int count, int bytes) async {
    if (_busy) return;
    if (count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay archivos huérfanos en music_vault.'),
        ),
      );
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Limpiar archivos huérfanos'),
        content: Text(
          'Se detectaron $count archivo(s) (${StorageManager.formatBytes(bytes)}) '
          'en la carpeta de biblioteca que no están registrados en la base de datos.\n\n'
          '¿Deseas eliminarlos para liberar espacio?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Limpiar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final result =
          await ref.read(maintenanceServiceProvider).deleteOrphanFiles();
      ref.invalidate(foundationDiagnosticsProvider);
      ref.invalidate(storageBreakdownProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Eliminados ${result.removedFiles} huérfanos · ${StorageManager.formatBytes(result.freedBytes)} liberados',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDeleteAll(int trackCount, int usedBytes) async {
    if (_busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('Eliminar todas las descargas'),
        content: Text(
          'Se borrarán $trackCount canciones descargadas y sus portadas '
          '(${StorageManager.formatBytes(usedBytes)} aprox.).\n\n'
          'Tus playlists se conservan: las pistas sincronizadas de YouTube '
          'volverán a aparecer como pendientes de descarga.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar todo'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final tracks = await db.select(db.tracks).get();
      await ref.read(audioHandlerProvider).clearQueue();
      final downloads = ref.read(downloadManagerProvider.notifier);
      for (final track in tracks) {
        downloads.cancel(track.id);
      }

      final res =
          await ref.read(maintenanceServiceProvider).deleteAllDownloads();
      ref.invalidate(foundationDiagnosticsProvider);
      ref.invalidate(storageBreakdownProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Borradas ${res.deletedTracks} canciones · ${StorageManager.formatBytes(res.freedBytes)} liberados',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al vaciar descargas: $e'),
          backgroundColor: const Color(0xFF7A2323),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyDiagnostics(
    FoundationDiagnostics value,
    String engineName,
  ) async {
    final text = [
      'Onda diagnóstico',
      'Usado: ${StorageManager.formatBytes(value.storageSnapshot.usedBytes)} / ${value.storageLimitGb} GB',
      'Libre dispositivo: ${StorageManager.formatBytes(value.storageSnapshot.deviceFreeBytes)}',
      'Total dispositivo: ${StorageManager.formatBytes(value.storageSnapshot.deviceTotalBytes)}',
      'Margen 2 GB OK: ${value.storageSnapshot.hasLowDeviceSpace ? 'NO' : 'SÍ'}',
      'SQLite journal: ${value.journalMode}',
      'Tablas: ${value.tableCounts}',
      'Extractor: $engineName',
      'Códec preferido: ${value.preferredCodec}',
      'Ruta: ${value.storageSnapshot.vaultPath}',
    ].join('\n');

    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Diagnóstico copiado al portapapeles')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final diagnosticsAsync = ref.watch(foundationDiagnosticsProvider);
    final breakdownAsync = ref.watch(storageBreakdownProvider);
    final extractor = ref.watch(mediaExtractorProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Ajustes',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: const Color(0xFF121212),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _busy ? null : _refreshAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: switch (diagnosticsAsync) {
        AsyncData(:final value) => _buildContent(
            value,
            breakdownAsync.asData?.value,
            extractor.engineName,
          ),
        AsyncError(:final error) => Padding(
            padding: const EdgeInsets.all(20),
            child: SelectableText(
              'Error leyendo ajustes:\n$error',
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _buildContent(
    FoundationDiagnostics value,
    StorageBreakdown? breakdown,
    String engineName,
  ) {
    final snap = value.storageSnapshot;
    final currentLimitGb = _draftLimitGb ?? value.storageLimitGb;
    final limitBytes = currentLimitGb * AppSettings.bytesPerGb;
    final ratio =
        limitBytes > 0 ? (snap.usedBytes / limitBytes).clamp(0.0, 1.0) : 1.0;
    final isOverLimit = snap.usedBytes > limitBytes;

    final barColor = (isOverLimit || snap.hasLowDeviceSpace)
        ? Colors.redAccent
        : ratio >= AppSettings.warningThreshold
            ? Colors.orangeAccent
            : const Color(0xFF1DB954);

    final trackCount = value.tableCounts['tracks'] ?? 0;
    final selectedCodec = value.preferredCodec == 'm4a' ? 'm4a' : 'opus';

    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const _SectionHeader('Almacenamiento y cuota'),
          Card(
            color: const Color(0xFF1E1E1E),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        StorageManager.formatBytes(snap.usedBytes),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'de $currentLimitGb GB',
                        style: const TextStyle(
                          color: Color(0xFFB3B3B3),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 8,
                      color: barColor,
                      backgroundColor: const Color(0xFF333333),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Libre en el dispositivo: ${StorageManager.formatBytes(snap.deviceFreeBytes)} '
                    'de ${StorageManager.formatBytes(snap.deviceTotalBytes)}'
                    '${snap.hasLowDeviceSpace ? ' · Espacio bajo' : ''}',
                    style: TextStyle(
                      color: snap.hasLowDeviceSpace
                          ? Colors.redAccent
                          : const Color(0xFFB3B3B3),
                      fontSize: 12,
                    ),
                  ),
                  if (isOverLimit) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'El límite elegido es menor que el espacio ocupado. '
                      'Las nuevas descargas quedarán bloqueadas hasta liberar espacio o subir la cuota.',
                      style: TextStyle(
                        color: Colors.orangeAccent,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (breakdown != null) ...[
                    const SizedBox(height: 14),
                    const Divider(height: 1),
                    const SizedBox(height: 10),
                    _BreakdownRow(
                      label: 'Audios',
                      value: StorageManager.formatBytes(breakdown.audioBytes),
                    ),
                    _BreakdownRow(
                      label: 'Portadas',
                      value: StorageManager.formatBytes(breakdown.coversBytes),
                    ),
                    _BreakdownRow(
                      label: 'Base de datos',
                      value: StorageManager.formatBytes(breakdown.dbBytes),
                    ),
                    _BreakdownRow(
                      label: 'Playlists (.m3u8)',
                      value:
                          StorageManager.formatBytes(breakdown.playlistsBytes),
                    ),
                    if (breakdown.orphanCount > 0)
                      _BreakdownRow(
                        label: 'Huérfanos (${breakdown.orphanCount})',
                        value:
                            StorageManager.formatBytes(breakdown.orphanBytes),
                        valueColor: Colors.orangeAccent,
                      ),
                  ],
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Límite máximo de Onda',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '$currentLimitGb GB',
                        style: const TextStyle(
                          color: Color(0xFF1DB954),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: currentLimitGb.toDouble().clamp(
                          AppSettings.minStorageLimitGb.toDouble(),
                          AppSettings.maxStorageLimitGb.toDouble(),
                        ),
                    min: AppSettings.minStorageLimitGb.toDouble(),
                    max: AppSettings.maxStorageLimitGb.toDouble(),
                    divisions: AppSettings.maxStorageLimitGb -
                        AppSettings.minStorageLimitGb,
                    label: '$currentLimitGb GB',
                    activeColor: barColor,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _draftLimitGb = v.round()),
                    onChangeEnd: _busy ? null : (v) => _saveLimitGb(v.round()),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final preset in const [5, 10, 16, 32])
                        ChoiceChip(
                          label: Text('$preset GB'),
                          selected: currentLimitGb == preset,
                          onSelected: _busy ? null : (_) => _saveLimitGb(preset),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          const _SectionHeader('Audio y descargas'),
          Card(
            color: const Color(0xFF1E1E1E),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Códec preferido',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Se guarda para futuras descargas. Opus suele ofrecer mejor '
                    'calidad por MB.',
                    style: TextStyle(color: Color(0xFFB3B3B3), fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment<String>(
                          value: 'opus',
                          label: Text('Opus (WebM)'),
                          icon: Icon(Icons.graphic_eq_rounded),
                        ),
                        ButtonSegment<String>(
                          value: 'm4a',
                          label: Text('M4A (AAC)'),
                          icon: Icon(Icons.audiotrack_rounded),
                        ),
                      ],
                      selected: {selectedCodec},
                      onSelectionChanged:
                          _busy ? null : (sel) => _setCodec(sel.first),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          const _SectionHeader('Mantenimiento'),
          Card(
            color: const Color(0xFF1E1E1E),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.cleaning_services_rounded),
                  title: const Text('Limpiar archivos temporales'),
                  subtitle: Text(
                    breakdown == null
                        ? 'Carpeta tmp/ de descargas interrumpidas'
                        : '${breakdown.tempFileCount} archivo(s) · ${StorageManager.formatBytes(breakdown.tempBytes)} (también se limpia al refrescar)',
                    style: const TextStyle(fontSize: 12),
                  ),
                  enabled: !_busy,
                  onTap: _cleanTemp,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.auto_fix_high_rounded,
                    color: (breakdown?.orphanCount ?? 0) > 0
                        ? Colors.orangeAccent
                        : null,
                  ),
                  title: const Text('Limpiar archivos huérfanos'),
                  subtitle: Text(
                    breakdown == null
                        ? 'Comprobando archivos sin registro en BD...'
                        : breakdown.orphanCount == 0
                            ? 'Sin archivos huérfanos detectados'
                            : '${breakdown.orphanCount} archivo(s) · ${StorageManager.formatBytes(breakdown.orphanBytes)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  enabled: !_busy && breakdown != null,
                  onTap: breakdown == null
                      ? null
                      : () => _cleanOrphans(
                            breakdown.orphanCount,
                            breakdown.orphanBytes,
                          ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.delete_sweep_rounded,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Eliminar todas las descargas',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  subtitle: Text(
                    trackCount == 0
                        ? 'La biblioteca ya está vacía'
                        : 'Borrar $trackCount ${trackCount == 1 ? 'canción' : 'canciones'} locales',
                    style: const TextStyle(fontSize: 12),
                  ),
                  enabled: !_busy && trackCount > 0,
                  onTap: () => _confirmDeleteAll(trackCount, snap.usedBytes),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Card(
            color: const Color(0xFF1E1E1E),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text(
                'Diagnóstico técnico',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MonoLine('SQLite journal: ${value.journalMode}'),
                _MonoLine('tracks: ${value.tableCounts['tracks']}'),
                _MonoLine('playlists: ${value.tableCounts['playlists']}'),
                _MonoLine(
                  'playlist_tracks: ${value.tableCounts['playlist_tracks']}',
                ),
                _MonoLine('downloads: ${value.tableCounts['downloads']}'),
                _MonoLine(
                  'playlist_remote_items: ${value.tableCounts['playlist_remote_items']}',
                ),
                _MonoLine('Extractor: $engineName'),
                _MonoLine('Margen 2 GB OK: ${snap.hasLowDeviceSpace ? 'NO' : 'SÍ'}'),
                if (value.legacyPocFileSizeBytes != null)
                  _MonoLine(
                    'Resto onda_poc: ${StorageManager.formatBytes(value.legacyPocFileSizeBytes!)}',
                  ),
                _MonoLine('Carpeta: ${snap.vaultPath}'),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () => _copyDiagnostics(value, engineName),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copiar diagnóstico'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          color: Color(0xFFB3B3B3),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(color: Color(0xFFB3B3B3), fontSize: 12),
          ),
          Text(
            value,
            style: TextStyle(
              color: valueColor ?? Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _MonoLine extends StatelessWidget {
  const _MonoLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SelectableText(
        text,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      ),
    );
  }
}
