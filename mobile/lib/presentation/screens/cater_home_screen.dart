import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/config/api_config.dart';
import '../../core/services/app_update_service.dart';
import '../../core/services/billing_calculator.dart';
import '../../core/theme/m3_theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/smooth_swipe_tab_pager.dart';
import '../../core/widgets/water_ui_widgets.dart';
import '../../data/models/cater_models.dart';
import '../providers/cater_providers.dart';
import 'arrears_tab_view.dart';
import 'setoran_detail_screen.dart';

/// Shell Utama Mobile Cater — 4 Tab Bottom Nav: Beranda, Catat, Setoran, Akun.
/// - Tab Beranda: Ringkasan informasi progres + daftar penugasan jalur (klik jalur -> langsung masuk tab Catat terfilter).
/// - Tab Catat: Single Sticky Control Card (Online/Offline + Multi-Periode + Filter Jalur + Progres + Pencarian + Filter Status).
/// - Tab Setoran: Ringkasan kas tunai & riwayat pencatatan terbaru.
/// - Tab Akun: Profil, daftar jalur operasional, Sinkronisasi SQLite, Mode Malam, Uji Struk 58mm, & Keluar.
class CaterHomeScreen extends ConsumerStatefulWidget {
  const CaterHomeScreen({super.key});

  @override
  ConsumerState<CaterHomeScreen> createState() => _CaterHomeScreenState();
}

