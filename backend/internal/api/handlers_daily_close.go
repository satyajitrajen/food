package api

import (
	"encoding/csv"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/models"
)

func (s *Server) handleDailyClose(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	dates := r.URL.Query()["date"]
	day := ""
	switch {
	case len(dates) == 1 && dates[0] != "":
		day = dates[0]
	case len(dates) != 0:
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_date", "Provide a single business date in YYYY-MM-DD format"))
		return
	}
	claims, _ := claimsFrom(r)
	rep, err := s.Store.DailyClose(r.Context(), claims.OrgID, claims.OutletID, day)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	// Generate the export from the same struct the app displays. A later
	// export click never refreshes open bills or today's totals.
	httpx.JSON(w, http.StatusOK, struct {
		*models.DailyClose
		ExportCSV string `json:"export_csv"`
	}{DailyClose: rep, ExportCSV: dailyCloseCSV(rep)})
}

func dailyCloseCSV(rep *models.DailyClose) string {
	number := func(n int) string { return strconv.Itoa(n) }
	paise := func(n int64) string { return strconv.FormatInt(n, 10) }
	maybePaise := func(n *int64) string {
		if n == nil {
			return ""
		}
		return paise(*n)
	}
	var b strings.Builder
	w := csv.NewWriter(&b)
	w.UseCRLF = true
	// strings.Builder cannot return a write error.
	_ = w.Write([]string{"section", "key", "label", "status", "count", "amount_paise", "expected_cash_paise", "counted_cash_paise", "variance_paise"})
	row := func(section, key, label, status, count, amount, expected, counted, variance string) {
		_ = w.Write([]string{section, spreadsheetText(key), spreadsheetText(label), status, count, amount, expected, counted, variance})
	}
	row("metadata", "outlet", rep.OutletName, "", "", "", "", "", "")
	row("metadata", "outlet_id", rep.OutletID, "", "", "", "", "", "")
	row("metadata", "business_date", rep.BusinessDate, "", "", "", "", "", "")
	row("metadata", "timezone", rep.Timezone, "", "", "", "", "", "")
	row("metadata", "captured_at", rep.CapturedAt.Format(time.RFC3339Nano), "", "", "", "", "", "")
	row("sales", "gross_sales", "", "", paise(rep.PaidOrderCount), paise(rep.GrossSalesPaise), "", "", "")
	row("sales", "refunds", "", "", "", paise(rep.RefundsPaise), "", "", "")
	row("sales", "net_sales", "", "", "", paise(rep.NetSalesPaise), "", "", "")
	methods := make([]string, 0, len(rep.RefundsByMethod))
	for method := range rep.RefundsByMethod {
		methods = append(methods, method)
	}
	sort.Strings(methods)
	for _, method := range methods {
		row("refund_by_payout", method, "", "", "", paise(rep.RefundsByMethod[method]), "", "", "")
	}
	cash := rep.Cash
	row("cash", "closed_shifts", "Assigned by shift close date", "", number(len(cash.ClosedShifts)), "", "", "", "")
	row("cash", "counted_shifts", "Only closed shifts with a cash count", "", number(cash.CountedShiftCount), "",
		maybePaise(cash.ExpectedPaise), maybePaise(cash.CountedPaise), maybePaise(cash.VariancePaise))
	for _, sh := range cash.ClosedShifts {
		closedAt := ""
		if sh.ClosedAt != nil {
			closedAt = sh.ClosedAt.Format(time.RFC3339Nano)
		}
		row("closed_shift", sh.ID, closedAt, "closed", "", "", paise(sh.ExpectedPaise), maybePaise(sh.CountedPaise), maybePaise(sh.VariancePaise))
	}
	if sh := cash.CurrentShift; sh != nil {
		row("current_shift", sh.ID, "Not yet counted", "open", "", "", paise(sh.ExpectedPaise), "", "")
	}
	row("current_open_bills", "total", "Open at snapshot time, not an end-of-day balance", "", number(len(rep.CurrentOpenBills)),
		paise(rep.OpenBillTotalPaise), "", "", "")
	for _, bill := range rep.CurrentOpenBills {
		label := bill.Type
		if bill.TableNumber != "" {
			label += " / " + bill.TableNumber
		}
		row("current_open_bill", bill.Number, label, bill.Status, "", paise(bill.TotalPaise), "", "", "")
	}
	w.Flush()
	return b.String()
}

// CSV escaping handles syntax, not spreadsheet formula execution.
func spreadsheetText(text string) string {
	trimmed := strings.TrimLeftFunc(text, unicode.IsSpace)
	if strings.HasPrefix(text, "\t") || strings.HasPrefix(text, "\r") ||
		strings.HasPrefix(text, "\n") || (trimmed != "" && strings.ContainsRune("=+-@", rune(trimmed[0]))) {
		return "'" + text
	}
	return text
}
