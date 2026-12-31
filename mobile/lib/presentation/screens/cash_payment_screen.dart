import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/api_client.dart';
import '../../core/services/billing_calculator.dart';
import '../../core/services/pdf_export_helper.dart';
import '../../core/theme/m3_theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/smooth_swipe_tab_pager.dart';
import '../../core/widgets/water_ui_widgets.dart';
import '../../data/models/cater_models.dart';
import '../providers/cater_providers.dart';
import 'midtrans_qris_screen.dart';

/// Layar Pembayaran Tunai, Tunggakan Multi-Bulan, & Riwayat Tagihan Pelanggan (2 Tab):
/// - Tab 0 (Belum Bayar): Ceklis beberapa bulan sekaligus, sticky bottom bar (Lunasi Dipilih,
///   Print Tagihan Thermal 58mm, Kirim WhatsApp, Ekspor PDF), serta tombol Foto & Rincian per bulan.
/// - Tab 1 (Riwayat Bayar): List riwayat pembayaran bulanan (tap -> detail meter sebelum/sesudah,
///   dokumentasi foto meter, WA, Struk 58mm, & Lapor Salah Bayar).
class CashPaymentScreen extends ConsumerStatefulWidget {
  final CustomerItem customer;

  const CashPaymentScreen({super.key, required this.customer});

  @override
  ConsumerState<CashPaymentScreen> createState() => _CashPaymentScreenState();
}

