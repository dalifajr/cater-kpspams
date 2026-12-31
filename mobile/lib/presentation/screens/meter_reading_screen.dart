import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/api_client.dart';
import '../../core/services/billing_calculator.dart';
import '../../core/services/photo_service.dart';
import '../../core/theme/m3_theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/water_ui_widgets.dart';
import '../../data/models/cater_models.dart';
import '../providers/cater_providers.dart';

/// Layar Catat Meter — 100% sesuai Mockup Catat Meter (f7ce449e.jpeg):
/// - Kartu pelanggan + Meter Bulan Lalu
/// - Kotak Angka Meter Baru berbingkai biru #2563EB + badge selisih hijau "+X m³"
/// - Pratinjau foto dengan pill hijau "Foto Meter Disimpan" + tombol Ambil Ulang
/// - Kotak Estimasi Tagihan biru lembut (Pemakaian + Biaya Abodemen Rp 5.000)
/// - Mode Terkunci saat sudah tercatat + Cetak Ulang Struk + Laporkan Salah Catat ke Admin
class MeterReadingScreen extends ConsumerStatefulWidget {
  final CustomerItem customer;

  const MeterReadingScreen({super.key, required this.customer});

  @override
  ConsumerState<MeterReadingScreen> createState() => _MeterReadingScreenState();
}

class _MeterReadingScreenState extends ConsumerState<MeterReadingScreen> {
  final _formKey = GlobalKey<FormState>();
  final _stanController = TextEditingController();
  final _catatanController = TextEditingController();

  CapturedMeterPhoto? _photo;
  String _tipePembacaan = 'normal';
  bool _isSubmitting = false;
  bool _isReportingError = false;
  int _photoReloadTick = 0;
  BillingCalculation? _savedBill;
  String? _savedStatusNote;
  String? _submitError;