class _CaterHomeScreenState extends ConsumerState<CaterHomeScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  String _filter = 'semua'; // semua | belum | sudah | tercatat_belum_bayar
  int? _selectedJalurId; // null = Semua Jalur
  int _setoranSubTab = 0; // 0 = Belum Disetor, 1 = Riwayat Setoran
  AppUpdateInfo? _availableUpdate;
  bool _isCheckingUpdate = false;
  bool _autoPromptedUpdate = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(caterDataProvider.notifier).pullFromServer();
      ref.read(caterSetoranProvider.notifier).refresh();
      ref.read(caterArrearsProvider.notifier).refresh();
      _checkForAppUpdate(silent: true);
    });
  }

  Future<void> _checkForAppUpdate({required bool silent}) async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);

    final result = await ref.read(appUpdateServiceProvider).checkForUpdate();
    if (!mounted) return;
    setState(() {
      _isCheckingUpdate = false;
      _availableUpdate = result.update;
    });

    if (result.update != null) {
      if (!silent || !_autoPromptedUpdate) {
        _autoPromptedUpdate = true;
        await AppUpdateService.showUpdateDialog(context, result.update!);
      }
      return;
    }

    if (!silent) {
      if (result.error != null) {
        AppToast.warning(context, result.error!);
      } else {
        AppToast.success(
          context,
          'Aplikasi sudah menggunakan versi terbaru (${AppUpdateService.currentVersionLabel}).',
        );
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static String _initialsFromName(String raw) {
    final words = raw
        .trim()
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^a-zA-Z]'), ''))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'C';
    if (words.length == 1) {
      final w = words.first;
      return w.substring(0, w.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  /// Gabungkan daftar jalur penugasan terbaru dari pullSync, profil login, atau pelanggan.
  List<JalurPenugasan> _resolveAssignedJalurs(CaterAuthState auth, CaterDataState data) {
    final map = <int, JalurPenugasan>{};
    for (final j in data.jalurPenugasan) {
      map[j.jalurId] = j;
    }
    if (map.isEmpty && auth.user != null) {
      for (final j in auth.user!.jalurPenugasan) {
        map[j.jalurId] = j;
      }
    }
    for (final c in data.customers) {
      map.putIfAbsent(
        c.jalurId,
        () => JalurPenugasan(
          jalurId: c.jalurId,
          kodeJalur: c.kodeJalur,
          namaJalur: c.namaJalur.isNotEmpty ? c.namaJalur : 'Kode ${c.kodeJalur}',
        ),
      );
    }
    final list = map.values.toList()..sort((a, b) => a.kodeJalur.compareTo(b.kodeJalur));
    return list;
  }

  List<CustomerItem> _customersInSelectedJalur(List<CustomerItem> all) {
    if (_selectedJalurId == null) return all;
    return all.where((c) => c.jalurId == _selectedJalurId).toList();
  }

  List<CustomerItem> _applyFilters(List<CustomerItem> scoped) {
    return scoped.where((c) {
      if (_filter == 'belum' && c.sudahDicatatPeriodeIni) return false;
      if (_filter == 'sudah' && !c.sudahDicatatPeriodeIni) return false;
      if (_filter == 'tercatat_belum_bayar' &&
          !(c.sudahDicatatPeriodeIni && c.catatanPeriodeIni?.statusTagihan == 'belum_bayar')) {
        return false;
      }

      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        return c.nomorIdPelanggan.toLowerCase().contains(q) ||
            c.namaLengkap.toLowerCase().contains(q) ||
            c.alamat.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  void _openCatatWithFilter({int? jalurId, String statusFilter = 'semua'}) {
    setState(() {
      _selectedJalurId = jalurId;
      _filter = statusFilter;
    });
    ref.read(caterHomeTabProvider.notifier).state = 1;
  }

  /// Menghitung metrik pendapatan kotor, pendapatan diterima (rincian Cash & Cashless), & volume air (m³) untuk periode terpilih.
  /// Mengutamakan kalkulasi real-time dari daftar pelanggan periode aktif (agar langsung update meski offline)
  /// dan fallback ke payload agregasi server pada periodeAktif / availablePeriods.
  ({int kotor, int diterima, int diterimaCash, int diterimaCashless, int volumeM3})
      _selectedPeriodMetrics(CaterDataState data) {
    var localKotor = 0;
    var localDiterima = 0;
    var localCash = 0;
    var localCashless = 0;
    var localVolume = 0;
    var hasLocalReadings = false;

    for (final c in data.customers) {
      final rec = c.catatanPeriodeIni;
      if (c.sudahDicatatPeriodeIni && rec != null) {
        hasLocalReadings = true;
        localKotor += rec.totalTagihan;
        localVolume += rec.pemakaianM3;
        if (c.sudahBayarPeriodeIni) {
          localDiterima += rec.totalTagihan;
          if (rec.kanalBayar == 'midtrans') {
            localCashless += rec.totalTagihan;
          } else {
            localCash += rec.totalTagihan;
          }
        }
      }
    }

    if (hasLocalReadings) {
      return (
        kotor: localKotor,
        diterima: localDiterima,
        diterimaCash: localCash,
        diterimaCashless: localCashless,
        volumeM3: localVolume,
      );
    }

    final activeInfo = data.periodeAktif != null && data.periodeAktif!.periode == data.periode
        ? data.periodeAktif
        : data.availablePeriods.where((p) => p.periode == data.periode).firstOrNull;

    return (
      kotor: activeInfo?.pendapatanKotor ?? 0,
      diterima: activeInfo?.pendapatanDiterima ?? 0,
      diterimaCash: activeInfo?.pendapatanDiterimaCash ?? 0,
      diterimaCashless: activeInfo?.pendapatanDiterimaCashless ?? 0,
      volumeM3: activeInfo?.totalPemakaianM3 ?? 0,
    );
  }

  Widget _periodMiniMetric(
    BuildContext ctx, {
    required String label,
    required String value,
    required Color valueColor,
    bool alignEnd = false,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return Column(
      crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(
            value,
            style: M3Theme.monoStyle(ctx, fontSize: 11.5, fontWeight: FontWeight.w800, color: valueColor),
          ),
        ),
      ],
    );
  }

  Future<void> _showJalurPicker(CaterDataState data, List<JalurPenugasan> assignedJalurs) async {
    final chosen = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const WaterModalSheetHeader(
                  icon: Icons.route_rounded,
                  title: 'Filter Jalur Operasional',
                  subtitle: 'Pilih area jalur pencatatan meter yang ingin ditampilkan.',
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      _jalurPickerTile(
                        ctx,
                        title: 'Semua Jalur',
                        subtitle: '${assignedJalurs.length} Area • ${data.customers.length} Pelanggan',
                        selected: _selectedJalurId == null,
                        onTap: () => Navigator.of(ctx).pop(-1),
                      ),
                      const SizedBox(height: 8),
                      ...assignedJalurs.map((j) {
                        final jCusts = data.customers.where((c) => c.jalurId == j.jalurId).toList();
                        final jRec = jCusts.where((c) => c.sudahDicatatPeriodeIni).length;
                        final heading = j.namaJalur.isNotEmpty ? j.namaJalur : 'Kode ${j.kodeJalur}';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _jalurPickerTile(
                            ctx,
                            title: heading,
                            subtitle: 'Kode ${j.kodeJalur} • $jRec/${jCusts.length} tercatat',
                            selected: _selectedJalurId == j.jalurId,
                            onTap: () => Navigator.of(ctx).pop(j.jalurId),
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen != null && mounted) {
      setState(() => _selectedJalurId = chosen == -1 ? null : chosen);
    }
  }

  Widget _jalurPickerTile(
    BuildContext ctx, {
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.route_rounded,
                size: 18,
                color: selected ? scheme.onPrimaryContainer : scheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.check_circle_rounded, size: 18, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showPeriodPicker(CaterDataState data) async {
    final periods = data.availablePeriods;
    if (periods.isEmpty) {
      AppToast.info(context, 'Tekan ikon Sync untuk memuat daftar periode dari Admin.');
      return;
    }

    // Ekstrak daftar tahun unik dari seluruh periode (urut terbaru dulu)
    final years = periods
        .map((p) => p.periode.length >= 4 ? p.periode.substring(0, 4) : '')
        .where((y) => y.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));

    String? selectedYear; // null = Semua Tahun

    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final filteredPeriods = selectedYear == null
                ? periods
                : periods.where((p) => p.periode.startsWith('$selectedYear-')).toList();

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.78,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const WaterModalSheetHeader(
                        icon: Icons.calendar_month_rounded,
                        title: 'Pilih Periode Pencatatan',
                        subtitle: 'Pilih periode bulan yang dibuka oleh Admin Tata Usaha.',
                      ),
                      if (years.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  'Semua (${periods.length})',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: selectedYear == null ? FontWeight.w700 : FontWeight.w500,
                                    color: selectedYear == null ? scheme.onPrimaryContainer : scheme.onSurface,
                                  ),
                                ),
                                selected: selectedYear == null,
                                showCheckmark: false,
                                selectedColor: scheme.primaryContainer,
                                backgroundColor: scheme.surfaceContainerLow,
                                side: BorderSide(
                                  color: selectedYear == null ? scheme.primary : scheme.outlineVariant,
                                ),
                                onSelected: (_) => setModalState(() => selectedYear = null),
                              ),
                              ...years.map((yr) {
                                final count = periods.where((p) => p.periode.startsWith('$yr-')).length;
                                final active = selectedYear == yr;
                                return Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      '$yr ($count)',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                        color: active ? scheme.onPrimaryContainer : scheme.onSurface,
                                      ),
                                    ),
                                    selected: active,
                                    showCheckmark: false,
                                    selectedColor: scheme.primaryContainer,
                                    backgroundColor: scheme.surfaceContainerLow,
                                    side: BorderSide(
                                      color: active ? scheme.primary : scheme.outlineVariant,
                                    ),
                                    onSelected: (_) => setModalState(() => selectedYear = yr),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: filteredPeriods.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final p = filteredPeriods[idx];
                            final isSelected = p.periode == data.periode;
                            final pTotal = p.totalPelanggan > 0 ? p.totalPelanggan : data.customers.length;
                            final pRecorded = isSelected ? data.recordedCount : p.sudahDicatat;
                            final pPaid = isSelected
                                ? data.customers.where((c) => c.sudahBayarPeriodeIni).length
                                : p.sudahBayar;
                            final selectedMetrics = isSelected ? _selectedPeriodMetrics(data) : null;
                            final pKotor = selectedMetrics?.kotor ?? p.pendapatanKotor;
                            final pDiterima = selectedMetrics?.diterima ?? p.pendapatanDiterima;
                            final pVolume = selectedMetrics?.volumeM3 ?? p.totalPemakaianM3;
                            return Material(
                              color: isSelected ? scheme.primaryContainer : scheme.surfaceContainer,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => Navigator.of(ctx).pop(p.periode),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            p.isOpen ? Icons.lock_open_rounded : Icons.lock_rounded,
                                            size: 18,
                                            color: p.isOpen ? scheme.tertiary : scheme.error,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        BillingCalculator.formatPeriode(p.periode),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 14,
                                                          fontWeight: FontWeight.w700,
                                                          color: isSelected ? scheme.onPrimaryContainer : scheme.onSurface,
                                                        ),
                                                      ),
                                                    ),
                                                    if (p.isAktif) ...[
                                                      const SizedBox(width: 8),
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                        decoration: BoxDecoration(
                                                          color: scheme.primary,
                                                          borderRadius: BorderRadius.circular(6),
                                                        ),
                                                        child: Text(
                                                          'AKTIF',
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            fontWeight: FontWeight.w700,
                                                            color: scheme.onPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                                Text(
                                                  (p.catatan != null &&
                                                          p.catatan!.isNotEmpty &&
                                                          !p.catatan!
                                                              .toLowerCase()
                                                              .startsWith('periode pencatatan meter otomatis'))
                                                      ? p.catatan!
                                                      : 'Jatuh tempo tgl ${p.jatuhTempoHari}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: p.isOpen ? scheme.tertiaryContainer : scheme.errorContainer,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              p.isOpen ? 'DIBUKA' : 'DITUTUP',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: p.isOpen
                                                    ? scheme.onTertiaryContainer
                                                    : scheme.onErrorContainer,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (pTotal > 0) ...[
                                        const SizedBox(height: 10),
                                        _StackedCaterPayProgressBar(
                                          recorded: pRecorded,
                                          paid: pPaid,
                                          total: pTotal,
                                          height: 6,
                                          trackColor: isSelected
                                              ? scheme.onPrimaryContainer.withValues(alpha: 0.16)
                                              : scheme.outlineVariant,
                                        ),
                                        const SizedBox(height: 5),
                                        Row(
                                          children: [
                                            _ProgressLegendDot(
                                              color: scheme.primary,
                                              label: '$pRecorded/$pTotal Tercatat',
                                              textColor: isSelected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 12),
                                            _ProgressLegendDot(
                                              color: scheme.tertiary,
                                              label: '$pPaid Bayar',
                                              textColor: isSelected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                                            ),
                                          ],
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? scheme.surface.withValues(alpha: 0.72)
                                              : scheme.surfaceContainerLow,
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(
                                            color: isSelected
                                                ? scheme.primary.withValues(alpha: 0.22)
                                                : scheme.outlineVariant.withValues(alpha: 0.7),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: _periodMiniMetric(
                                                ctx,
                                                label: 'Est. Pendapatan',
                                                value: BillingCalculator.formatRupiah(pKotor),
                                                valueColor: scheme.onSurface,
                                              ),
                                            ),
                                            Container(width: 1, height: 24, color: scheme.outlineVariant),
                                            Expanded(
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                                child: _periodMiniMetric(
                                                  ctx,
                                                  label: 'Diterima',
                                                  value: BillingCalculator.formatRupiah(pDiterima),
                                                  valueColor: scheme.tertiary,
                                                ),
                                              ),
                                            ),
                                            Container(width: 1, height: 24, color: scheme.outlineVariant),
                                            Expanded(
                                              child: Padding(
                                                padding: const EdgeInsets.only(left: 6),
                                                child: _periodMiniMetric(
                                                  ctx,
                                                  label: 'Volume Air',
                                                  value: '${BillingCalculator.formatNumber(pVolume)} m³',
                                                  valueColor: scheme.primary,
                                                  alignEnd: true,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (chosen != null && chosen != data.periode && mounted) {
      final ok = await ref.read(caterDataProvider.notifier).pullFromServer(periode: chosen);
      if (!mounted) return;
      if (ok) {
        AppToast.success(context, 'Berpindah ke periode ${BillingCalculator.formatPeriode(chosen, includeCode: false)}.');
      } else {
        AppToast.error(
          context,
          'Gagal memuat periode $chosen: ${ref.read(caterDataProvider).syncError ?? "Offline"}',
        );
      }
    }
  }

  /// Buka Laman Khusus Sinkronisasi SQLite (menggantikan modal bottom sheet berhandle)
  void _openSqliteSyncScreen() {
    context.push('/sync');
  }

  Future<void> _confirmLogout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final s = Theme.of(ctx).colorScheme;
        return AlertDialog(
          icon: Center(
            child: WaterDialogIconBadge(
              icon: Icons.logout_rounded,
              background: s.errorContainer,
              foreground: s.onErrorContainer,
            ),
          ),
          title: const Text('Keluar dari Akun?'),
          content: const Text('Sesi token Cater di perangkat ini akan dicabut. Pastikan catatan lapangan sudah tersinkron.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Keluar'),
            ),
          ],
        );
      },
    );
    if (confirm == true) {
      await ref.read(caterAuthProvider.notifier).logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(caterAuthProvider);
    final data = ref.watch(caterDataProvider);
    final themeMode = ref.watch(themeModeProvider);
    final selectedTab = ref.watch(caterHomeTabProvider);
    final scheme = Theme.of(context).colorScheme;
    final assignedJalurs = _resolveAssignedJalurs(auth, data);

    // Pastikan _selectedJalurId tetap valid jika daftar jalur berubah setelah sync
    if (_selectedJalurId != null && !assignedJalurs.any((j) => j.jalurId == _selectedJalurId)) {
      _selectedJalurId = null;
    }

    final selectedJalurObj = _selectedJalurId != null
        ? assignedJalurs.where((j) => j.jalurId == _selectedJalurId).firstOrNull
        : null;

    final catatScoped = _customersInSelectedJalur(data.customers);
    final catatRecorded = catatScoped.where((c) => c.sudahDicatatPeriodeIni).length;
    final catatPaid = catatScoped.where((c) => c.sudahBayarPeriodeIni).length;
    final catatTitle = selectedJalurObj != null
        ? (selectedJalurObj.namaJalur.isNotEmpty ? selectedJalurObj.namaJalur : 'Kode ${selectedJalurObj.kodeJalur}')
        : 'Catat Meter';
    final catatSub = '$catatRecorded / ${catatScoped.length} Tercatat • $catatPaid Bayar';

    Future<void> triggerSyncAll() async {
      final ok = await ref
          .read(caterDataProvider.notifier)
          .pullFromServer(periode: data.periode);
      ref.read(caterArrearsProvider.notifier).refresh();
      ref.read(caterSetoranProvider.notifier).refresh();
      if (!context.mounted) return;
      final latest = ref.read(caterDataProvider);
      if (!ok) {
        AppToast.error(
          context,
          'Gagal sinkron: ${latest.syncError ?? "Mode offline"}',
        );
      } else if (latest.lastPushedCount > 0) {
        AppToast.success(
          context,
          'Sinkronisasi selesai (${latest.lastPushedCount} data antrean terkirim, ${latest.customers.length} pelanggan).',
        );
      } else {
        AppToast.success(
          context,
          'Sinkronisasi ${BillingCalculator.formatPeriode(latest.periode, includeCode: false)} selesai (${latest.customers.length} pelanggan).',
        );
      }
    }

    final topPad = MediaQuery.viewPaddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: Column(
          children: [
            // Strip status bar biru solid permanen di puncak agar clock/baterai selalu kontras
            Container(
              width: double.infinity,
              height: topPad,
              color: M3Theme.headerTopColor(context),
            ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: _SmoothTabStack(
                  selectedIndex: selectedTab,
                  children: [
                    // Tab 0: Beranda (tanpa AppBar ganda)
                    _buildBerandaTab(
                      context,
                      auth,
                      data,
                      assignedJalurs,
                      onSyncPressed: triggerSyncAll,
                    ),
                    // Tab 1: Catat Meter
                    Column(
                      children: [
                        _buildTabTopBar(
                          context,
                          title: catatTitle,
                          subtitle: catatSub,
                          isSyncing: data.isSyncing,
                          onSync: triggerSyncAll,
                        ),
                        Expanded(child: _buildCatatTab(context, data, assignedJalurs)),
                      ],
                    ),
                    // Tab 2: Tunggakan Pelanggan
                    Column(
                      children: [
                        _buildTabTopBar(
                          context,
                          title: 'Tunggakan Pelanggan',
                          subtitle: '${assignedJalurs.length} Jalur Penugasan • Ceklis & Pelunasan',
                          isSyncing: data.isSyncing,
                          onSync: triggerSyncAll,
                        ),
                        Expanded(child: ArrearsTabView(assignedJalurs: assignedJalurs)),
                      ],
                    ),
                    // Tab 3: Setoran Tunai
                    Column(
                      children: [
                        _buildTabTopBar(
                          context,
                          title: 'Setoran Tunai',
                          subtitle: 'Verifikasi Bendahara • FIFO',
                          isSyncing: data.isSyncing,
                          onSync: triggerSyncAll,
                        ),
                        Expanded(child: _buildSetoranTab(context, data)),
                      ],
                    ),
                    // Tab 4: Akun Petugas
                    Column(
                      children: [
                        _buildTabTopBar(
                          context,
                          title: 'Akun Petugas',
                          subtitle: '',
                          isSyncing: data.isSyncing,
                          onSync: triggerSyncAll,
                        ),
                        Expanded(child: _buildAkunTab(context, auth, data, assignedJalurs, themeMode)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        // 5-Tab Bottom Navigation Bar: Beranda, Catat, Tunggakan, Setoran, Akun
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: NavigationBar(
            selectedIndex: selectedTab,
            onDestinationSelected: (idx) {
              ref.read(caterHomeTabProvider.notifier).state = idx;
              if (idx == 2) {
                ref.read(caterArrearsProvider.notifier).refresh();
              } else if (idx == 3) {
                ref.read(caterSetoranProvider.notifier).refresh();
              }
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Beranda',
              ),
              const NavigationDestination(
                icon: Icon(Icons.edit_note_outlined),
                selectedIcon: Icon(Icons.edit_note_rounded),
                label: 'Catat',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: data.customers.any((c) => c.jumlahTunggakan > 0),
                  child: const Icon(Icons.receipt_long_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: data.customers.any((c) => c.jumlahTunggakan > 0),
                  child: const Icon(Icons.receipt_long_rounded),
                ),
                label: 'Tunggakan',
              ),
              const NavigationDestination(
                icon: Icon(Icons.account_balance_wallet_outlined),
                selectedIcon: Icon(Icons.account_balance_wallet_rounded),
                label: 'Setoran',
              ),
              const NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(Icons.person_rounded),
                label: 'Akun',
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Header atas stabil di dalam masing-masing tab agar tidak ada lompatan AppBar saat berpindah tab.
  Widget _buildTabTopBar(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool isSyncing,
    required VoidCallback onSync,
  }) {
    return Container(
      width: double.infinity,
      height: subtitle.isEmpty ? 52 : 56,
      color: M3Theme.headerTopColor(context),
      padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.84),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Sinkronkan dengan Server',
            onPressed: isSyncing ? null : onSync,
            icon: isSyncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.sync_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }

  /// Badge status jaringan khusus di atas SkyHorizonHeader (teks kontras di latar biru langit).
  Widget _buildConnectionBadgeOnSky(BuildContext context, CaterDataState data, {required bool compact}) {
    final pendingCount = data.pendingQueue.length;
    final isOffline = !data.isOnline;

    final Color bg;
    final Color dotColor;
    final String label;

    if (data.isSyncing) {
      bg = Colors.white.withValues(alpha: 0.22);
      dotColor = const Color(0xFFBAE6FD);
      label = 'Sinkron...';
    } else if (isOffline) {
      bg = const Color(0xFF78350F).withValues(alpha: 0.55);
      dotColor = const Color(0xFFFCD34D);
      label = compact
          ? (pendingCount > 0 ? 'Offline ($pendingCount)' : 'Offline')
          : (pendingCount > 0 ? 'Offline • $pendingCount' : 'Offline');
    } else if (pendingCount > 0) {
      bg = const Color(0xFF78350F).withValues(alpha: 0.50);
      dotColor = const Color(0xFFFCD34D);
      label = compact ? 'Antrean ($pendingCount)' : 'Online • $pendingCount';
    } else {
      bg = Colors.white.withValues(alpha: 0.18);
      dotColor = const Color(0xFF6EE7B7);
      label = 'Online';
    }

    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: _openSqliteSyncScreen,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: compact ? 10.8 : 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// TAB 0: BERANDA (Varian F "Sky Horizon Split" terpadu tanpa AppBar ganda & tanpa duplikasi angka)
  Widget _buildBerandaTab(
    BuildContext context,
    CaterAuthState auth,
    CaterDataState data,
    List<JalurPenugasan> assignedJalurs, {
    required Future<void> Function() onSyncPressed,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final total = data.customers.length;
    final recorded = data.recordedCount;
    final paidCount = data.customers.where((c) => c.sudahBayarPeriodeIni).length;
    final remaining = total - recorded;
    final belumBayarCount = data.customers
        .where((c) => c.sudahDicatatPeriodeIni && !c.sudahBayarPeriodeIni)
        .length;
    final progress = total > 0 ? recorded / total : 0.0;
    final percentText = (progress * 100).toStringAsFixed(0);
    final metrics = _selectedPeriodMetrics(data);
    final collectionRatio = metrics.kotor > 0
        ? (metrics.diterima / metrics.kotor).clamp(0.0, 1.0)
        : 0.0;
    final collectionPct = (collectionRatio * 100).round();
    final setoranOverview = ref.watch(caterSetoranProvider).overview;
    final sisaSetoran = setoranOverview?.totalSisaBelumDisetor ?? 0;
    final nextUnrecorded = data.customers
        .where((c) => !c.sudahDicatatPeriodeIni)
        .firstOrNull;
    final avgVolume = recorded > 0
        ? (metrics.volumeM3 / recorded).toStringAsFixed(1)
        : '0.0';

    void openPeriodBelumBayar() {
      final parts = data.periode.split('-');
      final yr = parts.isNotEmpty && parts[0].length == 4 ? parts[0] : null;
      final mo = parts.length >= 2 && parts[1].length == 2 ? parts[1] : null;
      ref.read(caterHomeTabProvider.notifier).state = 2;
      ref.read(caterArrearsProvider.notifier).refresh(
            q: '',
            jalurId: null,
            updateJalur: true,
            tahun: yr,
            updateTahun: true,
            bulan: mo,
            updateBulan: true,
          );
    }

    return RefreshIndicator(
      onRefresh: () => ref.read(caterDataProvider.notifier).pullFromServer(periode: data.periode),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // ── SKY HORIZON SPLIT HERO TERPADU (Status Bar -> Header -> Dock Melayang tanpa celah) ──
          SkyHorizonSplitHero(
            headerPadding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            headerChild: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Baris Profil Petugas + Pemilih Periode + Pill Online + Tombol Refresh Server
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.20),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.50),
                          width: 1.4,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _initialsFromName(auth.user?.name ?? 'Petugas Cater'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.user?.name ?? 'Petugas Cater',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => _showPeriodPicker(data),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  data.isPeriodeOpen
                                      ? Icons.calendar_today_rounded
                                      : Icons.lock_clock_rounded,
                                  size: 12,
                                  color: data.isPeriodeOpen
                                      ? const Color(0xFFCFE8FF)
                                      : const Color(0xFFFECACA),
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    '${BillingCalculator.formatPeriode(data.periode, includeCode: false)} (${data.isPeriodeOpen ? "Dibuka" : "Ditutup"})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFFD6ECFF),
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: Color(0xFFD6ECFF),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    _buildConnectionBadgeOnSky(context, data, compact: true),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Segarkan Data Server',
                      visualDensity: VisualDensity.compact,
                      onPressed: data.isSyncing ? null : onSyncPressed,
                      icon: data.isSyncing
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.sync_rounded, color: Colors.white, size: 21),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Fokus Finansial Tunggal: Sudah Diterima + % Diterima + Est. Pendapatan + Rincian Cash/Cashless
                Row(
                  children: [
                    Text(
                      'Sudah Diterima',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.86),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$collectionPct% Diterima',
                        style: M3Theme.monoStyle(
                          context,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          BillingCalculator.formatRupiah(metrics.diterima),
                          style: M3Theme.monoStyle(
                            context,
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Est. ${BillingCalculator.formatRupiah(metrics.kotor)}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.88),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 11),
                // Rincian Cash vs Cashless (1 tempat saja di Beranda)
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tunai (Cash)',
                              style: TextStyle(
                                fontSize: 10.2,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                            const SizedBox(height: 1),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                BillingCalculator.formatRupiah(metrics.diterimaCash),
                                style: M3Theme.monoStyle(
                                  context,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Cashless (QRIS)',
                              style: TextStyle(
                                fontSize: 10.2,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                            const SizedBox(height: 1),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                BillingCalculator.formatRupiah(metrics.diterimaCashless),
                                style: M3Theme.monoStyle(
                                  context,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFFBAE6FD),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            dock: SkyOverlappingDock(
              items: [
                SkyDockActionItem(
                  icon: Icons.edit_note_rounded,
                  label: 'Catat Meter',
                  iconBg: scheme.primaryContainer,
                  iconFg: scheme.onPrimaryContainer,
                  onTap: () => _openCatatWithFilter(jalurId: null, statusFilter: 'belum'),
                ),
                SkyDockActionItem(
                  icon: Icons.receipt_long_rounded,
                  label: 'Belum Bayar',
                  iconBg: scheme.errorContainer,
                  iconFg: scheme.onErrorContainer,
                  badgeCount: belumBayarCount,
                  onTap: openPeriodBelumBayar,
                ),
                SkyDockActionItem(
                  icon: Icons.storage_rounded,
                  label: 'Sync SQLite',
                  iconBg: scheme.tertiaryContainer,
                  iconFg: scheme.onTertiaryContainer,
                  badgeCount: data.pendingQueue.length,
                  onTap: _openSqliteSyncScreen,
                ),
              ],
            ),
          ),

          // ── KONTEN BERANDA (Tanpa celah kosong di bawah dock & tanpa kartu pendapatan ganda) ──
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!data.isPeriodeOpen) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_clock_rounded, size: 18, color: scheme.onErrorContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Periode ${data.periode} sedang ditutup oleh Admin. Tap pemilih periode di atas untuk berpindah ke periode yang dibuka.',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Kartu Progres Pencatatan & Pembayaran Periode
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(15),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Progres ${BillingCalculator.formatPeriode(data.periode, includeCode: false)}',
                                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '$percentText% tercatat',
                                style: M3Theme.monoStyle(
                                  context,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 11),
                        _StackedCaterPayProgressBar(
                          recorded: recorded,
                          paid: paidCount,
                          total: total,
                          height: 10,
                        ),
                        const SizedBox(height: 9),
                        Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  _ProgressLegendDot(
                                    color: scheme.primary,
                                    label: '$recorded / $total Tercatat',
                                    textColor: scheme.onSurface,
                                    bold: true,
                                  ),
                                  _ProgressLegendDot(
                                    color: scheme.tertiary,
                                    label: '$paidCount Sudah Bayar',
                                    textColor: scheme.tertiary,
                                    bold: true,
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '$remaining Sisa',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 11),

                // Kartu Ringkas Non-Duplikatif: Volume Air & Sisa Setoran Tunai
                Row(
                  children: [
                    Expanded(
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _openCatatWithFilter(jalurId: null, statusFilter: 'sudah'),
                          child: Padding(
                            padding: const EdgeInsets.all(13),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.water_drop_outlined, size: 16, color: scheme.primary),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Volume Air',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '${BillingCalculator.formatNumber(metrics.volumeM3)} m³',
                                    style: M3Theme.monoStyle(
                                      context,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Rata-rata $avgVolume m³/plg',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            ref.read(caterHomeTabProvider.notifier).state = 3;
                            ref.read(caterSetoranProvider.notifier).refresh();
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(13),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.account_balance_wallet_outlined,
                                      size: 16,
                                      color: sisaSetoran > 0 ? M3Theme.warningFg(context) : scheme.tertiary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Sisa Setoran',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    BillingCalculator.formatRupiah(sisaSetoran),
                                    style: M3Theme.monoStyle(
                                      context,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: sisaSetoran > 0 ? M3Theme.warningFg(context) : scheme.tertiary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  sisaSetoran > 0 ? 'Menunggu Bendahara' : 'Setoran nihil',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                // Pintasan 1-Tap: Lanjut Catat Pelanggan Berikutnya (hanya saat periode dibuka & masih ada sisa)
                if (data.isPeriodeOpen && nextUnrecorded != null) ...[
                  const SizedBox(height: 11),
                  Card(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => context.push('/reading', extra: nextUnrecorded),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(Icons.edit_note_rounded, color: scheme.onPrimaryContainer, size: 21),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Lanjut Catat Berikutnya',
                                    style: TextStyle(
                                      fontSize: 10.8,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.primary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${nextUnrecorded.nomorIdPelanggan} • ${nextUnrecorded.namaLengkap}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                                  ),
                                  Text(
                                    '${nextUnrecorded.namaJalur.isNotEmpty ? nextUnrecorded.namaJalur : "Kode ${nextUnrecorded.kodeJalur}"} • Stan lalu ${nextUnrecorded.stanLalu} m³',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                'Catat',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // Bagian Daftar Penugasan Jalur
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Daftar Penugasan Jalur',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${assignedJalurs.length} Area',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                if (assignedJalurs.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Belum ada jalur penugasan aktif. Tekan ikon Sync di kanan atas atau hubungi Admin Tata Usaha.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  )
                else
                  ...assignedJalurs.map((jalur) {
                    final jalurCustomers = data.customers.where((c) => c.jalurId == jalur.jalurId).toList();
                    final jTotal = jalurCustomers.length;
                    final jRecorded = jalurCustomers.where((c) => c.sudahDicatatPeriodeIni).length;
                    final jPaid = jalurCustomers.where((c) => c.sudahBayarPeriodeIni).length;
                    final jPct = jTotal > 0 ? ((jRecorded / jTotal) * 100).round() : 0;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _openCatatWithFilter(jalurId: jalur.jalurId, statusFilter: 'semua'),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        jalur.namaJalur.isNotEmpty ? jalur.namaJalur : 'Kode ${jalur.kodeJalur}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: scheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'Kode ${jalur.kodeJalur}',
                                        style: M3Theme.monoStyle(
                                          context,
                                          fontSize: 11,
                                          color: scheme.onPrimaryContainer,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                _StackedCaterPayProgressBar(
                                  recorded: jRecorded,
                                  paid: jPaid,
                                  total: jTotal,
                                  height: 7,
                                ),
                                const SizedBox(height: 7),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Wrap(
                                        spacing: 10,
                                        runSpacing: 3,
                                        children: [
                                          _ProgressLegendDot(
                                            color: scheme.primary,
                                            label: '$jRecorded/$jTotal Tercatat',
                                            textColor: scheme.onSurfaceVariant,
                                          ),
                                          _ProgressLegendDot(
                                            color: scheme.tertiary,
                                            label: '$jPaid Bayar',
                                            textColor: scheme.tertiary,
                                            bold: true,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '$jPct%',
                                      style: M3Theme.monoStyle(
                                        context,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: scheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// TAB 1: CATAT — Unified Sticky Control Card (dengan Filter Jalur Multi-Area + Status Filter)
  Widget _buildCatatTab(
    BuildContext context,
    CaterDataState data,
    List<JalurPenugasan> assignedJalurs,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final scoped = _customersInSelectedJalur(data.customers);
    final filtered = _applyFilters(scoped);
    final total = scoped.length;
    final recorded = scoped.where((c) => c.sudahDicatatPeriodeIni).length;
    final paidCount = scoped.where((c) => c.sudahBayarPeriodeIni).length;
    final recordedUnpaid = scoped
        .where((c) => c.sudahDicatatPeriodeIni && c.catatanPeriodeIni?.statusTagihan == 'belum_bayar')
        .length;
    final remaining = total - recorded;

    return Column(
      children: [
        // ── SKY HORIZON STICKY CONTROL HEADER (Varian F) ──
        SkyHorizonHeader(
          roundedBottom: true,
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Baris 1: Status Pill | Filter Jalur + Pemilih Periode
              Row(
                children: [
                  _buildConnectionBadgeOnSky(context, data, compact: true),
                  const Spacer(),
                  if (assignedJalurs.isNotEmpty) ...[
                    Builder(builder: (context) {
                      final activeJalur = _selectedJalurId != null
                          ? assignedJalurs.where((j) => j.jalurId == _selectedJalurId).firstOrNull
                          : null;
                      final jalurLabel = activeJalur != null
                          ? (activeJalur.namaJalur.isNotEmpty ? activeJalur.namaJalur : 'Kode ${activeJalur.kodeJalur}')
                          : 'Semua Jalur';
                      return Material(
                        color: activeJalur != null ? Colors.white : Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => _showJalurPicker(data, assignedJalurs),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.route_rounded,
                                  size: 13,
                                  color: activeJalur != null ? M3Theme.skyDeep : Colors.white,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  jalurLabel,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: activeJalur != null ? M3Theme.skyDeep : Colors.white,
                                  ),
                                ),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 15,
                                  color: activeJalur != null ? M3Theme.skyDeep : Colors.white,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(width: 6),
                  ],
                  Material(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _showPeriodPicker(data),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              data.isPeriodeOpen
                                  ? Icons.calendar_today_rounded
                                  : Icons.lock_clock_rounded,
                              size: 12.5,
                              color: data.isPeriodeOpen ? Colors.white : const Color(0xFFFECACA),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              BillingCalculator.formatPeriode(data.periode, includeCode: false, shortMonth: true),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                            const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 15,
                              color: Colors.white,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // Baris 2: Progress Bar Bertumpuk Ramping (angka progres sudah ada di AppBar)
              _StackedCaterPayProgressBar(
                recorded: recorded,
                paid: paidCount,
                total: total,
                height: 6,
                trackColor: Colors.white.withValues(alpha: 0.22),
                recordedColor: const Color(0xFF93C5FD),
                paidColor: const Color(0xFF34D399),
              ),

              if (!data.isPeriodeOpen) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_clock_rounded, size: 15, color: scheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Periode ${data.periode} ditutup Admin. Pilih periode lain yang dibuka.',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 10),

              // Baris 3: Search Bar Putih Kontras
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v.trim()),
                style: TextStyle(color: scheme.onSurface, fontSize: 13.5),
                decoration: InputDecoration(
                  isDense: true,
                  fillColor: scheme.surfaceContainerLow,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  hintText: 'Cari nama atau ID pelanggan...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                ),
              ),

              const SizedBox(height: 10),

              // Baris 4: Filter Chips di atas Sky Header (padding rapat agar 4 filter nyaman terlihat)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildFilterChipOnSky(context, 'semua', 'Semua ($total)'),
                    const SizedBox(width: 5),
                    _buildFilterChipOnSky(context, 'belum', 'Belum ($remaining)'),
                    const SizedBox(width: 5),
                    _buildFilterChipOnSky(context, 'sudah', 'Tercatat ($recorded)'),
                    const SizedBox(width: 5),
                    _buildFilterChipOnSky(
                      context,
                      'tercatat_belum_bayar',
                      'Belum Bayar ($recordedUnpaid)',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── SCROLLABLE DAFTAR PELANGGAN ──
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.read(caterDataProvider.notifier).pullFromServer(periode: data.periode),
            child: filtered.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            children: [
                              Icon(Icons.water_drop_outlined, size: 40, color: scheme.onSurfaceVariant),
                              const SizedBox(height: 8),
                              Text(
                                data.customers.isEmpty
                                    ? 'Belum ada data jalur. Tarik ke bawah atau tekan ikon Sync.'
                                    : 'Tidak ada pelanggan cocok dengan filter saat ini.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) {
                      final customer = filtered[idx];
                      final matchedJalur = assignedJalurs.where((j) => j.jalurId == customer.jalurId).firstOrNull;
                      final jalurName = customer.namaJalur.isNotEmpty
                          ? customer.namaJalur
                          : (matchedJalur != null && matchedJalur.namaJalur.isNotEmpty
                              ? matchedJalur.namaJalur
                              : 'Kode ${customer.kodeJalur}');
                      return _CustomerCard(
                        customer: customer,
                        jalurName: jalurName,
                        onTap: () => context.push('/reading', extra: customer),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  /// TAB 2: SETORAN TUNAI — 3 Metrik Sisa (Periode Ini, Sebelumnya, Total) + Belum Disetor + Riwayat Lintas Periode
  Widget _buildSetoranTab(BuildContext context, CaterDataState data) {
    final scheme = Theme.of(context).colorScheme;
    final setoranState = ref.watch(caterSetoranProvider);
    final overview = setoranState.overview;

    final totalSisa = overview?.totalSisaBelumDisetor ?? 0;
    final sisaIni = overview?.sisaPeriodeIni ?? 0;
    final sisaLalu = overview?.sisaPeriodeSebelumnya ?? 0;
    final hasTunggakanLama = overview?.hasTunggakanLama == true;
    final belumDisetor = overview?.belumDisetor ?? const <PendingCashPaymentItem>[];
    final riwayat = overview?.riwayatSetoran ?? const <SetoranHistoryItem>[];
    final rincianPeriode = (overview?.rincianPerPeriode ?? const <SetoranPeriodRow>[])
        .where((r) => r.sisaKewajiban > 0)
        .toList();

    return Column(
      children: [
        // ── SKY HORIZON SETORAN HERO (Varian F) ──
        SkyHorizonHeader(
          roundedBottom: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (setoranState.isLoading && overview == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                ),

              if (setoranState.error != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Gagal memuat ringkasan setoran: ${setoranState.error}',
                    style: TextStyle(fontSize: 12, color: scheme.onErrorContainer),
                  ),
                ),

              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Total Sisa Belum Disetor',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.86)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: totalSisa > 0
                          ? const Color(0xFF78350F).withValues(alpha: 0.55)
                          : const Color(0xFF064E3B).withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          totalSisa > 0 ? Icons.lock_outline_rounded : Icons.check_circle_outline_rounded,
                          size: 13,
                          color: totalSisa > 0 ? const Color(0xFFFCD34D) : const Color(0xFF6EE7B7),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          totalSisa > 0 ? 'Belum Disetor' : 'Lunas / Nihil',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: totalSisa > 0 ? const Color(0xFFFDE68A) : const Color(0xFFA7F3D0),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                BillingCalculator.formatRupiah(totalSisa),
                style: M3Theme.monoStyle(
                  context,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),

              // 2 Kotak Tonal Transparan: Periode Ini vs Periode Sebelumnya
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Periode Ini (${overview?.periodeAktif ?? data.periode})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.8, color: Colors.white.withValues(alpha: 0.85)),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            BillingCalculator.formatRupiah(sisaIni),
                            style: M3Theme.monoStyle(context, fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: hasTunggakanLama
                            ? const Color(0xFF991B1B).withValues(alpha: 0.55)
                            : Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: hasTunggakanLama
                              ? const Color(0xFFFCA5A5).withValues(alpha: 0.55)
                              : Colors.white.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Periode Sebelumnya',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.8,
                              color: hasTunggakanLama ? const Color(0xFFFECACA) : Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            BillingCalculator.formatRupiah(sisaLalu),
                            style: M3Theme.monoStyle(
                              context,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              if (hasTunggakanLama) ...[
                const SizedBox(height: 9),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7F1D1D).withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFFECACA)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Ada sisa setoran sejak ${overview?.periodeTertuaMenunggak ?? '-'} sebesar ${BillingCalculator.formatRupiah(sisaLalu)}. Segera serahkan ke Bendahara.',
                          style: const TextStyle(
                            fontSize: 11.2,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFFEE2E2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: SmoothSwipeTabPager(
            selectedIndex: _setoranSubTab,
            leftLabel: 'Belum Disetor (${rincianPeriode.length} Bln)',
            rightLabel: 'Riwayat Setoran (${riwayat.length})',
            onIndexChanged: (index) {
              if (_setoranSubTab != index) {
                setState(() => _setoranSubTab = index);
              }
            },
            leftPage: RefreshIndicator(
              onRefresh: () => ref.read(caterSetoranProvider.notifier).refresh(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
                children: [
                  if (rincianPeriode.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Text(
                          'Tidak ada periode dengan sisa kas yang menunggu disetor ke Bendahara.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    ...rincianPeriode.map((row) {
                      final txInPeriod = belumDisetor.where((t) => t.periode == row.periode).toList();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => context.push(
                              '/setoran/period',
                              extra: SetoranPeriodDetailArgs(
                                periodRow: row,
                                initialPayments: txInPeriod,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              'Periode ${row.periode}',
                                              style: M3Theme.monoStyle(context, fontSize: 14, fontWeight: FontWeight.w800),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                              decoration: BoxDecoration(
                                                color: row.isPeriodeSebelumnya
                                                    ? scheme.errorContainer
                                                    : M3Theme.warningBg(context),
                                                borderRadius: BorderRadius.circular(999),
                                              ),
                                              child: Text(
                                                row.status == 'parsial' ? 'Sebagian' : 'Belum Disetor',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: row.isPeriodeSebelumnya
                                                      ? scheme.onErrorContainer
                                                      : M3Theme.warningFg(context),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${txInPeriod.length} pembayaran pelanggan',
                                          style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          'Disetor ${BillingCalculator.formatRupiah(row.totalSudahDisetor)} / ${BillingCalculator.formatRupiah(row.totalDiterimaCater)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        BillingCalculator.formatRupiah(row.sisaKewajiban),
                                        style: M3Theme.monoStyle(
                                          context,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: row.isPeriodeSebelumnya ? scheme.error : scheme.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        size: 18,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
            rightPage: RefreshIndicator(
              onRefresh: () => ref.read(caterSetoranProvider.notifier).refresh(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
                children: [
                  if (riwayat.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Text(
                          'Belum ada riwayat setoran yang diverifikasi Bendahara.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    ...riwayat.map((st) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Card(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => context.push('/setoran/history', extra: st),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          st.kodeSetoran,
                                          style: M3Theme.monoStyle(context, fontSize: 12.5, color: scheme.primary),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: st.status == 'masuk_kas'
                                                ? scheme.tertiaryContainer
                                                : M3Theme.warningBg(context),
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            st.status == 'masuk_kas' ? 'Masuk Kas' : 'Sebagian',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: st.status == 'masuk_kas'
                                                  ? scheme.onTertiaryContainer
                                                  : M3Theme.warningFg(context),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          BillingCalculator.formatRupiah(st.nominalFisik),
                                          style: M3Theme.monoStyle(context, fontSize: 17, fontWeight: FontWeight.w800),
                                        ),
                                        Text(
                                          'Sisa: ${BillingCalculator.formatRupiah(st.sisaSesudahSetor)}',
                                          style: M3Theme.monoStyle(context, fontSize: 11.5, color: scheme.onSurfaceVariant),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Verifikator: ${st.bendaharaNama} • ${st.alokasi.length} periode teralokasi',
                                      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        )),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// TAB 3: AKUN PETUGAS
  Widget _buildAkunTab(
    BuildContext context,
    CaterAuthState auth,
    CaterDataState data,
    List<JalurPenugasan> assignedJalurs,
    ThemeMode themeMode,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final user = auth.user;
    final baseUrl = ref.read(localCacheProvider).readBaseUrl() ?? ApiConfig.defaultBaseUrl;
    final initials = _initialsFromName(user?.name ?? 'Petugas Cater');

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        SkyHorizonHeader(
          roundedBottom: true,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.20),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.55),
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  initials.isEmpty ? 'C' : initials,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user?.name ?? 'Petugas Cater',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                      ),
                      child: const Text(
                        'Cater • Unit Teknis (Peran Tunggal)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Jalur Penugasan (${assignedJalurs.length} Area)', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 6),
                if (assignedJalurs.isEmpty)
                  const Text('Belum ditugaskan', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))
                else
                  ...assignedJalurs.map((j) {
                    final count = data.customers.where((c) => c.jalurId == j.jalurId).length;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• ${j.namaJalur} (Kode ${j.kodeJalur}): $count Pelanggan',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    );
                  }),
                const Divider(height: 22),
                Text('Status Perangkat', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: data.syncError == null ? scheme.tertiary : M3Theme.warningFg(context),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      data.syncError == null ? 'Online' : 'Mode Offline Lokal',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                        color: data.syncError == null ? scheme.tertiary : M3Theme.warningFg(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  baseUrl,
                  style: M3Theme.monoStyle(context, fontSize: 11.5, fontWeight: FontWeight.w400, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.sync_rounded, color: scheme.primary),
                title: const Text('Sinkronisasi Offline SQLite', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text('${data.pendingQueue.length} antrean tertunda', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openSqliteSyncScreen,
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: Icon(
                  themeMode == ThemeMode.dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                  color: scheme.primary,
                ),
                title: const Text('Mode Malam (Dark Mode)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text(
                  themeMode == ThemeMode.dark ? 'Aktif' : 'Nonaktif (Tema Terang)',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                value: themeMode == ThemeMode.dark,
                onChanged: (_) => ref.read(themeModeProvider.notifier).toggle(),
              ),
              const Divider(height: 1),
              Builder(
                builder: (context) {
                  final savedPrinter = ref.read(printerServiceProvider).savedPrinterName;
                  return ListTile(
                    leading: Icon(Icons.print_outlined, color: scheme.primary),
                    title: const Text(
                      'Printer Bluetooth Thermal 58mm',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      savedPrinter != null && savedPrinter.isNotEmpty
                          ? 'Tersimpan: $savedPrinter • Tap untuk sambung / uji cetak'
                          : 'Belum tersambung • Pilih & sambungkan printer Bluetooth',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.push('/printer'),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.system_update_rounded, color: scheme.primary),
                title: const Text('Pembaruan Aplikasi', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text(
                  _availableUpdate != null
                      ? 'Versi baru ${_availableUpdate!.tagName} tersedia (${_availableUpdate!.formattedSize})'
                      : 'Terpasang ${AppUpdateService.currentVersionLabel} • Cek via GitHub Release',
                  style: TextStyle(
                    fontSize: 12,
                    color: _availableUpdate != null ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: _availableUpdate != null ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
                trailing: _isCheckingUpdate
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : _availableUpdate != null
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Update',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: scheme.onPrimaryContainer,
                              ),
                            ),
                          )
                        : const Icon(Icons.chevron_right_rounded),
                onTap: _isCheckingUpdate ? null : () => _checkForAppUpdate(silent: false),
              ),
              const Divider(height: 1),
              ListTile(
                leading: ClipOval(
                  child: Image.asset(
                    'assets/images/logo_tirta_tama.png',
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                  ),
                ),
                title: Text(
                  'Tentang Aplikasi (${AppUpdateService.currentVersionLabel})',
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: Text('KP-SPAMS Tirta Tama • @${user?.username ?? '-'}', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: _confirmLogout,
          style: OutlinedButton.styleFrom(
            foregroundColor: scheme.error,
            side: BorderSide(color: scheme.error.withValues(alpha: 0.35)),
          ),
          child: const Text('Keluar Akun'),
        ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFilterChipOnSky(BuildContext context, String key, String label) {
    final selected = _filter == key;
    return Material(
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => setState(() => _filter = key),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9.5, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? Colors.white : Colors.white.withValues(alpha: 0.28),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? M3Theme.skyDeep : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

class _SmoothTabStack extends StatefulWidget {
  final int selectedIndex;
  final List<Widget> children;

  const _SmoothTabStack({
    required this.selectedIndex,
    required this.children,
  });

  @override
  State<_SmoothTabStack> createState() => _SmoothTabStackState();
}

class _SmoothTabStackState extends State<_SmoothTabStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 170),
      value: 1.0,
    );
    _fade = _controller.drive(CurveTween(curve: Curves.easeOutCubic));
  }

  @override
  void didUpdateWidget(covariant _SmoothTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _direction = widget.selectedIndex > oldWidget.selectedIndex ? 1 : -1;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _fade,
      builder: (context, child) {
        final t = _fade.value;
        return Opacity(
          opacity: 0.86 + (0.14 * t),
          child: FractionalTranslation(
            translation: Offset(0.018 * _direction * (1.0 - t), 0),
            child: child,
          ),
        );
      },
      child: IndexedStack(
        index: widget.selectedIndex,
        children: widget.children,
      ),
    );
  }
}

class _StackedCaterPayProgressBar extends StatelessWidget {
  final int recorded;
  final int paid;
  final int total;
  final double height;
  final Color? trackColor;
  final Color? recordedColor;
  final Color? paidColor;

  const _StackedCaterPayProgressBar({
    required this.recorded,
    required this.paid,
    required this.total,
    this.height = 8,
    this.trackColor,
    this.recordedColor,
    this.paidColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final recRatio = total > 0 ? (recorded / total).clamp(0.0, 1.0) : 0.0;
    final paidRatio = total > 0 ? (paid / total).clamp(0.0, recRatio) : 0.0;

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: trackColor ?? scheme.outlineVariant),
            // Lapisan 1 (Biru): Progres Tercatat (Cater)
            TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: recRatio),
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              builder: (_, value, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value,
                child: Container(
                  decoration: BoxDecoration(
                    color: recordedColor ?? scheme.primary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
            // Lapisan 2 (Hijau bertumpuk di atas Biru): Progres Sudah Bayar
            TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: paidRatio),
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              builder: (_, value, _) => FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value,
                child: Container(
                  decoration: BoxDecoration(
                    color: paidColor ?? scheme.tertiary,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProgressLegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final Color textColor;
  final bool bold;

  const _ProgressLegendDot({
    required this.color,
    required this.label,
    required this.textColor,
    this.bold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: textColor,
          ),
        ),
      ],
    );
  }
}

class _CustomerCard extends StatelessWidget {
  final CustomerItem customer;
  final String jalurName;
  final VoidCallback onTap;

  const _CustomerCard({
    required this.customer,
    required this.jalurName,
    required this.onTap,
  });

  static String _initialsFromName(String raw) {
    final words = raw
        .trim()
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'[^a-zA-Z]'), ''))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'P';
    if (words.length == 1) {
      final w = words.first;
      return w.substring(0, w.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  static (Color bg, Color fg) _avatarTone(BuildContext context, String seed) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const lightPalette = [
      (Color(0xFFDBEAFE), Color(0xFF0959B8)), // Sky Blue
      (Color(0xFFE0F2FE), Color(0xFF0369A1)), // Ice Cyan
      (Color(0xFFCCFBF1), Color(0xFF0F766E)), // Sea Teal
      (Color(0xFFE2E8F0), Color(0xFF334155)), // Cool Slate
    ];
    const darkPalette = [
      (Color(0xFF15365E), Color(0xFF93C5FD)),
      (Color(0xFF0C4A6E), Color(0xFF7DD3FC)),
      (Color(0xFF134E4A), Color(0xFF5EEAD4)),
      (Color(0xFF1E293B), Color(0xFFCBD5E1)),
    ];
    final palette = isDark ? darkPalette : lightPalette;
    final idx = seed.codeUnits.fold<int>(0, (acc, u) => acc + u) % palette.length;
    return palette[idx];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rec = customer.catatanPeriodeIni;
    final laporan = rec?.laporanSalahCatat;
    final isRecordedUnpaid =
        customer.sudahDicatatPeriodeIni && rec?.statusTagihan == 'belum_bayar';
    final isRecordedPaid = customer.sudahDicatatPeriodeIni && !isRecordedUnpaid;

    final initials = _initialsFromName(customer.namaLengkap);
    final (avatarBg, avatarFg) = _avatarTone(context, customer.nomorIdPelanggan);

    final Color badgeBg;
    final Color badgeFg;
    final IconData badgeIcon;
    final String badgeTooltip;
    if (isRecordedPaid) {
      badgeBg = scheme.tertiaryContainer;
      badgeFg = scheme.onTertiaryContainer;
      badgeIcon = Icons.check_circle_rounded;
      badgeTooltip = 'Tercatat & Sudah Bayar';
    } else if (isRecordedUnpaid) {
      badgeBg = M3Theme.warningBg(context);
      badgeFg = M3Theme.warningFg(context);
      badgeIcon = Icons.payments_outlined;
      badgeTooltip = 'Tercatat, Belum Bayar';
    } else {
      badgeBg = scheme.surfaceContainer;
      badgeFg = scheme.onSurfaceVariant;
      badgeIcon = Icons.radio_button_unchecked_rounded;
      badgeTooltip = 'Belum Tercatat';
    }

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Avatar Inisial Nama Pelanggan
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: avatarBg,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  initials,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: avatarFg,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${customer.nomorIdPelanggan} • ${customer.namaLengkap}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: badgeTooltip,
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: badgeBg,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(badgeIcon, size: 16, color: badgeFg),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$jalurName • ${customer.alamat}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          customer.sudahDicatatPeriodeIni && rec != null
                              ? '${rec.stanLalu} m³ → ${rec.stanKini} m³ (${rec.pemakaianM3} m³)'
                              : '${customer.stanLalu} m³ • ${customer.namaGolongan}',
                          style: M3Theme.monoStyle(
                            context,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: customer.sudahDicatatPeriodeIni ? scheme.tertiary : scheme.onSurfaceVariant,
                          ),
                        ),
                        if (laporan != null && laporan.status == 'menunggu')
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: M3Theme.warningBg(context),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Laporan Koreksi',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: M3Theme.warningFg(context),
                              ),
                            ),
                          ),
                        if (customer.jumlahTunggakan > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: scheme.errorContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Tunggakan ${BillingCalculator.formatRupiah(customer.totalTunggakan)}',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: scheme.onErrorContainer,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (customer.sudahDicatatPeriodeIni && rec != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        rec.tanggalBayar != null && rec.tanggalBayar!.isNotEmpty
                            ? 'Dicatat: ${BillingCalculator.formatDateTime(rec.tanggalBaca, withTime: false)} • Dibayar: ${BillingCalculator.formatDateTime(rec.tanggalBayar, withTime: false)}'
                            : 'Dicatat: ${BillingCalculator.formatDateTime(rec.tanggalBaca)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