class _CashPaymentScreenState extends ConsumerState<CashPaymentScreen> {
  bool _isLoading = true;
  bool _isPaying = false;
  bool _isExportingPdf = false;
  int _activeTab = 0; // 0 = Belum Bayar, 1 = Riwayat Bayar
  String? _error;
  String? _customerPhone;
  String? _customerJalurName;
  List<CustomerBillItem> _unpaidBills = const [];
  List<CustomerBillItem> _paidBills = const [];
  Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadBills);
  }

  List<CustomerBillItem> get _selectedBills =>
      _unpaidBills.where((b) => _selectedIds.contains(b.tagihanId)).toList();

  int get _selectedTotal =>
      _selectedBills.fold<int>(0, (sum, b) => sum + b.totalTagihan);

  Future<void> _loadBills() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(apiClientProvider)
          .fetchCustomerBills(widget.customer.id);
      final data = Map<String, dynamic>.from(res['data'] as Map);
      final pel =
          Map<String, dynamic>.from((data['pelanggan'] as Map?) ?? const {});
      final unpaid = ((data['tagihan_belum_bayar'] as List?) ?? const [])
          .map((e) =>
              CustomerBillItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final paid = ((data['riwayat_pembayaran'] as List?) ?? const [])
          .map((e) =>
              CustomerBillItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      if (!mounted) return;
      final activePeriode = ref.read(caterDataProvider).periode;
      setState(() {
        _customerPhone = pel['nomor_telepon']?.toString();
        _customerJalurName = pel['nama_jalur']?.toString();
        _unpaidBills = unpaid;
        _paidBills = paid;
        // Default hanya menceklis tagihan yang sesuai dengan periode Cater yang sedang dibuka
        _selectedIds = unpaid
            .where((b) => b.periode == activePeriode)
            .map((b) => b.tagihanId)
            .toSet();
        if (unpaid.isEmpty && paid.isNotEmpty) {
          _activeTab = 1;
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  String _resolveJalurLabel() {
    if (_customerJalurName != null && _customerJalurName!.trim().isNotEmpty) {
      return _customerJalurName!.trim();
    }
    if (widget.customer.namaJalur.trim().isNotEmpty) {
      return widget.customer.namaJalur.trim();
    }
    return 'Kode ${widget.customer.kodeJalur}';
  }

  Uri _buildWaUri(String message) {
    final digits = (_customerPhone ?? '').replaceAll(RegExp(r'\D'), '');
    String? waPhone;
    if (digits.startsWith('0') && digits.length >= 10) {
      waPhone = '62${digits.substring(1)}';
    } else if (digits.startsWith('62') && digits.length >= 11) {
      waPhone = digits;
    }
    return Uri.parse(
      waPhone != null
          ? 'https://wa.me/$waPhone?text=${Uri.encodeComponent(message)}'
          : 'https://wa.me/?text=${Uri.encodeComponent(message)}',
    );
  }

  Future<void> _launchWa(String message) async {
    try {
      await launchUrl(_buildWaUri(message), mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      AppToast.error(context, 'Tidak dapat membuka WhatsApp di perangkat ini.');
    }
  }

  Future<void> _sendWhatsAppReceipt(
      CustomerBillItem bill, String nomorBukti) async {
    final caterName = ref.read(caterAuthProvider).user?.name ?? 'Petugas Cater';
    final msg = [
      '*BUKTI PEMBAYARAN AIR — KP-SPAMS TIRTA TAMA*',
      'Desa Tanjung Makmur',
      '',
      'No. Bukti: $nomorBukti',
      'ID Pelanggan: ${widget.customer.nomorIdPelanggan}',
      'Nama: ${widget.customer.namaLengkap}',
      'Periode: ${BillingCalculator.formatPeriode(bill.periode)}',
      'Meter: ${bill.stanLalu} -> ${bill.stanKini} m³ (${bill.pemakaianM3} m³)',
      'Total Dibayar: *${BillingCalculator.formatRupiah(bill.totalTagihan)}*',
      'Status: *LUNAS* (Pembayaran Tunai via Petugas: $caterName)',
      '',
      'Terima kasih telah membayar tagihan air bersih tepat waktu.',
    ].join('\n');

    await _launchWa(msg);
  }

  Future<void> _sendBatchReceiptWhatsApp(BatchPaymentResult res) async {
    final caterName = ref.read(caterAuthProvider).user?.name ?? 'Petugas Cater';
    final lines = <String>[
      res.jumlahTagihan > 1
          ? '*BUKTI PELUNASAN TAGIHAN AIR (MULTI-BULAN)*'
          : '*BUKTI PEMBAYARAN AIR — KP-SPAMS TIRTA TAMA*',
      '*KP-SPAMS TIRTA TAMA — Desa Tanjung Makmur*',
      '',
      'ID Pelanggan: ${widget.customer.nomorIdPelanggan}',
      'Nama: ${widget.customer.namaLengkap}',
      'Tanggal Bayar: ${BillingCalculator.formatDateTime(res.tanggalBayar)}',
      '',
      'Rincian Periode Lunas (${res.jumlahTagihan} Bulan):',
    ];
    for (final p in res.pembayaran) {
      lines.add(
        '• ${BillingCalculator.formatPeriode(p.periode, includeCode: false, shortMonth: true)} '
        '(${p.pemakaianM3} m³) — *${BillingCalculator.formatRupiah(p.nominalBayar)}* (${p.nomorBukti})',
      );
    }
    lines.addAll([
      '',
      'Total Dibayar: *${BillingCalculator.formatRupiah(res.totalNominal)}*',
      'Status: *LUNAS* (Tunai via Petugas: $caterName)',
      '',
      'Terima kasih telah melunasi tagihan air bersih.',
    ]);

    await _launchWa(lines.join('\n'));
  }

  Future<void> _sendArrearsWhatsApp(List<CustomerBillItem> bills) async {
    if (bills.isEmpty) return;
    final total = bills.fold<int>(0, (s, b) => s + b.totalTagihan);
    final lines = <String>[
      '*PEMBERITAHUAN TAGIHAN TUNGGAKAN AIR*',
      '*KP-SPAMS TIRTA TAMA — Desa Tanjung Makmur*',
      '',
      'ID Pelanggan: ${widget.customer.nomorIdPelanggan}',
      'Nama: ${widget.customer.namaLengkap}',
      'Jalur: ${_resolveJalurLabel()}',
      '',
      'Rincian Tagihan Belum Bayar (${bills.length} Bulan):',
    ];
    for (final b in bills) {
      final tglBaca = b.tanggalBaca != null && b.tanggalBaca!.isNotEmpty
          ? ' (Catat: ${BillingCalculator.formatDateTime(b.tanggalBaca, withTime: false)})'
          : '';
      lines.add(
        '• ${BillingCalculator.formatPeriode(b.periode, includeCode: false, shortMonth: true)}: '
        '${b.stanLalu}→${b.stanKini} m³ (${b.pemakaianM3} m³) = *${BillingCalculator.formatRupiah(b.totalTagihan)}*$tglBaca',
      );
    }
    lines.addAll([
      '',
      'Total Tunggakan: *${BillingCalculator.formatRupiah(total)}*',
      '',
      'Pembayaran dapat dilakukan tunai melalui Petugas Cater, langsung ke Bendahara, atau online (QRIS / Virtual Account) di https://kpspams.belajaridn.com/cek-tagihan?id=${widget.customer.nomorIdPelanggan}',
      'Terima kasih.',
    ]);

    await _launchWa(lines.join('\n'));
  }

  void _printReceipt(CustomerBillItem bill, String statusText) {
    final caterName = ref.read(caterAuthProvider).user?.name ?? 'Cater';
    final text = ref.read(printerServiceProvider).buildReceiptText(
          nomorIdPelanggan: widget.customer.nomorIdPelanggan,
          namaPelanggan: widget.customer.namaLengkap,
          periode: bill.periode,
          stanLalu: bill.stanLalu,
          stanKini: bill.stanKini,
          pemakaianM3: bill.pemakaianM3,
          biayaPemakaian: bill.biayaPemakaian,
          biayaAbodemen: bill.biayaAbodemen,
          totalTagihan: bill.totalTagihan,
          statusTagihan: statusText,
          namaCater: caterName,
        );
    ref.read(printerServiceProvider).printOrSimulate(context, receiptText: text);
  }

  void _printArrearsNotice(List<CustomerBillItem> bills) {
    if (bills.isEmpty) return;
    final caterName = ref.read(caterAuthProvider).user?.name ?? 'Petugas Cater';
    final text = ref.read(printerServiceProvider).buildArrearsNoticeText(
          nomorIdPelanggan: widget.customer.nomorIdPelanggan,
          namaPelanggan: widget.customer.namaLengkap,
          alamat: widget.customer.alamat,
          bills: bills
              .map((b) => (
                    periode: b.periode,
                    stanLalu: b.stanLalu,
                    stanKini: b.stanKini,
                    pemakaianM3: b.pemakaianM3,
                    totalTagihan: b.totalTagihan,
                  ))
              .toList(),
          namaCater: caterName,
        );
    ref.read(printerServiceProvider).printOrSimulate(context, receiptText: text);
  }

  void _printBatchReceipt(BatchPaymentResult res) {
    final caterName = ref.read(caterAuthProvider).user?.name ?? 'Petugas Cater';
    final text = ref.read(printerServiceProvider).buildBatchPaymentReceiptText(
          nomorIdPelanggan: widget.customer.nomorIdPelanggan,
          namaPelanggan: widget.customer.namaLengkap,
          payments: res.pembayaran
              .map((p) => (
                    periode: p.periode,
                    nomorBukti: p.nomorBukti,
                    pemakaianM3: p.pemakaianM3,
                    nominalBayar: p.nominalBayar,
                  ))
              .toList(),
          tanggalBayar: res.tanggalBayar,
          namaCater: caterName,
        );
    ref.read(printerServiceProvider).printOrSimulate(context, receiptText: text);
  }

  Future<void> _exportSelectedPdf(List<CustomerBillItem> bills) async {
    if (bills.isEmpty || _isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      AppToast.info(
        context,
        'Menyiapkan PDF tagihan ${widget.customer.nomorIdPelanggan}...',
      );
      final bytes = await ref.read(apiClientProvider).downloadArrearsPdf(
            pelangganId: widget.customer.id,
            tagihanIds: bills.map((b) => b.tagihanId).toList(),
          );
      await PdfExportHelper.shareOrDownloadPdf(
        bytes: bytes,
        filename: 'tagihan-tunggakan-${widget.customer.nomorIdPelanggan}.pdf',
        title:
            'Tagihan Tunggakan Air — ${widget.customer.nomorIdPelanggan} (${widget.customer.namaLengkap})',
      );
      if (!mounted) return;
      AppToast.success(
        context,
        'PDF tagihan ${widget.customer.nomorIdPelanggan} siap dibagikan.',
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Gagal mengekspor PDF tagihan: $e');
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
    }
  }

  void _openFullScreenPhoto(String url, String title) {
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
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Gagal memuat foto meter.',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 12,
              right: 8,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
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

  Future<void> _openMidtransQrisPayment(List<CustomerBillItem> bills) async {
    if (bills.isEmpty || _isPaying) return;
    final paid = await context.push<bool>(
      '/payment/qris',
      extra: MidtransQrisArgs(
        customer: widget.customer,
        bills: bills,
        customerPhone: _customerPhone,
      ),
    );
    if (paid == true && mounted) {
      await _loadBills();
    }
  }

  Future<void> _submitSelectedBatchPayment() async {
    final bills = _selectedBills;
    if (bills.isEmpty || _isPaying) return;

    final totalNominal = _selectedTotal;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final s = Theme.of(ctx).colorScheme;
        return AlertDialog(
          icon: Center(
            child: WaterDialogIconBadge(
              icon: Icons.payments_rounded,
              background: s.primaryContainer,
              foreground: s.onPrimaryContainer,
            ),
          ),
          title: Text(
            bills.length > 1
                ? 'Lunasi ${bills.length} Bulan Sekaligus?'
                : 'Terima Pembayaran Tunai?',
          ),
          content: Text(
            'Pelanggan ${widget.customer.nomorIdPelanggan} (${widget.customer.namaLengkap}) akan dilunasi sebanyak ${bills.length} tagihan dengan total ${BillingCalculator.formatRupiah(totalNominal)}.\n\nPembayaran tunai langsung terkunci sebagai kas diterima petugas hingga disetor ke Bendahara.',
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Terima Tunai'),
            ),
          ],
        );
      },
    );

    if (confirm != true || !mounted) return;

    setState(() => _isPaying = true);
    try {
      final batchId = const Uuid().v4();
      final res = await ref.read(apiClientProvider).submitBatchCashPayment(
            clientBatchId: batchId,
            tagihanIds: bills.map((b) => b.tagihanId).toList(),
          );
      final parsed = BatchPaymentResult.fromJson(
        Map<String, dynamic>.from(res['data'] as Map),
      );

      final currentPeriode = ref.read(caterDataProvider).periode;
      ref
          .read(caterDataProvider.notifier)
          .pullFromServer(periode: currentPeriode);
      ref.read(caterSetoranProvider.notifier).refresh(periode: currentPeriode);
      ref.read(caterArrearsProvider.notifier).refresh();

      await _loadBills();
      if (!mounted) return;
      setState(() => _isPaying = false);

      final action = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final scheme = Theme.of(ctx).colorScheme;
          return Dialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WaterDialogIconBadge(
                    icon: Icons.check_circle_outline_rounded,
                    background: scheme.tertiaryContainer,
                    foreground: scheme.tertiary,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    parsed.jumlahTagihan > 1
                        ? '${parsed.jumlahTagihan} Tagihan Lunas Disimpan'
                        : 'Pembayaran Berhasil Disimpan',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${widget.customer.nomorIdPelanggan} • ${widget.customer.namaLengkap}',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    BillingCalculator.formatRupiah(parsed.totalNominal),
                    style: M3Theme.monoStyle(context,
                        fontSize: 26, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: M3Theme.warningBg(ctx),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_rounded,
                            size: 14, color: M3Theme.warningFg(ctx)),
                        const SizedBox(width: 6),
                        Text(
                          'Terkunci • Belum Disetor ke Bendahara',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: M3Theme.warningFg(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (parsed.pembayaran.length == 1)
                    Text(
                      'Tersinkron ke Server • No. ${parsed.pembayaran.first.nomorBukti}',
                      style: M3Theme.monoStyle(
                        ctx,
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  else
                    Text(
                      '${parsed.jumlahTagihan} bukti lunas tersinkron ke Server',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 3),
                  Text(
                    'Dibayar: ${BillingCalculator.formatDateTime(parsed.tanggalBayar)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('whatsapp'),
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('Kirim Bukti Lunas ke WhatsApp'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('print'),
                    icon: const Icon(Icons.print_rounded, size: 18),
                    label: const Text('Cetak Struk Thermal 58mm'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop('next'),
                    child: const Text('Lanjut Pelanggan Berikutnya'),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (!mounted) return;
      if (action == 'whatsapp') {
        await _sendBatchReceiptWhatsApp(parsed);
      } else if (action == 'print') {
        _printBatchReceipt(parsed);
      } else if (action == 'next') {
        ref.read(caterHomeTabProvider.notifier).state = 1;
        context.go('/home');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      AppToast.error(context, e.message);
      if (e.statusCode == 409) {
        _loadBills();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      AppToast.error(context, 'Gagal mencatat pembayaran: $e');
    }
  }

  Future<void> _payBill(CustomerBillItem bill) async {
    setState(() => _isPaying = true);
    try {
      final submissionId = const Uuid().v4();
      final res = await ref.read(apiClientProvider).submitCashPayment(
            clientSubmissionId: submissionId,
            tagihanId: bill.tagihanId,
          );
      final payData = Map<String, dynamic>.from(
          (res['data']['pembayaran'] as Map?) ?? const {});
      final nomorBukti =
          (payData['nomor_bukti'] ?? bill.nomorTagihan).toString();
      final tanggalBayar =
          payData['tanggal_bayar']?.toString() ?? DateTime.now().toIso8601String();

      final currentPeriode = ref.read(caterDataProvider).periode;
      ref
          .read(caterDataProvider.notifier)
          .pullFromServer(periode: currentPeriode);
      ref.read(caterSetoranProvider.notifier).refresh(periode: currentPeriode);
      ref.read(caterArrearsProvider.notifier).refresh();

      await _loadBills();
      if (!mounted) return;
      setState(() => _isPaying = false);

      final action = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final scheme = Theme.of(ctx).colorScheme;
          return Dialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WaterDialogIconBadge(
                    icon: Icons.check_circle_outline_rounded,
                    background: scheme.tertiaryContainer,
                    foreground: scheme.tertiary,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Pembayaran Berhasil Disimpan',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${widget.customer.nomorIdPelanggan} • ${widget.customer.namaLengkap}',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    BillingCalculator.formatRupiah(bill.totalTagihan),
                    style: M3Theme.monoStyle(context,
                        fontSize: 26, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: M3Theme.warningBg(ctx),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_rounded,
                            size: 14, color: M3Theme.warningFg(ctx)),
                        const SizedBox(width: 6),
                        Text(
                          'Terkunci • Belum Disetor ke Bendahara',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: M3Theme.warningFg(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tersinkron ke Server • No. $nomorBukti',
                    style: M3Theme.monoStyle(ctx,
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                        color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Dibayar: ${BillingCalculator.formatDateTime(tanggalBayar)}',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('whatsapp'),
                    icon: const Icon(Icons.chat_rounded, size: 18),
                    label: const Text('Kirim Bukti ke WhatsApp'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(ctx).pop('print'),
                    icon: const Icon(Icons.print_rounded, size: 18),
                    label: const Text('Cetak Struk Thermal 58mm'),
                  ),
                  const SizedBox(height: 4),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop('next'),
                    child: const Text('Lanjut Pelanggan Berikutnya'),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (!mounted) return;
      if (action == 'whatsapp') {
        await _sendWhatsAppReceipt(bill, nomorBukti);
      } else if (action == 'print') {
        _printReceipt(bill, 'LUNAS (TUNAI)');
      } else if (action == 'next') {
        ref.read(caterHomeTabProvider.notifier).state = 1;
        context.go('/home');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      AppToast.error(context, e.message);
      if (e.statusCode == 409) {
        _loadBills();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPaying = false);
      AppToast.error(context, 'Gagal mencatat pembayaran: $e');
    }
  }

  Future<void> _reportPaymentError(BillPaymentInfo pay) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ReportPaymentErrorDialog(
        nomorBukti: pay.nomorBukti,
        nominal: pay.nominalBayar,
      ),
    );
    if (reason == null || !mounted) return;

    try {
      await ref.read(apiClientProvider).reportPaymentError(
            pembayaranId: pay.id,
            alasanKoreksi: reason,
          );
      if (!mounted) return;
      AppToast.success(
          context, 'Laporan salah input bayar berhasil dikirim ke Bendahara.');
      await _loadBills();
      ref
          .read(caterSetoranProvider.notifier)
          .refresh(periode: ref.read(caterDataProvider).periode);
      ref.read(caterArrearsProvider.notifier).refresh();
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, 'Gagal mengirim laporan: $e');
    }
  }

  /// Bottom Sheet Detail Tagihan Belum Bayar (Foto Meter + Rincian + Bayar 1 Bulan)
  void _showUnpaidBillDetailSheet(CustomerBillItem bill) {
    final resolvedPhoto =
        ref.read(apiClientProvider).resolveMediaUrl(bill.photoUrl);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WaterModalSheetHeader(
                  icon: Icons.receipt_outlined,
                  title:
                      'Tagihan ${BillingCalculator.formatPeriode(bill.periode, includeCode: false)}',
                  subtitle: bill.nomorTagihan,
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Belum Bayar',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: scheme.onErrorContainer),
                    ),
                  ),
                ),

                _buildMeterPhotoPreview(
                    ctx, resolvedPhoto, 'Foto Meter • ${bill.periode}'),
                const SizedBox(height: 12),

                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      _row(ctx, 'Meter Sebelum', '${bill.stanLalu} m³'),
                      _row(ctx, 'Meter Sesudah', '${bill.stanKini} m³'),
                      _row(ctx, 'Volume Pemakaian', '${bill.pemakaianM3} m³'),
                      _row(ctx, 'Tanggal Dicatat',
                          BillingCalculator.formatDateTime(bill.tanggalBaca)),
                      _row(ctx, 'Biaya Pemakaian',
                          BillingCalculator.formatRupiah(bill.biayaPemakaian)),
                      _row(ctx, 'Biaya Abodemen',
                          BillingCalculator.formatRupiah(bill.biayaAbodemen)),
                      const Divider(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Total Tagihan',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                            BillingCalculator.formatRupiah(bill.totalTagihan),
                            style: M3Theme.monoStyle(ctx,
                                fontSize: 18, color: scheme.primary),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: M3Theme.warningBg(ctx),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_outline_rounded,
                          size: 17, color: M3Theme.warningFg(ctx)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Setelah disimpan, pembayaran tunai terkunci sebagai kas diterima petugas hingga disetor ke Bendahara.',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: M3Theme.warningFg(ctx)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _isPaying
                            ? null
                            : () {
                                Navigator.of(ctx).pop();
                                _payBill(bill);
                              },
                        icon: const Icon(Icons.payments_rounded, size: 18),
                        label: const Text('Tunai'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: _isPaying
                            ? null
                            : () {
                                Navigator.of(ctx).pop();
                                _openMidtransQrisPayment([bill]);
                              },
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                        label: const Text('Cashless'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Bottom Sheet Detail Riwayat Pembayaran (Meter Sebelum & Sesudah + Dokumentasi Foto + WA + Struk + Lapor Salah Bayar)
  void _showPaidBillDetailSheet(CustomerBillItem bill) {
    final pay = bill.pembayaran;
    final isPendingDeposit = pay?.statusDana == 'diterima_petugas';
    final resolvedPhoto =
        ref.read(apiClientProvider).resolveMediaUrl(bill.photoUrl);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WaterModalSheetHeader(
                  icon: Icons.verified_outlined,
                  iconBg: isPendingDeposit
                      ? M3Theme.warningBg(ctx)
                      : scheme.tertiaryContainer,
                  iconColor: isPendingDeposit
                      ? M3Theme.warningFg(ctx)
                      : scheme.onTertiaryContainer,
                  title:
                      'Riwayat • ${BillingCalculator.formatPeriode(bill.periode, includeCode: false)}',
                  subtitle: 'No. Bukti: ${pay?.nomorBukti ?? bill.nomorTagihan}',
                  trailing: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: isPendingDeposit
                          ? M3Theme.warningBg(ctx)
                          : scheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isPendingDeposit ? 'Di Cater' : 'Lunas',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: isPendingDeposit
                            ? M3Theme.warningFg(ctx)
                            : scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ),

                _buildMeterPhotoPreview(
                    ctx, resolvedPhoto, 'Dokumentasi Meter • ${bill.periode}'),
                const SizedBox(height: 12),

                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      _row(ctx, 'Meter Sebelum', '${bill.stanLalu} m³'),
                      _row(ctx, 'Meter Sesudah', '${bill.stanKini} m³'),
                      _row(ctx, 'Volume Pemakaian', '${bill.pemakaianM3} m³'),
                      _row(ctx, 'Tanggal Dicatat',
                          BillingCalculator.formatDateTime(bill.tanggalBaca)),
                      _row(ctx, 'Tanggal Dibayar',
                          BillingCalculator.formatDateTime(pay?.tanggalBayar)),
                      _row(ctx, 'Biaya Pemakaian',
                          BillingCalculator.formatRupiah(bill.biayaPemakaian)),
                      _row(ctx, 'Biaya Abodemen',
                          BillingCalculator.formatRupiah(bill.biayaAbodemen)),
                      _row(
                        ctx,
                        'Kanal Bayar',
                        switch (pay?.kanalBayar) {
                          'midtrans' => 'Cashless',
                          'tunai_cater' => 'Cash (Petugas Cater)',
                          'tunai_bendahara' => 'Cash (Kantor Bendahara)',
                          _ => '-',
                        },
                      ),
                      const Divider(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Total Dibayar',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                            BillingCalculator.formatRupiah(bill.totalTagihan),
                            style: M3Theme.monoStyle(ctx,
                                fontSize: 18, color: scheme.tertiary),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                if (pay?.laporanSalahBayar != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: M3Theme.warningBg(ctx),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Laporan pembatalan (${pay!.laporanSalahBayar!.status.toUpperCase()}): ${pay.laporanSalahBayar!.alasanKoreksi}',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: M3Theme.warningFg(ctx)),
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _sendWhatsAppReceipt(
                              bill, pay?.nomorBukti ?? bill.nomorTagihan);
                        },
                        icon: const Icon(Icons.chat_rounded, size: 17),
                        label: const Text('WhatsApp'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _printReceipt(
                              bill, isPendingDeposit ? 'LUNAS (TUNAI)' : 'LUNAS');
                        },
                        icon: const Icon(Icons.print_outlined, size: 17),
                        label: const Text('Struk 58mm'),
                      ),
                    ),
                  ],
                ),
                if (isPendingDeposit &&
                    pay != null &&
                    pay.laporanSalahBayar == null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.error,
                      side: BorderSide(
                          color: scheme.error.withValues(alpha: 0.45)),
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _reportPaymentError(pay);
                    },
                    icon: const Icon(Icons.flag_outlined, size: 17),
                    label:
                        const Text('Laporkan Salah Input Bayar ke Bendahara'),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMeterPhotoPreview(
      BuildContext ctx, String? photoUrl, String title) {
    final scheme = Theme.of(ctx).colorScheme;
    if (photoUrl == null) {
      return Container(
        height: 92,
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.image_not_supported_outlined,
                size: 22, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Text(
              'Dokumentasi foto meter belum tersedia',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    return GestureDetector(
      onTap: () => _openFullScreenPhoto(photoUrl, title),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          photoUrl,
          height: 175,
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
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.zoom_in_rounded,
                            size: 14, color: Colors.white),
                        SizedBox(width: 4),
                        Text('Perbesar Foto',
                            style: TextStyle(
                                fontSize: 11,
                                color: Colors.white,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : Container(
                  height: 175,
                  color: scheme.surfaceContainer,
                  child:
                      const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                ),
          errorBuilder: (_, _, _) => Container(
            height: 105,
            width: double.infinity,
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            alignment: Alignment.center,
            child: Text('Foto meter tidak dapat dimuat',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          ),
        ),
      ),
    );
  }

  Widget? _buildStickyArrearsActionBar(BuildContext context) {
    if (_isLoading ||
        _error != null ||
        _activeTab != 0 ||
        _unpaidBills.isEmpty) {
      return null;
    }

    final scheme = Theme.of(context).colorScheme;
    final selected = _selectedBills;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Dipilih (${selected.length} Bln)',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          BillingCalculator.formatRupiah(_selectedTotal),
                          style: M3Theme.monoStyle(
                            context,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Tooltip(
                    message: 'Print Tagihan Thermal 58mm',
                    child: OutlinedButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => _printArrearsNotice(selected),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 40),
                        padding: EdgeInsets.zero,
                      ),
                      child: const Icon(Icons.print_outlined, size: 19),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Kirim Pesan WhatsApp',
                    child: OutlinedButton(
                      onPressed: selected.isEmpty
                          ? null
                          : () => _sendArrearsWhatsApp(selected),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 40),
                        padding: EdgeInsets.zero,
                      ),
                      child: Icon(Icons.chat_rounded,
                          size: 19, color: scheme.tertiary),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: 'Ekspor PDF Tagihan',
                    child: OutlinedButton(
                      onPressed: selected.isEmpty || _isExportingPdf
                          ? null
                          : () => _exportSelectedPdf(selected),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(40, 40),
                        padding: EdgeInsets.zero,
                      ),
                      child: _isExportingPdf
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.picture_as_pdf_outlined,
                              size: 19, color: scheme.error),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: selected.isEmpty || _isPaying
                          ? null
                          : _submitSelectedBatchPayment,
                      icon: _isPaying
                          ? SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onSecondaryContainer,
                              ),
                            )
                          : const Icon(Icons.payments_rounded, size: 18),
                      label: Text(_isPaying ? 'Menyimpan...' : 'Tunai'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: selected.isEmpty || _isPaying
                          ? null
                          : () => _openMidtransQrisPayment(selected),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 19),
                      label: const Text('Bayar Cashless'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalTunggakan =
        _unpaidBills.fold<int>(0, (s, b) => s + b.totalTagihan);
    final allSelected =
        _unpaidBills.isNotEmpty && _selectedIds.length == _unpaidBills.length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Pembayaran & Riwayat', style: TextStyle(color: Colors.white)),
            Text(
              '${widget.customer.nomorIdPelanggan} • ${widget.customer.namaLengkap}',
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
            onPressed: _isLoading ? null : _loadBills,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      bottomNavigationBar: _buildStickyArrearsActionBar(context),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        child: _isLoading
            ? const Center(
                key: ValueKey('pay_loading'),
                child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    key: const ValueKey('pay_error'),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.wifi_off_rounded,
                              size: 42, color: scheme.error),
                          const SizedBox(height: 10),
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 14),
                          FilledButton(
                              onPressed: _loadBills,
                              child: const Text('Coba Lagi')),
                        ],
                      ),
                    ),
                  )
                : Column(
                    key: const ValueKey('pay_content'),
                    children: [
                      // Sky Horizon Header Ringkas (Alamat, Jalur, & Total Tunggakan tanpa mengulang ID/Nama dari AppBar)
                      SkyHorizonHeader(
                        roundedBottom: true,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _resolveJalurLabel(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    widget.customer.alamat,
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
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 6),
                              decoration: BoxDecoration(
                                color: totalTunggakan > 0
                                    ? const Color(0xFF7F1D1D).withValues(alpha: 0.58)
                                    : const Color(0xFF064E3B).withValues(alpha: 0.58),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.28),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    totalTunggakan > 0
                                        ? '${_unpaidBills.length} Bln Belum Bayar'
                                        : 'Status Tagihan',
                                    style: TextStyle(
                                      fontSize: 9.8,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white.withValues(alpha: 0.86),
                                    ),
                                  ),
                                  Text(
                                    totalTunggakan > 0
                                        ? BillingCalculator.formatRupiah(totalTunggakan)
                                        : 'Lunas',
                                    style: M3Theme.monoStyle(
                                      context,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: totalTunggakan > 0
                                          ? const Color(0xFFFEE2E2)
                                          : const Color(0xFFA7F3D0),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // 2 Tab Smooth Swipe Kiri <-> Kanan: Belum Bayar | Riwayat Bayar
                      Expanded(
                        child: SmoothSwipeTabPager(
                          selectedIndex: _activeTab,
                          leftLabel: 'Belum Bayar (${_unpaidBills.length})',
                          rightLabel: 'Riwayat Bayar (${_paidBills.length})',
                          onIndexChanged: (idx) {
                            if (_activeTab != idx) {
                              setState(() => _activeTab = idx);
                            }
                          },
                          leftPage: RefreshIndicator(
                            onRefresh: _loadBills,
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                              children: [
                                if (_unpaidBills.isEmpty)
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(22),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(Icons.check_circle_rounded,
                                              color: scheme.tertiary),
                                          const SizedBox(width: 8),
                                          const Text(
                                            'Tidak ada tunggakan belum bayar.',
                                            style: TextStyle(
                                                fontWeight: FontWeight.w600),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                else ...[
                                  // Header Pilih Semua / Hapus Pilihan
                                  Padding(
                                    padding:
                                        const EdgeInsets.fromLTRB(2, 0, 2, 6),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${_selectedIds.length} dari ${_unpaidBills.length} bulan dipilih',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: scheme.onSurface,
                                          ),
                                        ),
                                        TextButton(
                                          style: TextButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 4),
                                          ),
                                          onPressed: () {
                                            setState(() {
                                              if (allSelected) {
                                                _selectedIds = {};
                                              } else {
                                                _selectedIds = _unpaidBills
                                                    .map((b) => b.tagihanId)
                                                    .toSet();
                                              }
                                            });
                                          },
                                          child: Text(allSelected
                                              ? 'Hapus Pilihan'
                                              : 'Pilih Semua'),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // Kartu Ceklis Multi-Bulan + Tombol Foto & Rincian
                                  ..._unpaidBills.map((bill) {
                                    final checked =
                                        _selectedIds.contains(bill.tagihanId);
                                    return Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 8),
                                      child: Material(
                                        color: checked
                                            ? scheme.primaryContainer
                                                .withValues(alpha: 0.42)
                                            : scheme.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(14),
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          onTap: () {
                                            setState(() {
                                              if (checked) {
                                                _selectedIds
                                                    .remove(bill.tagihanId);
                                              } else {
                                                _selectedIds
                                                    .add(bill.tagihanId);
                                              }
                                            });
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.fromLTRB(
                                                6, 10, 12, 10),
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: Border.all(
                                                color: checked
                                                    ? scheme.primary
                                                    : scheme.outlineVariant,
                                                width: checked ? 1.4 : 1,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                Checkbox(
                                                  value: checked,
                                                  onChanged: (val) {
                                                    setState(() {
                                                      if (val == true) {
                                                        _selectedIds.add(
                                                            bill.tagihanId);
                                                      } else {
                                                        _selectedIds.remove(
                                                            bill.tagihanId);
                                                      }
                                                    });
                                                  },
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        BillingCalculator
                                                            .formatPeriode(
                                                          bill.periode,
                                                          includeCode: false,
                                                        ),
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 13.5,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        '${bill.stanLalu} → ${bill.stanKini} m³ (${bill.pemakaianM3} m³)',
                                                        style:
                                                            M3Theme.monoStyle(
                                                          context,
                                                          fontSize: 11.5,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                          color: scheme
                                                              .onSurfaceVariant,
                                                        ),
                                                      ),
                                                      if (bill.tanggalBaca !=
                                                              null &&
                                                          bill.tanggalBaca!
                                                              .isNotEmpty)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets
                                                                  .only(top: 2),
                                                          child: Text(
                                                            'Dicatat: ${BillingCalculator.formatDateTime(bill.tanggalBaca)}',
                                                            style: TextStyle(
                                                              fontSize: 10.8,
                                                              color: scheme
                                                                  .onSurfaceVariant,
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.end,
                                                  children: [
                                                    Text(
                                                      BillingCalculator
                                                          .formatRupiah(
                                                              bill.totalTagihan),
                                                      style: M3Theme.monoStyle(
                                                        context,
                                                        fontSize: 13.5,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: scheme.error,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 4),
                                                    InkWell(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              8),
                                                      onTap: () =>
                                                          _showUnpaidBillDetailSheet(
                                                              bill),
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .symmetric(
                                                          horizontal: 6,
                                                          vertical: 2,
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              bill.photoUrl !=
                                                                      null
                                                                  ? Icons
                                                                      .photo_camera_outlined
                                                                  : Icons
                                                                      .receipt_long_outlined,
                                                              size: 13,
                                                              color:
                                                                  scheme.primary,
                                                            ),
                                                            const SizedBox(
                                                                width: 3),
                                                            Text(
                                                              'Rincian',
                                                              style: TextStyle(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: scheme
                                                                    .primary,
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
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              ],
                            ),
                          ),
                          rightPage: RefreshIndicator(
                            onRefresh: _loadBills,
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 32),
                              children: [
                                if (_paidBills.isEmpty)
                                  Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(22),
                                      child: Text(
                                        'Belum ada riwayat pembayaran untuk pelanggan ini.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: scheme.onSurfaceVariant),
                                      ),
                                    ),
                                  )
                                else
                                  ..._paidBills.map((bill) {
                                    final pay = bill.pembayaran;
                                    final isPendingDeposit =
                                        pay?.statusDana == 'diterima_petugas';
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Card(
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          onTap: () =>
                                              _showPaidBillDetailSheet(bill),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 14, vertical: 12),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Text(
                                                            BillingCalculator
                                                                .formatPeriode(
                                                              bill.periode,
                                                              includeCode:
                                                                  false,
                                                            ),
                                                            style:
                                                                const TextStyle(
                                                              fontSize: 13.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                              width: 8),
                                                          Container(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                              horizontal: 7,
                                                              vertical: 2,
                                                            ),
                                                            decoration:
                                                                BoxDecoration(
                                                              color: isPendingDeposit
                                                                  ? M3Theme
                                                                      .warningBg(
                                                                          context)
                                                                  : scheme
                                                                      .tertiaryContainer,
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          999),
                                                            ),
                                                            child: Text(
                                                              isPendingDeposit
                                                                  ? 'Di Cater'
                                                                  : 'Lunas',
                                                              style: TextStyle(
                                                                fontSize: 10,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: isPendingDeposit
                                                                    ? M3Theme
                                                                        .warningFg(
                                                                            context)
                                                                    : scheme
                                                                        .onTertiaryContainer,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Row(
                                                        children: [
                                                          Text(
                                                            '${bill.stanLalu} → ${bill.stanKini} m³ (${bill.pemakaianM3} m³)',
                                                            style: M3Theme
                                                                .monoStyle(
                                                              context,
                                                              fontSize: 11.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color: scheme
                                                                  .onSurfaceVariant,
                                                            ),
                                                          ),
                                                          if (bill.photoUrl !=
                                                              null) ...[
                                                            const SizedBox(
                                                                width: 6),
                                                            Icon(
                                                              Icons
                                                                  .photo_camera_outlined,
                                                              size: 13,
                                                              color:
                                                                  scheme.primary,
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        'Catat: ${BillingCalculator.formatDateTime(bill.tanggalBaca, withTime: false)} • Bayar: ${BillingCalculator.formatDateTime(pay?.tanggalBayar)}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 10.8,
                                                          color: scheme
                                                              .onSurfaceVariant,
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
                                                      BillingCalculator
                                                          .formatRupiah(bill
                                                              .totalTagihan),
                                                      style: M3Theme.monoStyle(
                                                        context,
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        color: scheme.tertiary,
                                                      ),
                                                    ),
                                                    Text(
                                                      'Foto & Rincian →',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        color: scheme.primary,
                                                        fontWeight:
                                                            FontWeight.w600,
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
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  Widget _row(BuildContext context, String label, String val) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
          Text(val,
              style: M3Theme.monoStyle(context,
                  fontSize: 12.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _ReportPaymentErrorDialog extends StatefulWidget {
  final String nomorBukti;
  final int nominal;

  const _ReportPaymentErrorDialog(
      {required this.nomorBukti, required this.nominal});

  @override
  State<_ReportPaymentErrorDialog> createState() =>
      _ReportPaymentErrorDialogState();
}

class _ReportPaymentErrorDialogState extends State<_ReportPaymentErrorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _alasanCtrl = TextEditingController();

  @override
  void dispose() {
    _alasanCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.flag_rounded, color: scheme.error),
      title: const Text('Laporkan Salah Input Bayar'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Permohonan pembatalan untuk bukti ${widget.nomorBukti} (${BillingCalculator.formatRupiah(widget.nominal)}) akan dikirim ke Bendahara.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _alasanCtrl,
              maxLines: 3,
              style: TextStyle(color: scheme.onSurface),
              decoration: const InputDecoration(
                labelText: 'Alasan Pembatalan *',
                hintText: 'Contoh: Salah pilih nama pelanggan yang membayar...',
              ),
              validator: (v) => (v == null || v.trim().length < 5)
                  ? 'Alasan minimal 5 karakter'
                  : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal')),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.of(context).pop(_alasanCtrl.text.trim());
            }
          },
          child: const Text('Kirim ke Bendahara'),
        ),
      ],
    );
  }
}
