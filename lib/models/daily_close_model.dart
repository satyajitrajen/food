class DailyCloseReport {
  const DailyCloseReport({
    required this.outletId,
    required this.outletName,
    required this.timezone,
    required this.businessDate,
    required this.outletToday,
    required this.capturedAt,
    required this.grossSalesPaise,
    required this.paidOrderCount,
    required this.refundsPaise,
    required this.refundsByMethod,
    required this.netSalesPaise,
    required this.cash,
    required this.openBillTotalPaise,
    required this.currentOpenBills,
    required this.exportCsv,
  });

  final String outletId;
  final String outletName;
  final String timezone;
  final String businessDate;
  final String outletToday;
  final DateTime capturedAt;
  final int grossSalesPaise;
  final int paidOrderCount;
  final int refundsPaise;
  final Map<String, int> refundsByMethod;
  final int netSalesPaise;
  final DailyCloseCash cash;
  final int openBillTotalPaise;
  final List<DailyCloseBill> currentOpenBills;
  final String exportCsv;

  factory DailyCloseReport.fromJson(Map<String, dynamic> j) {
    final methods = <String, int>{};
    final raw = j['refunds_by_method'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        methods[entry.key.toString()] = (entry.value as num).toInt();
      }
    }
    return DailyCloseReport(
      outletId: j['outlet_id']?.toString() ?? '',
      outletName: j['outlet_name']?.toString() ?? '',
      timezone: j['timezone']?.toString() ?? '',
      businessDate: j['business_date']?.toString() ?? '',
      outletToday: j['outlet_today']?.toString() ?? '',
      capturedAt: DateTime.parse(j['captured_at'].toString()),
      grossSalesPaise: (j['gross_sales_paise'] as num?)?.toInt() ?? 0,
      paidOrderCount: (j['paid_order_count'] as num?)?.toInt() ?? 0,
      refundsPaise: (j['refunds_paise'] as num?)?.toInt() ?? 0,
      refundsByMethod: methods,
      netSalesPaise: (j['net_sales_paise'] as num?)?.toInt() ?? 0,
      cash: DailyCloseCash.fromJson(
        (j['cash'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      openBillTotalPaise:
          (j['current_open_bill_total_paise'] as num?)?.toInt() ?? 0,
      currentOpenBills: ((j['current_open_bills'] as List?) ?? const [])
          .whereType<Map>()
          .map((b) => DailyCloseBill.fromJson(b.cast<String, dynamic>()))
          .toList(growable: false),
      exportCsv: j['export_csv']?.toString() ?? '',
    );
  }
}

class DailyCloseCash {
  const DailyCloseCash({
    required this.closedShifts,
    this.currentShift,
    required this.countedShiftCount,
    this.expectedPaise,
    this.countedPaise,
    this.variancePaise,
  });

  final List<DailyCloseShift> closedShifts;
  final DailyCloseShift? currentShift;
  final int countedShiftCount;
  final int? expectedPaise;
  final int? countedPaise;
  final int? variancePaise;

  factory DailyCloseCash.fromJson(Map<String, dynamic> j) => DailyCloseCash(
        closedShifts: ((j['closed_shifts'] as List?) ?? const [])
            .whereType<Map>()
            .map((s) => DailyCloseShift.fromJson(s.cast<String, dynamic>()))
            .toList(growable: false),
        currentShift: j['current_shift'] is Map
            ? DailyCloseShift.fromJson(
                (j['current_shift'] as Map).cast<String, dynamic>())
            : null,
        countedShiftCount: (j['counted_shift_count'] as num?)?.toInt() ?? 0,
        expectedPaise: (j['expected_cash_paise'] as num?)?.toInt(),
        countedPaise: (j['counted_cash_paise'] as num?)?.toInt(),
        variancePaise: (j['variance_paise'] as num?)?.toInt(),
      );
}

class DailyCloseShift {
  const DailyCloseShift({
    required this.id,
    this.closedAt,
    required this.expectedPaise,
    this.countedPaise,
    this.variancePaise,
  });

  final String id;
  final DateTime? closedAt;
  final int expectedPaise;
  final int? countedPaise;
  final int? variancePaise;

  factory DailyCloseShift.fromJson(Map<String, dynamic> j) => DailyCloseShift(
        id: j['id']?.toString() ?? '',
        closedAt: j['closed_at'] == null
            ? null
            : DateTime.tryParse(j['closed_at'].toString()),
        expectedPaise: (j['expected_cash_paise'] as num?)?.toInt() ?? 0,
        countedPaise: (j['counted_cash_paise'] as num?)?.toInt(),
        variancePaise: (j['variance_paise'] as num?)?.toInt(),
      );
}

class DailyCloseBill {
  const DailyCloseBill({
    required this.id,
    required this.number,
    required this.type,
    required this.status,
    required this.tableNumber,
    required this.totalPaise,
  });

  final String id;
  final String number;
  final String type;
  final String status;
  final String tableNumber;
  final int totalPaise;

  factory DailyCloseBill.fromJson(Map<String, dynamic> j) => DailyCloseBill(
        id: j['id']?.toString() ?? '',
        number: j['number']?.toString() ?? '',
        type: j['type']?.toString() ?? '',
        status: j['status']?.toString() ?? '',
        tableNumber: j['table_number']?.toString() ?? '',
        totalPaise: (j['total_paise'] as num?)?.toInt() ?? 0,
      );
}