  @override
  void dispose() {
    _stanController.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  static String _formatKanalBayar(String? kanal) {
    switch (kanal) {
      case 'midtrans':
        return 'Cashless';
      case 'tunai_cater':
        return 'Cash (Petugas Cater)';
      case 'tunai_bendahara':
        return 'Cash (Kantor Bendahara)';
      default:
        return 'Cash';
    }
  }

  CustomerItem _currentCustomer(CaterDataState data) {
    for (final c in data.customers) {
      if (c.id == widget.customer.id) return c;
    }
    return widget.customer;
  }

  TarifAktif _resolveTarif() {
    final found = ref.read(caterDataProvider).tarifForGolongan(widget.customer.golonganId);
    return found ??
        TarifAktif(
          golonganId: widget.customer.golonganId,
          kodeGolongan: 'RT',
          namaGolongan: widget.customer.namaGolongan,
          tarifPerM3: 2500,
          biayaAbodemen: 5000,
          biayaAdmin: 0,
          subsidi: 0,
        );
  }

  int? get _parsedStanKini => int.tryParse(_stanController.text.trim());

  bool get _isDecreased {
    final val = _parsedStanKini;
    return val != null &&
        BillingCalculator.isMeterDecreased(stanLalu: widget.customer.stanLalu, stanKini: val);
  }

  BillingCalculation? get _previewCalc {
    final val = _parsedStanKini;
    if (val == null) return null;
    final tarif = _resolveTarif();
    return BillingCalculator.calculate(
      stanLalu: widget.customer.stanLalu,
      stanKini: val,
      tarifPerM3: tarif.tarifPerM3,
      biayaAbodemen: tarif.biayaAbodemen,
      biayaAdmin: tarif.biayaAdmin,
      subsidi: tarif.subsidi,
      tipePembacaan: _tipePembacaan,
    );
  }

  Future<void> _capturePhoto({bool fromGallery = false}) async {
    final photo = await ref.read(photoServiceProvider).captureMeterPhoto(fromGallery: fromGallery);
    if (photo != null && mounted) {
      setState(() => _photo = photo);
    }
  }

  Future<void> _openReportErrorDialog(CustomerItem customer, RecordedReadingSummary rec) async {
    if (rec.readingId == null) {
      AppToast.warning(context, 'Sinkronkan data terlebih dahulu sebelum melaporkan salah catat.');
      return;
    }

    final result = await showDialog<({String alasan, int? usulan})>(
      context: context,
      builder: (_) => _ReportMisreadDialog(
        nomorIdPelanggan: customer.nomorIdPelanggan,
        stanTercatat: rec.stanKini,
      ),
    );

    if (result == null || !mounted) return;

    setState(() => _isReportingError = true);
    try {
      await ref.read(caterDataProvider.notifier).reportMisread(
            pelangganId: customer.id,
            readingId: rec.readingId!,
            alasanKoreksi: result.alasan,
            stanUsulan: result.usulan,
          );
      if (!mounted) return;
      AppToast.success(context, 'Laporan salah catat berhasil dikirim ke Admin.');
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Gagal mengirim laporan: $e');
    } finally {
      if (mounted) setState(() => _isReportingError = false);
    }
  }

  Future<void> _submitReading(CustomerItem customer) async {
    if (customer.sudahDicatatPeriodeIni) return;
    final dataState = ref.read(caterDataProvider);
    if (!dataState.isPeriodeOpen) {
      setState(() {
        _submitError = 'Periode pencatatan ${dataState.periode} sedang ditutup oleh Admin.';
      });
      return;
    }

    if (!_formKey.currentState!.validate()) return;
    if (_photo == null) {
      AppToast.warning(context, 'Ambil foto meter air terlebih dahulu sebagai bukti pelaporan.');
      return;
    }

    final stanKini = _parsedStanKini!;
    if (_isDecreased && _tipePembacaan == 'normal') {
      final exceptionResult = await showDialog<({String tipe, String catatan})>(
        context: context,
        builder: (_) => _MeterDecreaseExceptionDialog(
          stanLalu: customer.stanLalu,
          stanKini: stanKini,
        ),
      );
      if (exceptionResult == null || !mounted) return;
      setState(() {
        _tipePembacaan = exceptionResult.tipe;
        _catatanController.text = exceptionResult.catatan;
      });
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    final submissionId = const Uuid().v4();
    final api = ref.read(apiClientProvider);
    final calc = _previewCalc!;

    try {
      final res = await api.submitReading(
        clientSubmissionId: submissionId,
        pelangganId: customer.id,
        periode: dataState.periode,
        stanKini: stanKini,
        tipePembacaan: _tipePembacaan,
        catatanPengecualian: _catatanController.text,
      );

      final resData = Map<String, dynamic>.from(res['data'] as Map);
      final readingId = (resData['reading']['id'] as num).toInt();

      String photoNote = 'Data & foto meter tersinkron ke server. Catatan periode ini sekarang terkunci.';
      String? uploadedPhotoUrl;
      bool photoUploadFailed = false;
      try {
        final photoRes = await api.uploadReadingPhoto(
          readingId: readingId,
          bytes: _photo!.bytes,
          filename: _photo!.filename,
        );
        final pData = photoRes['data'];
        if (pData is Map && pData['photo_url'] != null) {
          uploadedPhotoUrl = pData['photo_url'].toString();
        }
      } catch (_) {
        photoUploadFailed = true;
        photoNote = 'Angka meter tersimpan di server, foto masuk antrean unggah ulang saat sinyal stabil.';
      }

      final recordedSummary = RecordedReadingSummary(
        readingId: readingId,
        stanLalu: customer.stanLalu,
        stanKini: stanKini,
        pemakaianM3: calc.pemakaianM3,
        biayaPemakaian: calc.biayaPemakaian,
        biayaAbodemen: calc.biayaAbodemen,
        totalTagihan: calc.totalTagihan,
        statusTagihan: 'belum_bayar',
        tanggalBaca: DateTime.now().toIso8601String(),
        photoUrl: uploadedPhotoUrl,
      );

      if (photoUploadFailed && _photo != null) {
        await ref.read(caterDataProvider.notifier).enqueueOfflineReading(
              PendingReadingItem(
                clientSubmissionId: submissionId,
                pelangganId: customer.id,
                nomorIdPelanggan: customer.nomorIdPelanggan,
                namaPelanggan: customer.namaLengkap,
                periode: dataState.periode,
                stanLalu: customer.stanLalu,
                stanKini: stanKini,
                tipePembacaan: _tipePembacaan,
                catatanPengecualian: _catatanController.text.trim(),
                photoBase64: base64Encode(_photo!.bytes),
                photoFilename: _photo!.filename,
                dataSyncStatus: 'synced',
                photoSyncStatus: 'failed',
                remoteReadingId: readingId,
                lastError: 'Foto gagal diunggah saat pencatatan.',
              ),
              summary: recordedSummary,
            );
      } else {
        await ref.read(caterDataProvider.notifier).markCustomerRecordedLocally(
              customer.id,
              stanKini,
              summary: recordedSummary,
            );
      }

      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _savedBill = calc;
        _savedStatusNote = photoNote;
      });
    } on ApiException catch (e) {
      if (e.statusCode != null) {
        if (e.statusCode == 422) {
          ref.read(caterDataProvider.notifier).pullFromServer(periode: dataState.periode);
        }
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _submitError = e.message;
        });
        AppToast.error(context, e.message);
        return;
      }
      await _saveOfflineFallback(customer, submissionId, dataState.periode, stanKini, calc);
    } catch (_) {
      await _saveOfflineFallback(customer, submissionId, dataState.periode, stanKini, calc);
    }
  }

  Future<void> _saveOfflineFallback(
    CustomerItem customer,
    String submissionId,
    String periode,
    int stanKini,
    BillingCalculation calc,
  ) async {
    final summary = RecordedReadingSummary(
      stanLalu: customer.stanLalu,
      stanKini: stanKini,
      pemakaianM3: calc.pemakaianM3,
      biayaPemakaian: calc.biayaPemakaian,
      biayaAbodemen: calc.biayaAbodemen,
      totalTagihan: calc.totalTagihan,
      statusTagihan: 'belum_bayar',
      tanggalBaca: DateTime.now().toIso8601String(),
    );

    await ref.read(caterDataProvider.notifier).enqueueOfflineReading(
          PendingReadingItem(
            clientSubmissionId: submissionId,
            pelangganId: customer.id,
            nomorIdPelanggan: customer.nomorIdPelanggan,
            namaPelanggan: customer.namaLengkap,
            periode: periode,
            stanLalu: customer.stanLalu,
            stanKini: stanKini,
            tipePembacaan: _tipePembacaan,
            catatanPengecualian: _catatanController.text.trim(),
            photoBase64: _photo != null ? base64Encode(_photo!.bytes) : null,
            photoFilename: _photo?.filename,
            dataSyncStatus: 'pending',
            photoSyncStatus: _photo != null ? 'pending' : 'none',
          ),
          summary: summary,
        );

    if (!mounted) return;
    setState(() {
      _isSubmitting = false;
      _savedBill = calc;
      _savedStatusNote = 'Tersimpan sementara lokal (Offline) — menunggu sinkronisasi ke server.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(caterAuthProvider);
    final data = ref.watch(caterDataProvider);
    final customer = _currentCustomer(data);
    final calc = _previewCalc;
    final periode = data.periode;

    final isLockedRecorded = customer.sudahDicatatPeriodeIni;
    final isPeriodeClosed = !data.isPeriodeOpen;
    final formattedPeriode = BillingCalculator.formatPeriode(periode);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${customer.nomorIdPelanggan} • ${customer.namaLengkap}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            Text(
              '${customer.alamat} • ${customer.namaGolongan}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Colors.white.withValues(alpha: 0.84),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _buildStickyBottomBar(
        context,
        customer: customer,
        periode: periode,
        caterName: auth.user?.name ?? 'Cater',
        isLockedRecorded: isLockedRecorded,
        isPeriodeClosed: isPeriodeClosed,
      ),
      body: Column(
        children: [
          // ── Sky Horizon Header Periode & Status Terpadu (Varian F, tanpa banner ganda di bawah) ──
          SkyHorizonHeader(
            roundedBottom: true,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.calendar_month_rounded,
                      size: 18,
                      color: Colors.white.withValues(alpha: 0.90),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Periode Cater',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.80),
                            ),
                          ),
                          Text(
                            formattedPeriode,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isLockedRecorded && customer.sudahBayarPeriodeIni)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF064E3B).withValues(alpha: 0.58),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.30)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle_rounded, size: 13, color: Color(0xFF6EE7B7)),
                            const SizedBox(width: 5),
                            Text(
                              'Lunas • ${customer.catatanPeriodeIni?.kanalBayar == "midtrans" ? "Cashless" : "Cash"}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFA7F3D0),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                        decoration: BoxDecoration(
                          color: isLockedRecorded
                              ? const Color(0xFF78350F).withValues(alpha: 0.58)
                              : (isPeriodeClosed
                                  ? const Color(0xFF7F1D1D).withValues(alpha: 0.58)
                                  : Colors.white.withValues(alpha: 0.18)),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
                        ),
                        child: Text(
                          isLockedRecorded
                              ? 'Tercatat • Belum Bayar'
                              : (isPeriodeClosed ? 'Ditutup' : 'Dibuka'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: isLockedRecorded
                                ? const Color(0xFFFDE68A)
                                : (isPeriodeClosed ? const Color(0xFFFECACA) : Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
                if (isLockedRecorded && customer.sudahBayarPeriodeIni && customer.catatanPeriodeIni?.tanggalBayar != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Dibayar melalui ${_formatKanalBayar(customer.catatanPeriodeIni?.kanalBayar)} pada ${BillingCalculator.formatDateTime(customer.catatanPeriodeIni!.tanggalBayar)}',
                    style: TextStyle(
                      fontSize: 11.2,
                      color: Colors.white.withValues(alpha: 0.86),
                    ),
                  ),
                ],
              ],
            ),
          ),

          Expanded(
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                children: [
                  if (customer.jumlahTunggakan > 0) ...[
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => context.push('/payment', extra: customer),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.payments_outlined, size: 17, color: scheme.onErrorContainer),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tunggakan ${customer.jumlahTunggakan} bln (${BillingCalculator.formatRupiah(customer.totalTunggakan)}) • Bayar Cash / Cashless',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, size: 18, color: scheme.onErrorContainer),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // ── MODE TERKUNCI: Sudah dicatat pada periode ini ──
                  if (isLockedRecorded) ...[
                    if (_savedStatusNote != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 18, color: scheme.onPrimaryContainer),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _savedStatusNote!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],

                    if (customer.catatanPeriodeIni != null) ...[
                      // Dokumentasi Foto Meter Air
                      Builder(builder: (context) {
                        final rec = customer.catatanPeriodeIni!;
                        final photoUrl = ref.read(apiClientProvider).resolveMediaUrl(rec.photoUrl);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Dokumentasi Foto Meter', style: TextStyle(fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 10),
                                  if (_photo != null)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: Image.memory(
                                        _photo!.bytes,
                                        height: 185,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  else if (photoUrl != null)
                                    GestureDetector(
                                      onTap: () => _openFullScreenPhoto(photoUrl, 'Foto Meter • $formattedPeriode'),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.network(
                                          photoUrl,
                                          key: ValueKey('${photoUrl}_$_photoReloadTick'),
                                          height: 190,
                                          width: double.infinity,
                                          fit: BoxFit.cover,
                                          frameBuilder: (ctx, child, frame, wasSync) {
                                            if (frame == null) return child;
                                            return Stack(
                                              alignment: Alignment.bottomRight,
                                              children: [
                                                child,
                                                Padding(
                                                  padding: const EdgeInsets.all(8),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                    decoration: BoxDecoration(
                                                      color: Colors.black.withValues(alpha: 0.72),
                                                      borderRadius: BorderRadius.circular(999),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        Icon(Icons.zoom_in_rounded, size: 14, color: Colors.white),
                                                        SizedBox(width: 4),
                                                        Text(
                                                          'Perbesar',
                                                          style: TextStyle(
                                                            fontSize: 11,
                                                            color: Colors.white,
                                                            fontWeight: FontWeight.w600,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            );
                                          },
                                          loadingBuilder: (_, child, prog) => prog == null
                                              ? child
                                              : Container(
                                                  height: 190,
                                                  color: scheme.surfaceContainer,
                                                  child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                                                ),
                                          errorBuilder: (_, _, _) => Container(
                                            height: 120,
                                            width: double.infinity,
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: scheme.surfaceContainer,
                                              borderRadius: BorderRadius.circular(12),
                                              border: Border.all(color: scheme.outlineVariant),
                                            ),
                                            child: Column(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              children: [
                                                Text(
                                                  'Foto meter belum dapat dimuat',
                                                  style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                                                ),
                                                const SizedBox(height: 8),
                                                TextButton.icon(
                                                  onPressed: () => setState(() => _photoReloadTick++),
                                                  icon: const Icon(Icons.refresh_rounded, size: 16),
                                                  label: const Text('Muat Ulang Foto'),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    Container(
                                      height: 84,
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainer,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(color: scheme.outlineVariant),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.image_not_supported_outlined, size: 20, color: scheme.onSurfaceVariant),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Foto meter belum diunggah',
                                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),

                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Rincian Tagihan Periode Ini', style: TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 10),
                              _billRow(context, 'Meter Bulan Lalu', '${customer.catatanPeriodeIni!.stanLalu} m³'),
                              _billRow(context, 'Meter Bulan Ini', '${customer.catatanPeriodeIni!.stanKini} m³'),
                              _billRow(context, 'Volume Pemakaian', '${customer.catatanPeriodeIni!.pemakaianM3} m³'),
                              if (customer.catatanPeriodeIni!.tanggalBaca != null &&
                                  customer.catatanPeriodeIni!.tanggalBaca!.isNotEmpty)
                                _billRow(
                                  context,
                                  'Tanggal Dicatat',
                                  BillingCalculator.formatDateTime(customer.catatanPeriodeIni!.tanggalBaca),
                                ),
                              if (customer.catatanPeriodeIni!.tanggalBayar != null &&
                                  customer.catatanPeriodeIni!.tanggalBayar!.isNotEmpty)
                                _billRow(
                                  context,
                                  'Tanggal Dibayar',
                                  BillingCalculator.formatDateTime(customer.catatanPeriodeIni!.tanggalBayar),
                                ),
                              if (customer.sudahBayarPeriodeIni)
                                _billRow(
                                  context,
                                  'Kanal Pembayaran',
                                  _formatKanalBayar(customer.catatanPeriodeIni!.kanalBayar),
                                ),
                              _billRow(context, 'Biaya Pemakaian', BillingCalculator.formatRupiah(customer.catatanPeriodeIni!.biayaPemakaian)),
                              _billRow(context, 'Biaya Abodemen', BillingCalculator.formatRupiah(customer.catatanPeriodeIni!.biayaAbodemen)),
                              const Divider(height: 20),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Total Tagihan', style: TextStyle(fontWeight: FontWeight.w700)),
                                  Text(
                                    BillingCalculator.formatRupiah(customer.catatanPeriodeIni!.totalTagihan),
                                    style: M3Theme.monoStyle(context, fontSize: 18, color: scheme.primary),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),

                      if (customer.catatanPeriodeIni!.laporanSalahCatat != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: M3Theme.warningBg(context),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.flag_rounded, size: 17, color: M3Theme.warningFg(context)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Laporan Salah Catat (${customer.catatanPeriodeIni!.laporanSalahCatat!.status.toUpperCase()})',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: M3Theme.warningFg(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(
                                'Alasan: ${customer.catatanPeriodeIni!.laporanSalahCatat!.alasanKoreksi}',
                                style: TextStyle(fontSize: 12.5, color: M3Theme.warningFg(context)),
                              ),
                              if (customer.catatanPeriodeIni!.laporanSalahCatat!.stanUsulan != null)
                                Text(
                                  'Usulan stan benar: ${customer.catatanPeriodeIni!.laporanSalahCatat!.stanUsulan} m³',
                                  style: M3Theme.monoStyle(context, fontSize: 12, color: M3Theme.warningFg(context)),
                                ),
                              if (customer.catatanPeriodeIni!.laporanSalahCatat!.catatanAdmin != null &&
                                  customer.catatanPeriodeIni!.laporanSalahCatat!.catatanAdmin!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Catatan Admin: ${customer.catatanPeriodeIni!.laporanSalahCatat!.catatanAdmin}',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: M3Theme.warningFg(context)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ]

                  // ── MODE PERIODE DITUTUP ADMIN ──
                  else if (isPeriodeClosed) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: scheme.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.lock_clock_rounded, color: scheme.onErrorContainer),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Periode Pencatatan $formattedPeriode Ditutup',
                                  style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onErrorContainer),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Admin menutup pencatatan untuk periode ini. Kembali ke tab Catat dan pilih periode yang berstatus DIBUKA.',
                                  style: TextStyle(fontSize: 12.5, color: scheme.onErrorContainer),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ]

            // ── MODE INPUT AKTIF (100% Persis Mockup Catat Meter) ──
            else ...[
              if (_submitError != null) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _submitError!,
                          style: TextStyle(color: scheme.onErrorContainer, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // ── KARTU UTAMA: Meter Bulan Lalu + Input Besar Angka Meter Baru + Foto Meter ──
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text('Meter Bulan Lalu: ', style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant)),
                          Text(
                            '${customer.stanLalu} m³',
                            style: M3Theme.monoStyle(context, fontSize: 14, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Kotak Input Besar Berbingkai Biru + Pill Delta "+X m³" (Persis Mockup)
                      TextFormField(
                        controller: _stanController,
                        enabled: _savedBill == null,
                        keyboardType: TextInputType.number,
                        style: M3Theme.monoStyle(context, fontSize: 24, fontWeight: FontWeight.w700),
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Angka Meter Baru (m³)',
                          labelStyle: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
                          hintText: '${customer.stanLalu + 10}',
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: scheme.primary, width: 1.5),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: scheme.primary, width: 2),
                          ),
                          suffixIcon: calc != null
                              ? Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: _isDecreased ? scheme.errorContainer : scheme.tertiaryContainer,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          _isDecreased
                                              ? '${_parsedStanKini! - customer.stanLalu} m³'
                                              : '+${calc.pemakaianM3} m³',
                                          style: M3Theme.monoStyle(
                                            context,
                                            fontSize: 12,
                                            color: _isDecreased
                                                ? scheme.onErrorContainer
                                                : scheme.onTertiaryContainer,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : null,
                        ),
                        validator: (v) {
                          final parsed = int.tryParse((v ?? '').trim());
                          if (parsed == null || parsed < 0) {
                            return 'Masukkan angka meter bulat yang valid';
                          }
                          return null;
                        },
                      ),

                      if (_isDecreased) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: scheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Stan kini lebih kecil dari stan lalu (${customer.stanLalu} m³).',
                                style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onErrorContainer),
                              ),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<String>(
                                initialValue: _tipePembacaan,
                                decoration: const InputDecoration(labelText: 'Jenis Pengecualian'),
                                items: const [
                                  DropdownMenuItem(value: 'normal', child: Text('Normal (Ditolak jika turun)')),
                                  DropdownMenuItem(value: 'pergantian_meter', child: Text('Pergantian Meter Baru')),
                                  DropdownMenuItem(value: 'pengecualian', child: Text('Pengecualian / Meter Rusak')),
                                ],
                                onChanged: (v) => setState(() => _tipePembacaan = v ?? 'normal'),
                              ),
                              const SizedBox(height: 8),
                              TextFormField(
                                controller: _catatanController,
                                maxLines: 2,
                                style: TextStyle(color: scheme.onSurface),
                                decoration: const InputDecoration(
                                  labelText: 'Alasan Wajib',
                                  hintText: 'Jelaskan alasan angka meter turun...',
                                ),
                                validator: (v) {
                                  if (_isDecreased && _tipePembacaan != 'normal' && (v == null || v.trim().isEmpty)) {
                                    return 'Alasan wajib diisi';
                                  }
                                  return null;
                                },
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),

                      // Pratinjau Foto Meter dengan animasi halus
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 240),
                        switchInCurve: Curves.easeOutCubic,
                        child: _photo != null
                            ? Stack(
                                key: ValueKey('photo_${_photo!.filename}_${_photo!.sizeKb}'),
                                alignment: Alignment.bottomCenter,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.memory(
                                      _photo!.bytes,
                                      height: 185,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: scheme.tertiaryContainer,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.check_circle_rounded, size: 15, color: scheme.onTertiaryContainer),
                                          const SizedBox(width: 5),
                                          Text(
                                            'Foto Meter Disimpan (${_photo!.sizeKb} KB)',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: scheme.onTertiaryContainer,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : Container(
                                key: const ValueKey('photo_empty'),
                                height: 135,
                                width: double.infinity,
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainer,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: scheme.outlineVariant),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.camera_alt_outlined, size: 34, color: scheme.onSurfaceVariant),
                                    const SizedBox(height: 6),
                                    Text(
                                      'Ambil foto angka meter air untuk dokumentasi',
                                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ),
                      ),

                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _capturePhoto(),
                              icon: const Icon(Icons.camera_alt_outlined, size: 18),
                              label: Text(_photo == null ? 'Ambil Foto Meter' : 'Ambil Ulang'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => _capturePhoto(fromGallery: true),
                            icon: const Icon(Icons.photo_library_outlined, size: 18),
                            label: const Text('Galeri'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // ── Kotak Estimasi Tagihan Biru Lembut dengan AnimatedSize ──
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: calc != null
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Estimasi Tagihan: ${BillingCalculator.formatRupiah(calc.totalTagihan)}',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Pemakaian: ${BillingCalculator.formatRupiah(calc.biayaPemakaian)} (${calc.pemakaianM3} m³) • Biaya Abodemen: ${BillingCalculator.formatRupiah(calc.biayaAbodemen)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onPrimaryContainer.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              const SizedBox(height: 12),
            ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openFullScreenPhoto(String photoUrl, String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: Center(
                child: Image.network(
                  photoUrl,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Foto meter gagal dimuat.', style: TextStyle(color: Colors.white)),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              right: 8,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _buildStickyBottomBar(
    BuildContext context, {
    required CustomerItem customer,
    required String periode,
    required String caterName,
    required bool isLockedRecorded,
    required bool isPeriodeClosed,
  }) {
    final scheme = Theme.of(context).colorScheme;

    if (isLockedRecorded && customer.catatanPeriodeIni != null) {
      final rec = customer.catatanPeriodeIni!;
      return Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                // Tombol utama terbesar: Lanjut Catat
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: () {
                        ref.read(caterHomeTabProvider.notifier).state = 1;
                        context.go('/home');
                      },
                      icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                      label: const Text(
                        'Lanjut Catat',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                // Tombol ikon-saja: Bayar Tunai (jika belum bayar)
                if (rec.statusTagihan == 'belum_bayar') ...[
                  const SizedBox(width: 8),
                  _compactIconAction(
                    tooltip: 'Bayar Tunai',
                    icon: Icons.payments_rounded,
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                    borderColor: scheme.primary.withValues(alpha: 0.3),
                    onPressed: () => context.push('/payment', extra: customer),
                  ),
                ],
                const SizedBox(width: 8),
                // Tombol ikon-saja: Riwayat Pembayaran & Foto
                _compactIconAction(
                  tooltip: 'Riwayat Pembayaran & Foto',
                  icon: Icons.history_rounded,
                  backgroundColor: scheme.surfaceContainerLow,
                  foregroundColor: scheme.onSurface,
                  borderColor: scheme.outlineVariant,
                  onPressed: () => context.push('/payment', extra: customer),
                ),
                const SizedBox(width: 8),
                // Tombol ikon-saja: Cetak Ulang Struk 58mm
                _compactIconAction(
                  tooltip: 'Cetak Ulang Struk 58mm',
                  icon: Icons.print_rounded,
                  backgroundColor: scheme.surfaceContainerLow,
                  foregroundColor: scheme.onSurface,
                  borderColor: scheme.outlineVariant,
                  onPressed: () {
                    final receipt = ref.read(printerServiceProvider).buildReceiptText(
                          nomorIdPelanggan: customer.nomorIdPelanggan,
                          namaPelanggan: customer.namaLengkap,
                          periode: periode,
                          stanLalu: rec.stanLalu,
                          stanKini: rec.stanKini,
                          pemakaianM3: rec.pemakaianM3,
                          biayaPemakaian: rec.biayaPemakaian,
                          biayaAbodemen: rec.biayaAbodemen,
                          totalTagihan: rec.totalTagihan,
                          statusTagihan: rec.statusTagihan == 'menunggu_verifikasi_setoran'
                              ? 'LUNAS (TUNAI)'
                              : rec.statusTagihan.toUpperCase().replaceAll('_', ' '),
                          namaCater: caterName,
                        );
                    ref.read(printerServiceProvider).printOrSimulate(context, receiptText: receipt);
                  },
                ),
                // Tombol ikon-saja: Laporkan Salah Catat (jika belum dilaporkan)
                if (rec.laporanSalahCatat == null) ...[
                  const SizedBox(width: 8),
                  _compactIconAction(
                    tooltip: 'Laporkan Salah Catat ke Admin',
                    icon: Icons.flag_outlined,
                    backgroundColor: scheme.surfaceContainerLow,
                    foregroundColor: scheme.error,
                    borderColor: scheme.error.withValues(alpha: 0.45),
                    isLoading: _isReportingError,
                    onPressed: _isReportingError
                        ? null
                        : () => _openReportErrorDialog(customer, rec),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (!isLockedRecorded && !isPeriodeClosed) {
      return Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: SizedBox(
              height: 48,
              width: double.infinity,
              child: FilledButton(
                onPressed: _isSubmitting ? null : () => _submitReading(customer),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Simpan & Terbitkan Tagihan'),
              ),
            ),
          ),
        ),
      );
    }

    return null;
  }

  Widget _compactIconAction({
    required String tooltip,
    required IconData icon,
    required Color backgroundColor,
    required Color foregroundColor,
    required Color borderColor,
    required VoidCallback? onPressed,
    bool isLoading = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: backgroundColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onPressed,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: foregroundColor),
                    )
                  : Icon(icon, size: 20, color: foregroundColor),
            ),
          ),
        ),
      ),
    );
  }

  Widget _billRow(BuildContext context, String label, String value) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          Text(value, style: M3Theme.monoStyle(context, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Dialog StatefulWidget terpisah agar TextEditingController didispose otomatis
/// oleh lifecycle Flutter SETELAH animasi tutup dialog selesai (mencegah `_dependents.isEmpty`).
class _ReportMisreadDialog extends StatefulWidget {
  final String nomorIdPelanggan;
  final int stanTercatat;

  const _ReportMisreadDialog({
    required this.nomorIdPelanggan,
    required this.stanTercatat,
  });

  @override
  State<_ReportMisreadDialog> createState() => _ReportMisreadDialogState();
}

class _ReportMisreadDialogState extends State<_ReportMisreadDialog> {
  final _formKey = GlobalKey<FormState>();
  final _usulanCtrl = TextEditingController();
  final _alasanCtrl = TextEditingController();

  @override
  void dispose() {
    _usulanCtrl.dispose();
    _alasanCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.flag_rounded, color: scheme.error),
      title: const Text('Laporkan Salah Catat'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Notifikasi akan langsung dikirim ke Admin Tata Usaha untuk verifikasi & koreksi stan meter ${widget.nomorIdPelanggan} (tercatat: ${widget.stanTercatat} m³).',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _usulanCtrl,
                keyboardType: TextInputType.number,
                style: TextStyle(color: scheme.onSurface),
                decoration: const InputDecoration(
                  labelText: 'Usulan Stan Benar (opsional)',
                  hintText: 'Contoh: 108',
                  suffixText: 'm³',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _alasanCtrl,
                maxLines: 3,
                style: TextStyle(color: scheme.onSurface),
                decoration: const InputDecoration(
                  labelText: 'Alasan Salah Catat *',
                  hintText: 'Jelaskan angka yang salah dibaca...',
                ),
                validator: (v) {
                  if (v == null || v.trim().length < 5) {
                    return 'Alasan minimal 5 karakter';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.of(context).pop((
                alasan: _alasanCtrl.text.trim(),
                usulan: int.tryParse(_usulanCtrl.text.trim()),
              ));
            }
          },
          child: const Text('Kirim ke Admin'),
        ),
      ],
    );
  }
}

/// Dialog Pengecualian Meter Turun — 100% sesuai Mockup 7 Kiri ("Angka Meter Lebih Kecil")
class _MeterDecreaseExceptionDialog extends StatefulWidget {
  final int stanLalu;
  final int stanKini;

  const _MeterDecreaseExceptionDialog({
    required this.stanLalu,
    required this.stanKini,
  });

  @override
  State<_MeterDecreaseExceptionDialog> createState() => _MeterDecreaseExceptionDialogState();
}

class _MeterDecreaseExceptionDialogState extends State<_MeterDecreaseExceptionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _catatanCtrl = TextEditingController();
  String _selectedTipe = 'pergantian_meter';

  @override
  void dispose() {
    _catatanCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: WaterDialogIconBadge(
                  icon: Icons.warning_amber_rounded,
                  background: M3Theme.warningBg(context),
                  foreground: M3Theme.warningFg(context),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Angka Meter Lebih Kecil',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                'Angka meter baru (${widget.stanKini} m³) lebih kecil dari bulan lalu (${widget.stanLalu} m³). Pemakaian negatif tidak diizinkan secara langsung.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _selectedTipe,
                decoration: const InputDecoration(labelText: 'Pilih Penyebab Pengecualian'),
                items: const [
                  DropdownMenuItem(value: 'pergantian_meter', child: Text('Pergantian Meter Baru')),
                  DropdownMenuItem(value: 'pengecualian', child: Text('Pengecualian / Meter Rusak')),
                ],
                onChanged: (v) => setState(() => _selectedTipe = v ?? 'pergantian_meter'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _catatanCtrl,
                maxLines: 3,
                style: TextStyle(color: scheme.onSurface),
                decoration: const InputDecoration(
                  labelText: 'Catatan Pemeriksaan Lapangan *',
                  hintText: 'Meter lama rusak & diganti unit baru...',
                ),
                validator: (v) => (v == null || v.trim().length < 5)
                    ? 'Catatan lapangan minimal 5 karakter'
                    : null,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  if (_formKey.currentState!.validate()) {
                    Navigator.of(context).pop((
                      tipe: _selectedTipe,
                      catatan: _catatanCtrl.text.trim(),
                    ));
                  }
                },
                child: const Text('Laporkan Pengecualian'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Perbaiki Angka'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
