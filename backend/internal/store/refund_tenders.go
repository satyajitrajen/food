package store

import (
	"context"
	"sort"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/models"
)

type refundAllocation struct {
	source string
	models.PaymentSplit
}

type tenderBalances map[string]int64

// The ordering also breaks ties when distributing an odd paise.
var refundTenderOrder = []string{"cash", "upi", "card", "credit"}

func isRefundTender(method string) bool {
	return method == "cash" || method == "upi" || method == "card" || method == "credit"
}

// consumeOverride spends the chosen tender first, then other original
// balances. An explicitly selected method still determines where the funds
// go, but must not leave the same principal available for a later refund.
func (b tenderBalances) consumeOverride(method string, amount int64) []refundAllocation {
	var out []refundAllocation
	for _, source := range []string{method, "upi", "card", "unknown", "cash", "credit"} {
		if used := min(b[source], amount); used > 0 {
			b[source] -= used
			amount -= used
			out = append(out, refundAllocation{source, models.PaymentSplit{Method: method, Paise: used}})
		}
	}
	return out
}

// allocateOriginal apportions a partial refund across the remaining known
// tenders. Divide in paise and give any rounding remainder to the largest
// fractional shares; the result sums to the request and never exceeds a leg.
func (b tenderBalances) allocateOriginal(amount int64) ([]refundAllocation, error) {
	total := int64(0)
	for _, method := range refundTenderOrder {
		total += b[method]
	}
	if amount > total {
		return nil, httpx.NewError(409, "refund_tender_unavailable",
			"Original tender amounts are unavailable for part of this bill; choose Cash or UPI for the remaining amount")
	}
	type share struct {
		method    string
		amount    int64
		remainder int64
	}
	var shares []share
	left := amount
	for _, method := range refundTenderOrder {
		if balance := b[method]; balance > 0 {
			// Both values are capped by the INTEGER grand total; the
			// product therefore fits in int64.
			n := amount * balance
			shares = append(shares, share{method, n / total, n % total})
			left -= n / total
		}
	}
	sort.SliceStable(shares, func(i, j int) bool { return shares[i].remainder > shares[j].remainder })
	for i := int64(0); i < left; i++ {
		shares[i].amount++
	}
	var out []refundAllocation
	for _, leg := range shares {
		if leg.amount > 0 {
			out = append(out, refundAllocation{leg.method, models.PaymentSplit{Method: leg.method, Paise: leg.amount}})
		}
	}
	return out, nil
}

// refundBalances runs under the order row lock. Prefer booked net payment
// legs, not received cash or the scalar method (some old split rows stored
// their first leg there). A pre-ledger single tender falls back to the full
// bill; unknown/underpaid historical tenders are never invented.
func refundBalances(ctx context.Context, tx Querier, orderID, paymentMethod string, total, refunded int64) (tenderBalances, error) {
	balances := tenderBalances{}
	payments, err := loadOrderPayments(ctx, tx, []string{orderID})
	if err != nil {
		return nil, err
	}
	left := total
	switch {
	case paymentMethod == "credit":
		balances["credit"] = total
		left = 0
	case len(payments[orderID]) == 0 && isRefundTender(paymentMethod):
		balances[paymentMethod] = total
		left = 0
	default:
		for _, leg := range payments[orderID] {
			if isRefundTender(leg.Method) && leg.Method != "credit" && leg.Paise > 0 {
				amount := min(left, leg.Paise)
				balances[leg.Method] += amount
				left -= amount
			}
		}
	}
	balances["unknown"] = left

	rows, err := tx.QueryContext(ctx, `SELECT a.source_method, a.method, a.amount_paise
		FROM refunds r JOIN refund_allocations a ON a.refund_id = r.id WHERE r.order_id = ?
		ORDER BY (a.source_method <> 'legacy'), r.ts, r.id`, orderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	attributed := int64(0)
	for rows.Next() {
		var source, method string
		var amount int64
		if err := rows.Scan(&source, &method, &amount); err != nil {
			return nil, err
		}
		attributed += amount
		if source == "legacy" {
			// Reconstruct capacity from historical payouts first, before
			// subtracting exact source amounts recorded by newer refunds.
			balances.consumeOverride(method, amount)
		} else {
			balances[source] -= amount
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if unattributed := refunded - attributed; unattributed > 0 {
		balances.consumeOverride("unknown", unattributed)
	}
	return balances, nil
}
