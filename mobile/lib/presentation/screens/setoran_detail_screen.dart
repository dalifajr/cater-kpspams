import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/services/billing_calculator.dart';
import '../../core/theme/m3_theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/water_ui_widgets.dart';
import '../../data/models/cater_models.dart';
import '../providers/cater_providers.dart';

/// Argumen rute untuk membuka halaman penuh Detail Pembayaran Setoran per Periode.
class SetoranPeriodDetailArgs {
  final SetoranPeriodRow periodRow;
  final List<PendingCashPaymentItem> initialPayments;

  const SetoranPeriodDetailArgs({
    required this.periodRow,
    required this.initialPayments,
  });
}

/// Laman penuh khusus Detail Pembayaran Setoran Cater per Periode (tanpa bottom sheet berhandle).
/// Saat Cater mengklik salah satu baris pelanggan, aplikasi langsung membuka Laman Detail Cater (/reading).
class SetoranPeriodDetailScreen extends ConsumerStatefulWidget {
  final SetoranPeriodDetailArgs args;

  const SetoranPeriodDetailScreen({super.key, required this.args});

  @override
  ConsumerState<SetoranPeriodDetailScreen> createState() =>
      _SetoranPeriodDetailScreenState();
}

class _SetoranPeriodDetailScreenState
    extends ConsumerState<SetoranPeriodDetailScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  int? _openingTxId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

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

  Future<void> _openCustomerCaterDetail(PendingCashPaymentItem tx) async {
    if (_openingTxId != null) return;
    setState(() => _openingTxId = tx.id);

    try {
      final dataState = ref.read(caterDataProvider);
      if (tx.periode.isNotEmpty &&
          tx.periode != '-' &&
          dataState.periode != tx.periode) {
        await ref
            .read(caterDataProvider.notifier)
            .pullFromServer(periode: tx.periode);
      }

      if (!mounted) return;
      final latestCustomers = ref.read(caterDataProvider).customers;
      CustomerItem? matched;
      for (final c in latestCustomers) {
        if ((tx.pelangganId != null && c.id == tx.pelangganId) ||
            (tx.nomorIdPelanggan.isNotEmpty &&
                c.nomorIdPelanggan == tx.nomorIdPelanggan)) {
          matched = c;
          break;
        }
      }

      if (matched == null && tx.pelangganId != null) {
        matched = CustomerItem(
          id: tx.pelangganId!,
          nomorIdPelanggan: tx.nomorIdPelanggan,
          namaLengkap: tx.namaPelanggan,
          alamat: tx.alamat,
          jalurId: 0,
          kodeJalur: tx.nomorIdPelanggan.length >= 2
              ? tx.nomorIdPelanggan.substring(0, 2)
              : '01',
          namaJalur: '',
          golonganId: 0,
          namaGolongan: '-',
          stanLalu: 0,
          sudahDicatatPeriodeIni: true,
          jumlahTunggakan: 0,
          totalTunggakan: 0,
        );
      }

      if (matched == null) {
        AppToast.warning(
          context,
          'Data pelanggan ${tx.nomorIdPelanggan} belum tersedia di daftar Cater. Tekan Sync terlebih dahulu.',
        );
        return;
      }

      await context.push('/reading', extra: matched);
    } finally {
      if (mounted) {
        setState(() => _openingTxId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final setoranState = ref.watch(caterSetoranProvider);
    final overview = setoranState.overview;

    // Sinkronkan secara live dengan state setoran terbaru jika direfresh
    final periode = widget.args.periodRow.periode;
    final liveRow = overview?.rincianPerPeriode
            .where((r) => r.periode == periode)
            .firstOrNull ??
        widget.args.periodRow;
    final allPayments = (overview != null
            ? overview.belumDisetor.where((t) => t.periode == periode).toList()
            : List<PendingCashPaymentItem>.from(widget.args.initialPayments))
          ..sort((a, b) {
            final cmp = a.nominalBayar.compareTo(b.nominalBayar);
            return cmp != 0 ? cmp : a.id.compareTo(b.id);
          });

    // Hitung status kecukupan per transaksi (tagihan terkecil lebih dahulu).
    // Menggunakan nilai server jika tersedia, atau fallback kalkulasi lokal dari totalSudahDisetor.
    final coverageMap = <int, ({String status, int covered, int remaining})>{};
    var localBudget = liveRow.totalSudahDisetor;
    for (final tx in allPayments) {
      if (tx.coverageStatus != null && tx.coverageStatus!.isNotEmpty) {
        coverageMap[tx.id] = (
          status: tx.coverageStatus!,
          covered: tx.nominalTercukupi,
          remaining: tx.sisaBelumTercukupi,
        );
      } else {
        final nom = tx.nominalBayar;
        if (nom <= 0 || localBudget >= nom) {
          localBudget = (localBudget - nom).clamp(0, 1 << 30);
          coverageMap[tx.id] = (status: 'tercukupi', covered: nom, remaining: 0);
        } else if (localBudget > 0) {
          final cov = localBudget;
          localBudget = 0;
          coverageMap[tx.id] = (status: 'sebagian', covered: cov, remaining: nom - cov);
        } else {
          coverageMap[tx.id] = (status: 'belum', covered: 0, remaining: nom);
        }
      }
    }

    final countTercukupi = coverageMap.values.where((c) => c.status == 'tercukupi').length;
    final countSebagian = coverageMap.values.where((c) => c.status == 'sebagian').length;
    final countBelum = coverageMap.values.where((c) => c.status == 'belum').length;

    final filtered = _query.isEmpty
        ? allPayments
        : allPayments.where((tx) {
            final q = _query.toLowerCase();
            return tx.nomorIdPelanggan.toLowerCase().contains(q) ||
                tx.namaPelanggan.toLowerCase().contains(q) ||
                tx.nomorBukti.toLowerCase().contains(q) ||
                tx.alamat.toLowerCase().contains(q);
          }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Detail Pembayaran Setoran', style: TextStyle(color: Colors.white)),
            Text(
              '${allPayments.length} pembayaran • Urut terkecil dahulu',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.84),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Segarkan Data Setoran',
            onPressed: setoranState.isLoading
                ? null
                : () => ref.read(caterSetoranProvider.notifier).refresh(),
            icon: setoranState.isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, color: Colors.white),
          ),
        ],
      ),
      body: Column(
        children: [
          // Sky Horizon Header Ringkasan Periode + Pencarian Pelanggan
          SkyHorizonHeader(
            roundedBottom: true,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            BillingCalculator.formatPeriode(
                              periode,
                              includeCode: false,
                            ),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Tap baris pelanggan untuk melihat detail cater',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.84),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: liveRow.isPeriodeSebelumnya
                            ? scheme.errorContainer
                            : M3Theme.warningBg(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        liveRow.status == 'parsial'
                            ? 'Sebagian'
                            : 'Belum Disetor',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: liveRow.isPeriodeSebelumnya
                              ? scheme.onErrorContainer
                              : M3Theme.warningFg(context),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Diterima',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.82),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            BillingCalculator.formatRupiah(
                              liveRow.totalDiterimaCater,
                            ),
                            style: M3Theme.monoStyle(
                              context,
                              fontSize: 12.5,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Disetor',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.white.withValues(alpha: 0.82),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            BillingCalculator.formatRupiah(
                              liveRow.totalSudahDisetor,
                            ),
                            style: M3Theme.monoStyle(
                              context,
                              fontSize: 12.5,
                              color: const Color(0xFF9AF5C4),
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            'Sisa',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFFDE68A),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            BillingCalculator.formatRupiah(
                              liveRow.sisaKewajiban,
                            ),
                            style: M3Theme.monoStyle(
                              context,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _coverageCountPill(
                      context,
                      icon: Icons.check_circle_rounded,
                      label: '$countTercukupi Tercukupi',
                      bg: scheme.tertiaryContainer,
                      fg: scheme.onTertiaryContainer,
                    ),
                    if (countSebagian > 0)
                      _coverageCountPill(
                        context,
                        icon: Icons.timelapse_rounded,
                        label: '$countSebagian Sebagian',
                        bg: M3Theme.warningBg(context),
                        fg: M3Theme.warningFg(context),
                      ),
                    _coverageCountPill(
                      context,
                      icon: Icons.schedule_rounded,
                      label: '$countBelum Belum',
                      bg: scheme.errorContainer,
                      fg: scheme.onErrorContainer,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 13.5,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Cari ID, nama pelanggan, atau no. bukti...',
                    filled: true,
                    fillColor: scheme.surfaceContainerLowest,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),

          // Daftar Pembayaran Pelanggan (klik baris -> masuk ke Laman Detail Cater)
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref.read(caterSetoranProvider.notifier).refresh(),
              child: filtered.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 28,
                            ),
                            child: Column(
                              children: [
                                WaterDialogIconBadge(
                                  icon: Icons.payments_outlined,
                                  background: scheme.primaryContainer,
                                  foreground: scheme.onPrimaryContainer,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  _query.isNotEmpty
                                      ? 'Tidak ada pelanggan cocok dengan pencarian "$_query".'
                                      : 'Tidak ada transaksi pelanggan yang menunggu setoran pada periode ini.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) {
                        final tx = filtered[idx];
                        final isOpening = _openingTxId == tx.id;
                        final cov = coverageMap[tx.id] ??
                            (status: 'belum', covered: 0, remaining: tx.nominalBayar);
                        final isCovered = cov.status == 'tercukupi';
                        final isPartial = cov.status == 'sebagian';

                        final Color badgeBg = isCovered
                            ? scheme.tertiaryContainer
                            : (isPartial
                                ? M3Theme.warningBg(context)
                                : scheme.errorContainer);
                        final Color badgeFg = isCovered
                            ? scheme.onTertiaryContainer
                            : (isPartial
                                ? M3Theme.warningFg(context)
                                : scheme.onErrorContainer);
                        final IconData badgeIcon = isCovered
                            ? Icons.check_circle_rounded
                            : (isPartial
                                ? Icons.timelapse_rounded
                                : Icons.schedule_rounded);
                        final String badgeLabel = isCovered
                            ? 'Tercukupi'
                            : (isPartial ? 'Sebagian' : 'Belum');

                        return Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _openCustomerCaterDetail(tx),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 13,
                                vertical: 12,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          color: isCovered
                                              ? scheme.tertiaryContainer
                                              : scheme.primaryContainer,
                                          shape: BoxShape.circle,
                                        ),
                                        alignment: Alignment.center,
                                        child: isOpening
                                            ? SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                  color: isCovered
                                                      ? scheme
                                                          .onTertiaryContainer
                                                      : scheme
                                                          .onPrimaryContainer,
                                                ),
                                              )
                                            : Text(
                                                _initialsFromName(
                                                  tx.namaPelanggan,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w800,
                                                  color: isCovered
                                                      ? scheme
                                                          .onTertiaryContainer
                                                      : scheme
                                                          .onPrimaryContainer,
                                                ),
                                              ),
                                      ),
                                      const SizedBox(width: 11),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${tx.nomorIdPelanggan} • ${tx.namaPelanggan}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              tx.nomorBukti,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: M3Theme.monoStyle(
                                                context,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w400,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Dibayar: ${BillingCalculator.formatDateTime(tx.tanggalBayar)}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            BillingCalculator.formatRupiah(
                                              tx.nominalBayar,
                                            ),
                                            style: M3Theme.monoStyle(
                                              context,
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: isCovered
                                                  ? scheme.tertiary
                                                  : scheme.onSurface,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2.5,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: badgeBg,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    999,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      badgeIcon,
                                                      size: 11,
                                                      color: badgeFg,
                                                    ),
                                                    const SizedBox(width: 3),
                                                    Text(
                                                      badgeLabel,
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: badgeFg,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 3),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                size: 18,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  if (isPartial) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: M3Theme.warningBg(context),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Tercukupi',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: M3Theme.warningFg(
                                                      context,
                                                    ).withValues(alpha: 0.85),
                                                  ),
                                                ),
                                                const SizedBox(height: 1),
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Text(
                                                    BillingCalculator
                                                        .formatRupiah(
                                                      cov.covered,
                                                    ),
                                                    style: M3Theme.monoStyle(
                                                      context,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: scheme.tertiary,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  'Sisa Belum Tercukupi',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    color: M3Theme.warningFg(
                                                      context,
                                                    ).withValues(alpha: 0.85),
                                                  ),
                                                ),
                                                const SizedBox(height: 1),
                                                FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment:
                                                      Alignment.centerRight,
                                                  child: Text(
                                                    BillingCalculator
                                                        .formatRupiah(
                                                      cov.remaining,
                                                    ),
                                                    style: M3Theme.monoStyle(
                                                      context,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: M3Theme.warningFg(
                                                        context,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverageCountPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.8,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Laman penuh khusus Detail Riwayat Setoran Terverifikasi Bendahara (tanpa bottom sheet berhandle).
class SetoranHistoryDetailScreen extends StatelessWidget {
  final SetoranHistoryItem history;

  const SetoranHistoryDetailScreen({super.key, required this.history});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isFull = history.status == 'masuk_kas';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Detail Riwayat Setoran', style: TextStyle(color: Colors.white)),
            Text(
              history.kodeSetoran,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: M3Theme.monoStyle(
                context,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Colors.white.withValues(alpha: 0.84),
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          // Sky Horizon Header Ringkasan Riwayat Setoran (selaras Varian F)
          SkyHorizonHeader(
            roundedBottom: true,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.30),
                        ),
                      ),
                      child: const Icon(
                        Icons.receipt_long_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Uang Fisik Disetor',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.84),
                            ),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              BillingCalculator.formatRupiah(
                                history.nominalFisik,
                              ),
                              style: M3Theme.monoStyle(
                                context,
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4.5,
                      ),
                      decoration: BoxDecoration(
                        color: isFull
                            ? const Color(0xFF064E3B).withValues(alpha: 0.58)
                            : const Color(0xFF78350F).withValues(alpha: 0.58),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Text(
                        isFull ? 'Masuk Kas' : 'Sebagian',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isFull
                              ? const Color(0xFFA7F3D0)
                              : const Color(0xFFFDE68A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sisa Sebelum Setor',
                              style: TextStyle(
                                fontSize: 10.2,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              BillingCalculator.formatRupiah(
                                history.sisaSebelumSetor,
                              ),
                              style: M3Theme.monoStyle(
                                context,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.22),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sisa Sesudah Setor',
                              style: TextStyle(
                                fontSize: 10.2,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              BillingCalculator.formatRupiah(
                                history.sisaSesudahSetor,
                              ),
                              style: M3Theme.monoStyle(
                                context,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: history.sisaSesudahSetor == 0
                                    ? const Color(0xFF9AF5C4)
                                    : Colors.white,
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
          ),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(15),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _infoRow(context, 'Kode Setoran', history.kodeSetoran),
                        _infoRow(context, 'Bendahara Verifikator', history.bendaharaNama),
                        _infoRow(
                          context,
                          'Tanggal Serah Terima',
                          BillingCalculator.formatDateTime(
                            history.tanggalSerahTerima,
                          ),
                        ),
                        if (history.catatan != null &&
                            history.catatan!.isNotEmpty) ...[
                          const Divider(height: 18),
                          Text(
                            'Catatan Bendahara',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            history.catatan!,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
          const SizedBox(height: 16),
          Text(
            'Alokasi FIFO per Periode (${history.alokasi.length})',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (history.alokasi.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  'Tidak ada rincian alokasi periode.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            )
          else
            ...history.alokasi.map((a) {
              final lunas = a.statusPeriodeSesudah.toLowerCase() == 'lunas' ||
                  a.statusPeriodeSesudah.toLowerCase() == 'masuk_kas';
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                BillingCalculator.formatPeriode(a.periode),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: lunas
                                      ? scheme.tertiaryContainer
                                      : M3Theme.warningBg(context),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  a.statusPeriodeSesudah.toLowerCase() == 'parsial'
                                      ? 'SEBAGIAN'
                                      : a.statusPeriodeSesudah
                                          .replaceAll('_', ' ')
                                          .toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: lunas
                                        ? scheme.onTertiaryContainer
                                        : M3Theme.warningFg(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          BillingCalculator.formatRupiah(
                            a.nominalDialokasikan,
                          ),
                          style: M3Theme.monoStyle(
                            context,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: scheme.tertiary,
                          ),
                        ),
                      ],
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

  Widget _infoRow(BuildContext context, String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: M3Theme.monoStyle(
                context,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
