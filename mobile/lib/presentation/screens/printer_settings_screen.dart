import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import '../../core/theme/m3_theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/water_ui_widgets.dart';
import '../providers/cater_providers.dart';

/// Laman Penuh Pengaturan & Koneksi Printer Bluetooth Thermal 58mm.
/// Mendukung permintaan izin Bluetooth Android 12+, daftar perangkat paired,
/// koneksi nyata, penyimpanan printer default (auto-reconnect), cetak uji,
/// serta pencetakan langsung struk tertunda bila dibuka dari tombol Cetak.
class PrinterSettingsScreen extends ConsumerStatefulWidget {
  final String? pendingReceiptText;

  const PrinterSettingsScreen({super.key, this.pendingReceiptText});

  @override
  ConsumerState<PrinterSettingsScreen> createState() =>
      _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends ConsumerState<PrinterSettingsScreen> {
  bool _isLoading = true;
  bool _hasPermission = false;
  bool _btEnabled = false;
  bool _isConnected = false;
  String? _connectingMac;
  bool _isPrinting = false;
  List<BluetoothInfo> _pairedDevices = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(_refreshStatus);
  }

  Future<void> _refreshStatus({bool requestPermIfNeeded = false}) async {
    setState(() => _isLoading = true);
    final printer = ref.read(printerServiceProvider);

    if (kIsWeb) {
      if (!mounted) return;
      setState(() {
        _hasPermission = false;
        _btEnabled = false;
        _isConnected = false;
        _pairedDevices = const [];
        _isLoading = false;
      });
      return;
    }

    var perm = await printer.hasBluetoothPermission();
    if (!perm && requestPermIfNeeded) {
      perm = await printer.requestBluetoothPermission();
    }

    final enabled = await printer.isBluetoothAvailable();
    final connected = perm && enabled ? await printer.isConnected() : false;
    final paired =
        perm && enabled ? await printer.getPairedPrinters() : <BluetoothInfo>[];

    if (!mounted) return;
    setState(() {
      _hasPermission = perm;
      _btEnabled = enabled;
      _isConnected = connected;
      _pairedDevices = paired;
      _isLoading = false;
    });
  }

  Future<void> _connectToDevice(BluetoothInfo device) async {
    if (_connectingMac != null) return;
    setState(() => _connectingMac = device.macAdress);

    final printer = ref.read(printerServiceProvider);
    final res = await printer.connectPrinter(
      name: device.name,
      mac: device.macAdress,
    );

    if (!mounted) return;
    setState(() => _connectingMac = null);

    if (res.ok) {
      AppToast.success(context, 'Tersambung ke printer "${device.name}".');
      await _refreshStatus();

      // Jika layar ini dibuka karena user baru saja menekan tombol Cetak Struk, langsung cetak!
      if (widget.pendingReceiptText != null &&
          widget.pendingReceiptText!.isNotEmpty &&
          mounted) {
        await _printReceipt(widget.pendingReceiptText!, label: 'Struk');
      }
    } else {
      AppToast.error(
        context,
        res.error ?? 'Gagal menyambungkan ke "${device.name}".',
      );
    }
  }

  Future<void> _disconnect() async {
    final printer = ref.read(printerServiceProvider);
    await printer.disconnectPrinter();
    if (!mounted) return;
    AppToast.info(context, 'Koneksi printer Bluetooth diputuskan.');
    await _refreshStatus();
  }

  Future<void> _printReceipt(String text, {String label = 'Uji Struk'}) async {
    if (_isPrinting) return;
    setState(() => _isPrinting = true);

    final printer = ref.read(printerServiceProvider);
    final res = await printer.printRawReceipt(text);

    if (!mounted) return;
    setState(() => _isPrinting = false);

    if (res.ok) {
      AppToast.success(
        context,
        '$label berhasil dicetak ke ${res.printerName ?? "Printer Thermal"}.',
      );
      await _refreshStatus();
    } else {
      AppToast.error(
        context,
        res.error ?? 'Gagal mencetak ke printer Bluetooth.',
      );
    }
  }

