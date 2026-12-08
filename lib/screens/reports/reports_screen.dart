import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/pos_provider.dart';
import '../../models/order_model.dart';
import '../../models/expense_model.dart';
import '../../models/menu_model.dart';
import '../../models/report_model.dart';
import '../../core/api/dto.dart';
import '../../core/format.dart';
import '../../core/share/report_pdf.dart';

class CategorySales {
  final String name;
  final double revenue;
  final int itemQty;
  CategorySales(this.name, this.revenue, this.itemQty);
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.shareReport = ReportPdf.share});

  final Future<String?> Function(ReportSnapshot) shareReport;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  // All figures derive from real provider data — no fabricated fallbacks.

  // Period filter: 'Today' | '7D' | '30D' | 'All' | 'Custom'
  String _period = 'Today';
  DateTimeRange? _customRange;
  // Order type filter: 'All' | 'Dine-In' | 'Takeaway' | 'Delivery'
  String _typeFilter = 'All';

  static const Map<String, OrderType> _typeFilters = {
    'Dine-In': OrderType.dineIn,
    'Takeaway': OrderType.takeaway,
    'Delivery': OrderType.delivery,
  };

  ({String outlet, String? staff, DateTimeRange range, OrderType? type})?
  _requestedSelection;

  DateTime get _outletToday {
    final outlet = context.read<PosProvider>().currentOutlet;
    final now = DateTime.now();
    final clock =
        outlet.timezone == 'Asia/Kolkata' || outlet.timezone == 'Asia/Calcutta'
        ? now.toUtc().add(const Duration(hours: 5, minutes: 30))
        : now;
    return DateTime(clock.year, clock.month, clock.day);
  }

  /// Calendar dates, interpreted by the server in the outlet's timezone.
  DateTimeRange get _effectiveRange {
    final today = _outletToday;
    DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
    DateTime daysAgo(int n) => DateTime(today.year, today.month, today.day - n);
    switch (_period) {
      case '7D':
        return DateTimeRange(start: daysAgo(6), end: today);
      case '30D':
        return DateTimeRange(start: daysAgo(29), end: today);
      case 'All':
        return DateTimeRange(start: DateTime(2000), end: today);
      case 'Custom':
        final r = _customRange;
        return r == null
            ? DateTimeRange(start: daysAgo(6), end: today)
            : DateTimeRange(start: day(r.start), end: day(r.end));
      default:
        return DateTimeRange(start: today, end: today);
    }
  }

  bool _inPeriod(DateTime ts) {
    switch (_period) {
      case '7D':
        return ts.isAfter(DateTime.now().subtract(const Duration(days: 7)));
      case '30D':
        return ts.isAfter(DateTime.now().subtract(const Duration(days: 30)));
      case 'Custom':
        final r = _customRange;
        if (r == null) return true;
        final start = DateTime(r.start.year, r.start.month, r.start.day);
        final end = DateTime(r.end.year, r.end.month, r.end.day, 23, 59, 59);
        return !ts.isBefore(start) && !ts.isAfter(end);
      case 'Today':
        final now = DateTime.now();
        return ts.year == now.year && ts.month == now.month && ts.day == now.day;
      default:
        return true;
    }
  }

  String _periodLabel() {
    switch (_period) {
      case '7D':
        return 'Last 7 days';
      case '30D':
        return 'Last 30 days';
      case 'Custom':
        final r = _customRange;
        if (r == null) return 'Custom';
        final fmt = DateFormat('d MMM');
        return '${fmt.format(r.start)} – ${fmt.format(r.end)}';
      default:
        return _period;
    }
  }

  Future<void> _pickCustomRange() async {
    final now = _outletToday;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange:
          _customRange ??
          DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked != null && mounted) {
      setState(() {
        _customRange = picked;
        _period = 'Custom';
      });
    }
  }

  // ---- Aggregation helpers (all operate on the filtered order set) ----

  static Map<OrderType, ({double amount, int count})> _salesByType(
      List<RestaurantOrder> completed) {
    final map = <OrderType, ({double amount, int count})>{};
    for (final o in completed) {
      final cur = map[o.orderType] ?? (amount: 0.0, count: 0);
      map[o.orderType] = (amount: cur.amount + o.grandTotal, count: cur.count + 1);
    }
    return map;
  }

  static Map<String, double> _salesByTender(List<RestaurantOrder> completed) {
    final map = <String, double>{};
    for (final o in completed) {
      final key = PaymentMethodX.fromLabel(o.paymentMethod).name;
      map[key] = (map[key] ?? 0.0) + o.grandTotal;
    }
    return map;
  }

  static List<CategorySales> _salesByCategory(
      List<RestaurantOrder> completed, List<MenuItem> menu) {
    final revenue = <String, double>{};
    final qty = <String, int>{};
    final menuById = {for (final m in menu) m.id: m};
    for (final o in completed) {
      for (final item in o.items) {
        if (item.isCancelled) continue;
        final cat = menuById[item.menuItem.id]?.category ?? 'Other';
        revenue[cat] = (revenue[cat] ?? 0.0) + item.totalPrice;
        qty[cat] = (qty[cat] ?? 0) + item.quantity;
      }
    }
    final rows = revenue.entries
        .map((e) => CategorySales(e.key, e.value, qty[e.key] ?? 0))
        .toList();
    rows.sort((a, b) => b.revenue.compareTo(a.revenue));
    return rows;
  }

  static List<CategorySales> _topItems(List<RestaurantOrder> completed) {
    final revenue = <String, double>{};
    final qty = <String, int>{};
    for (final o in completed) {
      for (final item in o.items) {
        if (item.isCancelled) continue;
        revenue[item.menuItem.name] =
            (revenue[item.menuItem.name] ?? 0.0) + item.totalPrice;
        qty[item.menuItem.name] = (qty[item.menuItem.name] ?? 0) + item.quantity;
      }
    }
    final rows = revenue.entries
        .map((e) => CategorySales(e.key, e.value, qty[e.key] ?? 0))
        .toList();
    rows.sort((a, b) => b.revenue.compareTo(a.revenue));
    return rows;
  }

  static List<CategorySales> _salesByWaiter(List<RestaurantOrder> completed) {
    final revenue = <String, double>{};
    final count = <String, int>{};
    for (final o in completed) {
      final key = (o.waiterName ?? '').isNotEmpty ? o.waiterName! : 'Unassigned';
      revenue[key] = (revenue[key] ?? 0.0) + o.grandTotal;
      count[key] = (count[key] ?? 0) + 1;
    }
    final rows = revenue.entries
        .map((e) => CategorySales(e.key, e.value, count[e.key] ?? 0))
        .toList();
    rows.sort((a, b) => b.revenue.compareTo(a.revenue));
    return rows;
  }

  /// Aggregates the currently filtered report view into the flat structure
  /// shared by the UI and the PDF download, so a downloaded report always
  /// matches what is on screen. Only demo mode computes a local report.
  ReportSnapshot _buildSnapshot(
    PosProvider provider,
    DashboardStats? serverStats,
  ) {
    final inPeriod = serverStats != null
        ? <RestaurantOrder>[]
        : provider.completedTransactions
              .where((o) => _inPeriod(o.paidAt ?? o.createdAt))
              .toList();
    final completed = _typeFilter == 'All'
        ? inPeriod
        : inPeriod
              .where((o) => o.orderType == _typeFilters[_typeFilter])
              .toList();
    // Expenses carry no order type: under a type filter they'd mix unfiltered
    // spend with filtered sales, so both the Expenses card and Estimated
    // Profit render an em dash instead of a number.
    final typeFiltered = _typeFilter != 'All';

    final filteredExpenses = serverStats != null
        ? <Expense>[]
        : provider.expenses.where((e) => _inPeriod(e.date)).toList();

    final localGross = completed.fold(0.0, (s, o) => s + o.grandTotal);
    final localExpenses = filteredExpenses.fold(0.0, (s, e) => s + e.amount);
    final localRefunds = completed.fold(0.0, (s, o) => s + o.refundedAmount);
    final grossSales = serverStats?.sales ?? localGross;
    final refunds = serverStats?.refunds ?? localRefunds;
    final netSales = serverStats?.netSales ?? (localGross - localRefunds);
    final totalExpenses = serverStats?.expenses ?? localExpenses;
    final estimatedProfit = netSales - totalExpenses;
    final orderCount = serverStats?.orderCount ?? completed.length;
    final aov =
        serverStats?.aov ?? (orderCount > 0 ? grossSales / orderCount : 0.0);

    final byTypeServer = serverStats?.salesByType ?? const <String, double>{};
    final typeRows = <ReportRow>[];
    void addType(String label, double amount) {
      if (amount > 0) typeRows.add(ReportRow(label, amount));
    }

    if (serverStats != null) {
      addType('Dine-In Orders', byTypeServer['dine_in'] ?? 0);
      addType('Takeaway / Parcel', byTypeServer['takeaway'] ?? 0);
      addType('Direct Delivery', byTypeServer['delivery'] ?? 0);
    } else {
      for (final entry in _salesByType(completed).entries) {
        addType(
          entry.key == OrderType.dineIn
              ? 'Dine-In Orders'
              : entry.key == OrderType.takeaway
              ? 'Takeaway / Parcel'
              : 'Direct Delivery',
          entry.value.amount,
        );
      }
    }

    final Map<String, double> byTender;
    if (serverStats != null) {
      byTender = {
        'cash': serverStats.salesByTender['cash'] ?? 0,
        'upi': serverStats.salesByTender['upi'] ?? 0,
        'card': serverStats.salesByTender['card'] ?? 0,
        'credit': serverStats.salesByTender['credit'] ?? 0,
      }..removeWhere((_, v) => v <= 0);
    } else {
      byTender = _salesByTender(completed);
    }
    final tenderRows = byTender.entries
        .map((e) => ReportRow(PaymentMethodX.fromLabel(e.key).label, e.value))
        .toList();

    List<ReportRow> toRows(List<CategorySales> rows) => rows
        .map((c) => ReportRow(c.name, c.revenue, count: c.itemQty))
        .toList();

    final categories = serverStats != null
        ? toRows(
            serverStats.topCategories
                .map((c) => CategorySales(c.category, c.revenue, c.quantity))
                .toList(),
          )
        : toRows(_salesByCategory(completed, provider.menuItems));
    final topItems = serverStats != null
        ? toRows(
            serverStats.topItems
                .map((c) => CategorySales(c.category, c.revenue, c.quantity))
                .toList(),
          )
        : toRows(_topItems(completed));
    final waiterRows = serverStats != null
        ? toRows(
            serverStats.staffSales
                .map((w) => CategorySales(w.staffName, w.revenue, w.orderCount))
                .toList(),
          )
        : toRows(_salesByWaiter(completed));

    final expenseByCat = <ExpenseCategory, double>{};
    if (serverStats != null) {
      serverStats.expensesByCategory.forEach((k, v) {
        final cat = expenseCategoryFromApi(k);
        expenseByCat[cat] = (expenseByCat[cat] ?? 0.0) + v;
      });
    } else {
      for (final e in filteredExpenses) {
        expenseByCat[e.category] = (expenseByCat[e.category] ?? 0.0) + e.amount;
      }
    }
    final expenseRows = expenseByCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return ReportSnapshot(
      restaurantName: provider.settings.restaurantName,
      periodLabel: _periodLabel(),
      typeLabel: 'Order type: $_typeFilter',
      orderCount: orderCount,
      grossSales: grossSales,
      refunds: refunds,
      netSales: netSales,
      totalExpenses: totalExpenses,
      estimatedProfit: estimatedProfit,
      aov: aov,
      typeFiltered: typeFiltered,
      salesByType: typeRows,
      salesByTender: tenderRows,
      topCategories: categories.take(4).toList(),
      topItems: topItems.take(5).toList(),
      staffSales: waiterRows.take(5).toList(),
      expensesByCategory: expenseRows
          .map((e) => ReportRow(e.key.label, e.value))
          .toList(),
    );
  }

  /// Saves + shares the on-screen report as a PDF.
  Future<void> _downloadReport(ReportSnapshot snapshot) async {
    final messenger = ScaffoldMessenger.of(context);
    final message = await widget.shareReport(snapshot);
    if (!mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(message ?? 'Report PDF ready to share'),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PosProvider>();
    final range = _effectiveRange;
    final type = _typeFilters[_typeFilter];
    final serverStats = provider.rangeReportFor(range, type);
    final error = provider.rangeReportErrorFor(range, type);
    final selection = (
      outlet: provider.currentOutlet.id,
      staff: provider.currentStaff?.id,
      range: range,
      type: type,
    );
    if (provider.apiEnabled && _requestedSelection != selection) {
      _requestedSelection = selection;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _requestedSelection == selection) {
          provider.fetchRangeReport(range, orderType: type);
        }
      });
    }

    final r = !provider.apiEnabled || serverStats != null
        ? _buildSnapshot(provider, serverStats)
        : null;
    final sales = r?.grossSales ?? 0;

    double ratioOf(double amount) =>
        sales > 0 ? (amount / sales).clamp(0.0, 1.0) : 0.0;

    String amountLabel(double amount) {
      final pct = sales > 0 ? (amount / sales * 100).toStringAsFixed(0) : '0';
      return '${formatInr(amount)} ($pct%)';
    }

    return Scaffold(
      backgroundColor: AppColors.creamBg,
      appBar: AppBar(
        title: const Text('Reports'),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Download report',
            icon: const Icon(Icons.download_outlined),
            onPressed: r == null ? null : () => _downloadReport(r),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _buildFilterBar(),
            const Divider(height: 1, color: AppColors.borderLight),
            Expanded(
              child: r == null
                  ? _buildUnavailable(
                      error,
                      () => provider.fetchRangeReport(range, orderType: type),
                    )
                  : LayoutBuilder(
                      builder: (context, c) => c.maxWidth >= _wideBreakpoint
                          ? _buildWideBody(r, ratioOf, amountLabel)
                          : _buildNarrowBody(r, ratioOf, amountLabel),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnavailable(String? error, VoidCallback retry) => Center(
    child: error == null
        ? const CircularProgressIndicator(semanticsLabel: 'Loading report')
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error, textAlign: TextAlign.center),
              TextButton(onPressed: retry, child: const Text('Retry')),
            ],
          ),
  );

  /// Tablet landscape and up: filters in one row, KPIs beside the profit
  /// card, report sections in two columns.
  static const _wideBreakpoint = 840.0;

  List<Widget> _statCards(ReportSnapshot r) => [
      _buildStatCard(
        'Orders',
        '${r.orderCount}',
        Icons.receipt_long_outlined,
        AppColors.primaryGreen,
      ),
      _buildStatCard(
        'Avg Order Value',
        formatInr(r.aov),
        Icons.trending_up_outlined,
        AppColors.infoBlue,
      ),
      _buildStatCard(
        r.refunds > 0 ? 'Net sales (after ${formatInr(r.refunds)} refunds)' : 'Net sales',
        formatInr(r.netSales),
        Icons.currency_rupee_outlined,
        AppColors.vegGreen,
      ),
      _buildStatCard(
        'Expenses',
        r.typeFiltered ? '—' : formatInr(r.totalExpenses),
        Icons.payments_outlined,
        AppColors.saffronAmber,
        subline: r.typeFiltered ? 'not attributed by order type' : null,
      ),
      ];

  Widget _profitCard(ReportSnapshot r) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFF1E1B18), Color(0xFF2E2925)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(20),
      boxShadow: [
        BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 12, offset: const Offset(0, 4)),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ESTIMATED PROFIT — ${_periodLabel().toUpperCase()}',
          style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w800, fontSize: 12, letterSpacing: 0.5),
        ),
        const SizedBox(height: 8),
        Text(
          r.typeFiltered ? '—' : formatInr(r.estimatedProfit),
          style: TextStyle(
            color: r.typeFiltered
                ? Colors.white70
                : (r.estimatedProfit >= 0 ? AppColors.brandGreen : const Color(0xFFFF8A80)),
            fontWeight: FontWeight.w900,
            fontSize: 36,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          r.typeFiltered
              ? 'Expenses are not attributed by order type'
              : 'Net sales ${formatInr(r.netSales)} − expenses ${formatInr(r.totalExpenses)}',
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
      ],
    ),
  );

  Widget _section(String title, Widget card) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_sectionTitle(title), card],
      );

  List<Widget> _sections(
    ReportSnapshot r,
    double Function(double) ratioOf,
    String Function(double) amountLabel,
  ) =>
      [
      _section(
        'Sales by Order Type',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.salesByType.isEmpty
              ? _emptyText('No completed orders for this selection yet.')
              : Column(
                  children: [
                    for (final (i, row) in r.salesByType.indexed) ...[
                      if (i > 0) const Divider(height: 20, color: AppColors.borderLight),
                      _buildProgressRow(
                        row.label,
                        ratioOf(row.amount),
                        amountLabel(row.amount),
                        _typeRowColor(row.label),
                      ),
                    ],
                  ],
                ),
        ),
      ),
      _section(
        'Payment Mode Distribution',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.salesByTender.isEmpty
              ? _emptyText('No payments collected for this selection yet.')
              : Column(
                  children: [
                    for (final (i, row) in r.salesByTender.indexed) ...[
                      if (i > 0) const Divider(height: 20, color: AppColors.borderLight),
                      _buildProgressRow(
                        row.label,
                        ratioOf(row.amount),
                        amountLabel(row.amount),
                        row.label.toLowerCase() == 'cash'
                            ? AppColors.vegGreen
                            : row.label.toLowerCase() == 'upi'
                                ? AppColors.infoBlue
                                : AppColors.saffronAmber,
                      ),
                    ],
                  ],
                ),
        ),
      ),
      _section(
        'Top Performing Categories',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.topCategories.isEmpty
              ? _emptyText('No item sales recorded for this selection yet.')
              : Column(
                  children: [
                    for (final (i, cat) in r.topCategories.indexed) ...[
                      if (i > 0) const Divider(height: 16, color: AppColors.borderLight),
                      _buildCategoryRow(
                        cat.label,
                        formatInr(cat.amount),
                        plural(cat.count, 'item'),
                      ),
                    ],
                  ],
                ),
        ),
      ),
      _section(
        'Top Selling Items',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.topItems.isEmpty
              ? _emptyText('No item sales recorded for this selection yet.')
              : Column(
                  children: [
                    for (final (i, item) in r.topItems.indexed) ...[
                      if (i > 0) const Divider(height: 16, color: AppColors.borderLight),
                      _buildCategoryRow(
                        item.label,
                        formatInr(item.amount),
                        '${item.count} Sold',
                      ),
                    ],
                  ],
                ),
        ),
      ),
      _section(
        'Staff Performance',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.staffSales.isEmpty
              ? _emptyText('No completed orders for this selection yet.')
              : Column(
                  children: [
                    for (final (i, w) in r.staffSales.indexed) ...[
                      if (i > 0) const Divider(height: 16, color: AppColors.borderLight),
                      _buildCategoryRow(
                        w.label,
                        formatInr(w.amount),
                        plural(w.count, 'order'),
                      ),
                    ],
                  ],
                ),
        ),
      ),
      _section(
        'Expenses by Category',
        Container(
          padding: const EdgeInsets.all(18),
          decoration: _cardDecoration(),
          child: r.expensesByCategory.isEmpty
              ? _emptyText('No expenses recorded for this selection yet.')
              : Column(
                  children: [
                    for (final (i, e) in r.expensesByCategory.indexed) ...[
                      if (i > 0) const Divider(height: 20, color: AppColors.borderLight),
                      _buildProgressRow(
                        e.label,
                        r.totalExpenses > 0 ? (e.amount / r.totalExpenses).clamp(0.0, 1.0) : 0.0,
                        '${formatInr(e.amount)} (${r.totalExpenses > 0 ? (e.amount / r.totalExpenses * 100).toStringAsFixed(0) : '0'}%)',
                        AppColors.saffronAmber,
                      ),
                    ],
                  ],
                ),
        ),
      ),
      ];

  Widget _buildNarrowBody(
    ReportSnapshot r,
    double Function(double) ratioOf,
    String Function(double) amountLabel,
  ) {
    final stats = _statCards(r);
    final sections = _sections(r, ratioOf, amountLabel);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [Expanded(child: stats[0]), const SizedBox(width: 12), Expanded(child: stats[1])]),
          const SizedBox(height: 12),
          Row(children: [Expanded(child: stats[2]), const SizedBox(width: 12), Expanded(child: stats[3])]),
          const SizedBox(height: 20),
          _profitCard(r),
          for (final s in sections) ...[const SizedBox(height: 20), s],
        ],
      ),
    );
  }

  Widget _buildWideBody(
    ReportSnapshot r,
    double Function(double) ratioOf,
    String Function(double) amountLabel,
  ) {
    final stats = _statCards(r);
    final sections = _sections(r, ratioOf, amountLabel);
    const gap = 16.0;
    Widget statRow(Widget a, Widget b) => Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [Expanded(child: a), const SizedBox(width: gap), Expanded(child: b)],
          ),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: _profitCard(r)),
                const SizedBox(width: gap),
                Expanded(
                  flex: 3,
                  child: Column(
                    children: [
                      statRow(stats[0], stats[1]),
                      const SizedBox(height: gap),
                      statRow(stats[2], stats[3]),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < sections.length; i += 2) ...[
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: sections[i]),
                const SizedBox(width: gap),
                Expanded(child: i + 1 < sections.length ? sections[i + 1] : const SizedBox()),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---- Small UI builders ----

  Color _typeRowColor(String label) => label == 'Dine-In Orders'
      ? AppColors.primaryGreen
      : label == 'Takeaway / Parcel'
          ? AppColors.vegGreen
          : AppColors.infoBlue;

  Widget _sectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      );

  Text _emptyText(String message) =>
      Text(message, style: const TextStyle(color: AppColors.textMuted, fontSize: 13));

  BoxDecoration _cardDecoration() => BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderLight),
      );

  Widget _buildStatCard(String label, String value, IconData icon, Color color, {String? subline}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(color: AppColors.textMuted, fontWeight: FontWeight.w700, fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, letterSpacing: -0.3),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (subline != null)
            Text(
              subline,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 10),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    final periodChips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in const ['Today', '7D', '30D', 'All', 'Custom'])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(
                  p == 'Custom' ? 'Custom${_period == 'Custom' ? '' : '…'}' : p,
                ),
                selected: _period == p,
                selectedColor: AppColors.primaryGreen,
                labelStyle: TextStyle(
                  color: _period == p ? Colors.white : AppColors.textDark,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
                onSelected: (_) {
                  if (p == 'Custom') {
                    _pickCustomRange();
                  } else {
                    setState(() => _period = p);
                  }
                },
              ),
            ),
        ],
      ),
    );
    final typeChips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final t in ['All', ..._typeFilters.keys])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(t),
                selected: _typeFilter == t,
                selectedColor: AppColors.primaryGreen,
                labelStyle: TextStyle(
                  color: _typeFilter == t ? Colors.white : AppColors.textDark,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
                onSelected: (_) => setState(() => _typeFilter = t),
              ),
            ),
        ],
      ),
    );
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: LayoutBuilder(
        builder: (context, c) => c.maxWidth >= _wideBreakpoint
            // Wide: date range on the left, order type on the right, one row.
            ? Row(
                children: [
                  Flexible(child: periodChips),
                  const SizedBox(width: 16),
                  Container(width: 1, height: 28, color: AppColors.borderLight),
                  const SizedBox(width: 16),
                  Flexible(child: typeChips),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [periodChips, const SizedBox(height: 8), typeChips],
              ),
      ),
    );
  }

  Widget _buildProgressRow(String label, double ratio, String amount, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            ),
            const SizedBox(width: 8),
            Text(amount, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: ratio,
          backgroundColor: AppColors.creamSubtle,
          color: color,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
      ],
    );
  }

  Widget _buildCategoryRow(String name, String revenue, String orderCount) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        ),
        const SizedBox(width: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(orderCount, style: const TextStyle(color: AppColors.textLight, fontSize: 12)),
            const SizedBox(width: 12),
            Text(revenue, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.primaryGreen)),
          ],
        ),
      ],
    );
  }
}
