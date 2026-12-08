import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/printing/print_health.dart';
import '../../core/theme/app_theme.dart';
import '../../models/kot_model.dart';
import '../../providers/pos_provider.dart';

/// Shows billing/kitchen station config, station test prints, and confirmed
/// kitchen tickets that still need a paper copy on this terminal.
class PrinterStatusScreen extends StatefulWidget {
  const PrinterStatusScreen({super.key});

  @override
  State<PrinterStatusScreen> createState() => _PrinterStatusScreenState();
}

class _PrinterStatusScreenState extends State<PrinterStatusScreen> {
  KitchenPaperJournal? _journal;
  final Map<PrinterStation, StationTestResult> _tests = {
    PrinterStation.billing: (
      state: StationTestState.notTested,
      detail: null,
    ),
    PrinterStation.kitchen: (
      state: StationTestState.notTested,
      detail: null,
    ),
  };

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() => _journal = KitchenPaperJournal(prefs));
    });
  }

  Future<void> _test(PrinterStation station) async {
    setState(() {
      _tests[station] = (state: StationTestState.sending, detail: null);
    });
    final provider = context.read<PosProvider>();
    final ok = await provider.printStationTest(station);
    if (!mounted) return;
    setState(() {
      _tests[station] = (
        state: ok ? StationTestState.handedOff : StationTestState.failed,
        detail: ok
            ? 'Test page handed to the ${station.label.toLowerCase()} printer.'
            : (provider.printerError ?? 'Printer not reachable'),
      );
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_tests[station]!.detail!),
        backgroundColor: ok ? AppColors.vegGreen : AppColors.nonVegRed,
      ),
    );
  }

  String _paperLabel(KitchenPaperState state) => switch (state) {
        KitchenPaperState.unavailable => 'No kitchen printer',
        KitchenPaperState.serverPending => 'Waiting for server ticket',
        KitchenPaperState.notAttempted => 'Not printed yet',
        KitchenPaperState.sending => 'Sending…',
        KitchenPaperState.failed => 'Print failed',
        KitchenPaperState.unconfirmed => 'Sent — confirm paper copy',
        KitchenPaperState.confirmed => 'Paper confirmed',
      };

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final billing = provider.billingPrinterConfig;
    final kitchen = provider.kitchenPrinterConfig;
    final billingAdapter = provider.printer;
    final kitchenConfigured = kitchen.isConfigured;
    final backlog = provider.kots.where((k) => k.canPrint).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Printer Status & Test',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _stationCard(
              station: PrinterStation.billing,
              configured: billing.isConfigured,
              name: billingAdapter?.name ??
                  (billing.isConfigured ? billing.encode() : 'None'),
              detail: billing.isConfigured
                  ? 'Used for bills and Z-reports'
                  : 'Set a printer in Settings → Printers',
            ),
            const SizedBox(height: 12),
            _stationCard(
              station: PrinterStation.kitchen,
              configured: kitchenConfigured,
              name: kitchenConfigured
                  ? (provider.isDevicePrinter(kitchen: true)
                      ? kitchen.encode()
                      : (provider.settings.kitchenPrinter.isEmpty
                          ? 'Same as billing'
                          : provider.settings.kitchenPrinter))
                  : 'None',
              detail: kitchenConfigured
                  ? 'Used for kitchen tickets'
                  : 'Falls back to billing when unset',
            ),
            const SizedBox(height: 20),
            const Text('Confirmed tickets needing paper',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 6),
            const Text(
              'Only tickets already confirmed by the server appear here. A successful send does not prove paper came out — mark confirmed after you see the ticket.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.35),
            ),
            const SizedBox(height: 10),
            if (_journal == null)
              const Center(child: CircularProgressIndicator())
            else if (backlog.isEmpty)
              const Text('No printable kitchen tickets right now.',
                  style: TextStyle(color: AppColors.textMuted))
            else
              for (final ticket in backlog.take(40))
                _ticketRow(provider, ticket),
            const SizedBox(height: 24),
            const Text(
              'Printer types',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 6),
            const Text(
              '• Wi-Fi / LAN: same network, IP on port 9100.\n'
              '• Bluetooth / BLE / USB / built-in / system print: configure in Settings → Printers.\n'
              'Choose 58 mm or 80 mm to match your paper roll.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stationCard({
    required PrinterStation station,
    required bool configured,
    required String name,
    required String detail,
  }) {
    final test = _tests[station]!;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: configured ? AppColors.vegGreen : AppColors.borderLight,
          width: configured ? 1.5 : 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                configured ? Icons.print_outlined : Icons.print_disabled_outlined,
                color: configured ? AppColors.vegGreen : AppColors.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${station.label} printer',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 15)),
                    Text(name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    Text(detail,
                        style: const TextStyle(
                            color: AppColors.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryGreen),
              onPressed: !configured || test.state == StationTestState.sending
                  ? null
                  : () => _test(station),
              icon: test.state == StationTestState.sending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.local_printshop_outlined, size: 18),
              label: Text(test.state == StationTestState.sending
                  ? 'Sending test…'
                  : 'Print ${station.label.toLowerCase()} test'),
            ),
          ),
          if (test.detail != null) ...[
            const SizedBox(height: 8),
            Text(test.detail!,
                style: TextStyle(
                  color: test.state == StationTestState.failed
                      ? AppColors.danger
                      : AppColors.textMuted,
                  fontSize: 12,
                )),
          ],
        ],
      ),
    );
  }

  Widget _ticketRow(PosProvider provider, KitchenOrderTicket ticket) {
    final journal = _journal!;
    final scope = provider.kitchenPaperScope;
    final key = KitchenPaperJournal.key(scope, ticket.id);
    final revision = KitchenPaperJournal.revision(ticket);
    var state = journal.state(key, revision);
    if (!provider.kitchenPrinterConfig.isConfigured &&
        provider.printer == null) {
      state = KitchenPaperState.unavailable;
    } else if (ticket.kotNumber.isEmpty) {
      state = KitchenPaperState.serverPending;
    } else if (provider.kotPrinting(ticket.id)) {
      state = KitchenPaperState.sending;
    } else if (!journal.hasAttempt(key) &&
        provider.kotPrintMessage(ticket.id).startsWith('KOT not printed')) {
      state = KitchenPaperState.failed;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${ticket.kotNumber.isEmpty ? 'Pending KOT' : ticket.kotNumber}'
            '${ticket.tableNumber != null ? ' · Table ${ticket.tableNumber}' : ' · ${ticket.orderType.name}'}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          Text(_paperLabel(state),
              style: TextStyle(
                color: state == KitchenPaperState.failed ||
                        state == KitchenPaperState.notAttempted
                    ? AppColors.warning
                    : AppColors.textMuted,
                fontSize: 12,
              )),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: state == KitchenPaperState.sending ||
                        ticket.kotNumber.isEmpty
                    ? null
                    : () async {
                        final ok = await provider.reprintKot(ticket);
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(provider.kotPrintMessage(ticket.id)),
                          backgroundColor:
                              ok ? AppColors.vegGreen : AppColors.nonVegRed,
                        ));
                        setState(() {});
                      },
                child: const Text('Print / reprint'),
              ),
              if (state == KitchenPaperState.unconfirmed ||
                  state == KitchenPaperState.failed)
                FilledButton(
                  onPressed: () async {
                    await journal.save(
                        key, revision, KitchenPaperState.confirmed);
                    if (!mounted) return;
                    setState(() {});
                  },
                  child: const Text('Mark paper seen'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
