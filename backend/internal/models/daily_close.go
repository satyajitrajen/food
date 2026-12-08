package models

import "time"

// DailyClose is one read snapshot of the selected business day and the
// outlet's current open bills. All monetary values are integer paise.
type DailyClose struct {
	OutletID             string            `json:"outlet_id"`
	OutletName           string            `json:"outlet_name"`
	Timezone             string            `json:"timezone"`
	BusinessDate         string            `json:"business_date"`
	OutletToday          string            `json:"outlet_today"`
	CapturedAt           time.Time         `json:"captured_at"`
	GrossSalesPaise      int64             `json:"gross_sales_paise"`
	PaidOrderCount       int64             `json:"paid_order_count"`
	RefundsPaise         int64             `json:"refunds_paise"`
	RefundsByMethod      map[string]int64  `json:"refunds_by_method"`
	NetSalesPaise        int64             `json:"net_sales_paise"`
	Cash                 DailyCloseCash    `json:"cash"`
	OpenBillTotalPaise   int64             `json:"current_open_bill_total_paise"`
	CurrentOpenBills     []DailyCloseBill  `json:"current_open_bills"`
}

type DailyCloseCash struct {
	ClosedShifts          []DailyCloseShift `json:"closed_shifts"`
	CurrentShift          *DailyCloseShift  `json:"current_shift"`
	CountedShiftCount     int               `json:"counted_shift_count"`
	ExpectedPaise         *int64            `json:"expected_cash_paise"`
	CountedPaise          *int64            `json:"counted_cash_paise"`
	VariancePaise         *int64            `json:"variance_paise"`
}

type DailyCloseShift struct {
	ID             string     `json:"id"`
	ClosedAt       *time.Time `json:"closed_at"`
	ExpectedPaise  int64      `json:"expected_cash_paise"`
	CountedPaise   *int64     `json:"counted_cash_paise"`
	VariancePaise  *int64     `json:"variance_paise"`
}

type DailyCloseBill struct {
	ID          string `json:"id"`
	Number      string `json:"number"`
	Type        string `json:"type"`
	Status      string `json:"status"`
	TableNumber string `json:"table_number"`
	TotalPaise  int64  `json:"total_paise"`
}
