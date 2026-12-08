import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../models/daily_close_model.dart';
import '../../providers/pos_provider.dart';

class DailyCloseScreen extends StatefulWidget {
  const DailyCloseScreen({super.key});

  @override
  State<DailyCloseScreen> createState() => _DailyCloseScreenState();
}

class _DailyCloseScreenState extends State<DailyCloseScreen> {
  DailyCloseReport? _report;
  String? _error;
  bool _loading = true;
  bool _exporting = false;
  DateTime? _day;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({DateTime? day}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await context.read<PosProvider>().fetchDailyClose(day: day);
      if (!mounted) return;
      setState(() {
        _report = report;
        _day = DateTime.parse(report.businessDate);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _pickDay() async {
    final report = _report;
    if (report == null) return;
    final today = DateTime.parse(report.outletToday);
    final initial = _day ?? today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(today.year - 2),
      lastDate: today,
    );
    if (picked != null) await _load(day: picked);
  }

  Future<void> _export() async {
    final report = _report;
    if (report == null || report.exportCsv.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    try {
      final dir = await getTemporaryDirectory();
      final file = File(
          '${dir.path}/daily-close-${report.businessDate}-${report.outletId}.csv');
      await file.writeAsString(report.exportCsv);
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'text/csv')],
        subject: 'Daily close ${report.businessDate}',
        text:
            '${report.outletName} daily close for ${report.businessDate} (snapshot ${formatDateTime(report.capturedAt)})',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not export: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _money(int paise) => formatInr(paise / 100.0);

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Daily close',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Choose day',
            onPressed: report == null || _loading ? null : _pickDay,
            icon: const Icon(Icons.calendar_today_outlined),
          ),
          IconButton(
            tooltip: 'Export this snapshot',
            onPressed: report == null || _loading || _exporting ? null : _export,
            icon: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_outlined),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                            onPressed: () => _load(day: _day),
                            child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(day: _day),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(report!.outletName,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 16)),
                            const SizedBox(height: 4),
                            Text(
                              'Business day ${DateFormat('d MMM yyyy').format(DateTime.parse(report.businessDate))} · ${report.timezone}',
                              style: const TextStyle(
                                  color: AppColors.textMuted, fontSize: 12),
                            ),
                            Text(
                              'Snapshot ${formatDateTime(report.capturedAt)}',
                              style: const TextStyle(
                                  color: AppColors.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _section('Sales', [
                        _row('Gross sales', _money(report.grossSalesPaise),
                            trailing: plural(report.paidOrderCount, 'bill')),
                        _row('Refunds', _money(report.refundsPaise)),
                        _row('Net sales', _money(report.netSalesPaise),
                            bold: true),
                      ]),
                      const SizedBox(height: 12),
                      _section(
                        'Refunds by payout',
                        report.refundsByMethod.isEmpty
                            ? [
                                const Text('No refunds on this day',
                                    style: TextStyle(
                                        color: AppColors.textMuted, fontSize: 13))
                              ]
                            : [
                                for (final e in (report.refundsByMethod.entries
                                      .toList()
                                    ..sort((a, b) => a.key.compareTo(b.key))))
                                  _row(e.key.toUpperCase(), _money(e.value)),
                              ],
                      ),
                      const SizedBox(height: 12),
                      _section('Cash drawer', [
                        if (report.cash.countedShiftCount == 0)
                          const Text(
                            'No closed shifts with a cash count on this day.',
                            style: TextStyle(
                                color: AppColors.textMuted, fontSize: 13),
                          )
                        else ...[
                          _row('Expected',
                              _money(report.cash.expectedPaise ?? 0)),
                          _row(
                              'Counted', _money(report.cash.countedPaise ?? 0)),
                          _row(
                            'Variance',
                            _money(report.cash.variancePaise ?? 0),
                            bold: true,
                          ),
                        ],
                        if (report.cash.currentShift != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Open shift expected cash ${_money(report.cash.currentShift!.expectedPaise)} (not counted yet)',
                            style: const TextStyle(
                                color: AppColors.textMuted, fontSize: 13),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 12),
                      _section(
                        'Open bills now',
                        [
                          _row(
                            plural(report.currentOpenBills.length, 'open bill'),
                            _money(report.openBillTotalPaise),
                            bold: true,
                          ),
                          if (report.currentOpenBills.isEmpty)
                            const Text(
                              'No open bills at snapshot time.',
                              style: TextStyle(
                                  color: AppColors.textMuted, fontSize: 13),
                            )
                          else
                            for (final bill in report.currentOpenBills)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        [
                                          bill.number,
                                          bill.type,
                                          if (bill.tableNumber.isNotEmpty)
                                            bill.tableNumber,
                                          bill.status,
                                        ].join(' · '),
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                    Text(_money(bill.totalPaise),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700)),
                                  ],
                                ),
                              ),
                          const SizedBox(height: 8),
                          const Text(
                            'Open bills are current at snapshot time, not a historical end-of-day balance.',
                            style: TextStyle(
                                color: AppColors.textMuted, fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _exporting ? null : _export,
                        icon: const Icon(Icons.download_outlined),
                        label: Text(_exporting
                            ? 'Preparing export…'
                            : 'Export this daily close'),
                      ),
                    ],
                  ),
                ),
    );
  }

  Widget _section(String title, List<Widget> children) => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      );

  Widget _card({required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: child,
      );

  Widget _row(String label, String value,
          {String? trailing, bool bold = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: label),
                  if (trailing != null)
                    TextSpan(
                      text: ' · $trailing',
                      style: const TextStyle(color: AppColors.textMuted),
                    ),
                ]),
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                  fontSize: 14,
                ),
              ),
            ),
            Text(value,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
                  fontSize: 14,
                )),
          ],
        ),
      );
}