  Future<void> _printTestSample() async {
    final printer = ref.read(printerServiceProvider);
    final data = ref.read(caterDataProvider);
    final user = ref.read(caterAuthProvider).user;

    final sample = printer.buildReceiptText(
      nomorIdPelanggan: '010001',
      namaPelanggan: 'Uji Cetak Thermal',
      periode: data.periode,
      stanLalu: 100,
      stanKini: 112,
      pemakaianM3: 12,
      biayaPemakaian: 30000,
      biayaAbodemen: 5000,
      totalTagihan: 35000,
      statusTagihan: 'UJI CETAK 58MM',
      namaCater: user?.name ?? 'Petugas Cater',
    );
    await _printReceipt(sample, label: 'Uji Struk 58mm');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final printer = ref.watch(printerServiceProvider);
    final savedName = printer.savedPrinterName;
    final savedMac = printer.savedPrinterMac;
    final hasPendingReceipt =
        widget.pendingReceiptText != null && widget.pendingReceiptText!.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Printer Bluetooth Thermal', style: TextStyle(color: Colors.white)),
            Text(
              'Kertas 58mm • ESC/POS Bluetooth',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.84),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Muat Ulang Daftar Perangkat',
            onPressed: _isLoading ? null : () => _refreshStatus(),
            icon: _isLoading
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
          if (!kIsWeb)
            SkyHorizonHeader(
              roundedBottom: true,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        child: Icon(
                          _isConnected
                              ? Icons.bluetooth_connected_rounded
                              : Icons.print_outlined,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _isConnected
                                  ? (savedName ?? 'Printer Tersambung')
                                  : (savedName != null
                                      ? 'Tersimpan: $savedName'
                                      : 'Belum Ada Printer Tersambung'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              savedMac != null
                                  ? 'MAC: $savedMac'
                                  : 'Pilih perangkat printer di daftar bawah',
                              style: M3Theme.monoStyle(
                                context,
                                fontSize: 11.2,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.84),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _isConnected
                              ? const Color(0xFF064E3B).withValues(alpha: 0.56)
                              : const Color(0xFF78350F).withValues(alpha: 0.56),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                        child: Text(
                          _isConnected ? 'Tersambung' : 'Terputus',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: _isConnected
                                ? const Color(0xFFA7F3D0)
                                : const Color(0xFFFDE68A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _statusChip(
                        context,
                        icon: _btEnabled
                            ? Icons.bluetooth_rounded
                            : Icons.bluetooth_disabled_rounded,
                        label: _btEnabled ? 'Bluetooth Aktif' : 'Bluetooth Mati',
                        ok: _btEnabled,
                      ),
                      _statusChip(
                        context,
                        icon: _hasPermission
                            ? Icons.verified_user_outlined
                            : Icons.gpp_maybe_outlined,
                        label: _hasPermission
                            ? 'Izin Bluetooth OK'
                            : 'Perlu Izin Bluetooth',
                        ok: _hasPermission,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!_hasPermission)
                    FilledButton.icon(
                      onPressed: () =>
                          _refreshStatus(requestPermIfNeeded: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: M3Theme.skyDeep,
                      ),
                      icon: const Icon(Icons.security_rounded, size: 18),
                      label: const Text('Izinkan Akses Bluetooth'),
                    )
                  else if (!_btEnabled)
                    FilledButton.icon(
                      onPressed: () async {
                        await printer.openBluetoothSettings();
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: M3Theme.skyDeep,
                      ),
                      icon: const Icon(Icons.settings_bluetooth_rounded,
                          size: 18),
                      label: const Text('Aktifkan Bluetooth di Pengaturan'),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _isPrinting
                                ? null
                                : () {
                                    if (hasPendingReceipt) {
                                      _printReceipt(
                                        widget.pendingReceiptText!,
                                        label: 'Struk',
                                      );
                                    } else {
                                      _printTestSample();
                                    }
                                  },
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: M3Theme.skyDeep,
                            ),
                            icon: _isPrinting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: M3Theme.skyDeep,
                                    ),
                                  )
                                : const Icon(Icons.print_rounded, size: 18),
                            label: Text(
                              _isPrinting
                                  ? 'Mencetak...'
                                  : (hasPendingReceipt
                                      ? 'Cetak Struk Sekarang'
                                      : 'Cetak Uji Struk 58mm'),
                            ),
                          ),
                        ),
                        if (_isConnected) ...[
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: _disconnect,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: const Text('Putuskan'),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),

          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _refreshStatus(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                children: [
                  if (kIsWeb)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: scheme.primary),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'Koneksi printer Bluetooth Thermal hanya berjalan pada aplikasi Android (.apk). Pada pratinjau browser web, cetak struk menggunakan mode pratinjau.',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    // Panduan Pairing + Tombol Pengaturan Bluetooth HP
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Perangkat Bluetooth Terpasangkan',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await printer.openBluetoothSettings();
                    },
                    icon: const Icon(Icons.settings_bluetooth_rounded, size: 16),
                    label: const Text('Pairing Baru', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_pairedDevices.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 26,
                    ),
                    child: Column(
                      children: [
                        WaterDialogIconBadge(
                          icon: Icons.bluetooth_searching_rounded,
                          background: scheme.primaryContainer,
                          foreground: scheme.onPrimaryContainer,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Belum Ada Perangkat Terpasangkan',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Nyalakan printer thermal Bluetooth Anda, pasangkan (pair) lewat Pengaturan Bluetooth HP (PIN standar: 0000 atau 1234), lalu tarik layar ini ke bawah untuk menyegarkan.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await printer.openBluetoothSettings();
                          },
                          icon: const Icon(Icons.settings_bluetooth_rounded,
                              size: 18),
                          label: const Text('Buka Pengaturan Bluetooth HP'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ..._pairedDevices.map((dev) {
                  final isActiveDevice =
                      _isConnected && savedMac == dev.macAdress;
                  final isBusy = _connectingMac == dev.macAdress;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: isBusy ? null : () => _connectToDevice(dev),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: isActiveDevice
                                      ? scheme.tertiaryContainer
                                      : scheme.surfaceContainer,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: isBusy
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : Icon(
                                        isActiveDevice
                                            ? Icons.print_rounded
                                            : Icons.bluetooth_rounded,
                                        size: 20,
                                        color: isActiveDevice
                                            ? scheme.onTertiaryContainer
                                            : scheme.primary,
                                      ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      dev.name.isNotEmpty
                                          ? dev.name
                                          : 'Perangkat Bluetooth',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.8,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      dev.macAdress,
                                      style: M3Theme.monoStyle(
                                        context,
                                        fontSize: 11.2,
                                        fontWeight: FontWeight.w400,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: isActiveDevice
                                      ? scheme.tertiaryContainer
                                      : scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  isBusy
                                      ? 'Menyambung...'
                                      : (isActiveDevice
                                          ? 'Aktif'
                                          : 'Sambungkan'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isActiveDevice
                                        ? scheme.onTertiaryContainer
                                        : scheme.onPrimaryContainer,
                                  ),
                                ),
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
    ),
        ],
      ),
    );
  }

  Widget _statusChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool ok,
  }) {
    final bg = ok
        ? const Color(0xFF064E3B).withValues(alpha: 0.45)
        : const Color(0xFF78350F).withValues(alpha: 0.55);
    final fg = ok ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
