package finance

import (
	"encoding/json"

	"github.com/shopspring/decimal"
	p "moxton-ranch/backend/internal/platform"
)

func defaultTax(section string) string {
	if section == "LABOUR" {
		return "BAS_EXCLUDED"
	}
	return "GST_10"
}

const maxCents int64 = 99999999999999

func cents(raw any) (int64, error) {
	n, ok := raw.(json.Number)
	if !ok {
		return 0, p.Validation()
	}
	v, err := decimal.NewFromString(n.String())
	if err != nil || v.Exponent() < -100 || v.Exponent() > 12 || v.IsNegative() || v.GreaterThan(decimal.New(maxCents, -2)) {
		return 0, p.Validation()
	}
	return v.Round(2).Shift(2).IntPart(), nil
}

type taxAmounts struct {
	code       string
	inclusive  bool
	gross, gst int64
}

func calculateTax(b map[string]any, fallback string) (taxAmounts, error) {
	a := taxAmounts{code: fallback, inclusive: true}
	if code := p.S(b, "tax_code"); code != "" {
		a.code = code
	}
	if val, ok := b["tax_inclusive"].(bool); ok {
		a.inclusive = val
	}
	input, err := cents(b["amount"])
	if err != nil {
		return a, err
	}
	a.gross = input
	switch a.code {
	case "GST_10":
		if b["gst_amount"] != nil {
			a.gst, err = cents(b["gst_amount"])
			if err != nil {
				return a, err
			}
		} else if a.inclusive {
			a.gst = (input + 5) / 11
		} else {
			a.gst = (input + 5) / 10
		}
		if !a.inclusive {
			a.gross += a.gst
		}
		if a.gst > a.gross || a.gross > maxCents {
			return a, p.Validation()
		}
	case "GST_FREE", "BAS_EXCLUDED":
	default:
		return a, p.Validation()
	}
	return a, nil
}

const txJSON = `to_jsonb(finance_transactions)||jsonb_build_object('net_amount',amount-gst_amount)`

func (s *Service) transactions(r *p.Request) (any, error) {
	where := "t.ranch_id=$1 AND t.deleted_at IS NULL"
	if !r.Perms.CanSeeFinanceSensitive() {
		where += " AND a.section IS DISTINCT FROM 'LABOUR'"
	}
	switch r.C.DefaultQuery("exported", "all") {
	case "all":
	case "exported":
		where += " AND t.exported_at IS NOT NULL"
	case "unexported":
		where += " AND t.exported_at IS NULL"
	default:
		return nil, p.Validation()
	}
	return p.Many(r.Context(), r.DB, `SELECT to_jsonb(t)||jsonb_build_object('net_amount',t.amount-t.gst_amount)
        FROM finance_transactions t LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id WHERE `+where+" ORDER BY t.tx_date DESC,t.created_at DESC", r.RanchID)
}

func accountTax(r *p.Request, id string) (string, error) {
	if id == "" {
		return "BAS_EXCLUDED", nil
	}
	var section, tax string
	if err := r.DB.QueryRow(r.Context(), "SELECT section,default_tax_code FROM finance_accounts WHERE ranch_id=$1 AND id=$2 AND is_active", r.RanchID, id).Scan(&section, &tax); err != nil {
		return "", p.NotFound()
	}
	if section == "LABOUR" && !r.Perms.CanSeeFinanceSensitive() {
		return "", p.Forbidden()
	}
	return tax, nil
}

func validDirection(v string) bool { return v == "IN" || v == "OUT" }

func (s *Service) createTransaction(r *p.Request) (any, error) {
	b := r.Body
	if !validDirection(p.S(b, "direction")) || p.S(b, "tx_date") == "" {
		return nil, p.Validation()
	}
	if err := p.Ref(r, "enterprises", b["enterprise_id"]); err != nil {
		return nil, err
	}
	tax, err := accountTax(r, p.S(b, "account_id"))
	if err != nil {
		return nil, err
	}
	a, err := calculateTax(b, tax)
	if err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `INSERT INTO finance_transactions(ranch_id,client_uuid,tx_date,enterprise_id,account_id,direction,
        amount,is_cash,status,source_type,description,counterparty,invoice_no,receipt_photos,created_by,tax_code,tax_inclusive,gst_amount)
        VALUES($1,NULLIF($2,'')::uuid,$3::date,NULLIF($4,'')::uuid,NULLIF($5,'')::uuid,$6,$7::numeric,
        coalesce(($8::jsonb->>'is_cash')::boolean,true),'PENDING_REVIEW','MANUAL',coalesce($8::jsonb->>'description',''),
        coalesce($8::jsonb->>'counterparty',''),coalesce($8::jsonb->>'invoice_no',''),coalesce($8::jsonb->'receipt_photos','[]'),
        $9::uuid,$10,$11,$12::numeric)
        ON CONFLICT(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL DO UPDATE SET client_uuid=excluded.client_uuid
        WHERE $13 OR NOT EXISTS(SELECT 1 FROM finance_accounts WHERE ranch_id=$1 AND id=finance_transactions.account_id AND section='LABOUR')
        RETURNING `+txJSON, r.RanchID, p.S(b, "client_uuid"), p.S(b, "tx_date"), p.S(b, "enterprise_id"), p.S(b, "account_id"), p.S(b, "direction"),
		decimal.New(a.gross, -2).String(), p.JSON(b), r.Identity.UserID, a.code, a.inclusive, decimal.New(a.gst, -2).String(), r.Perms.CanSeeFinanceSensitive())
}

func (s *Service) review(r *p.Request) (any, error) {
	status := p.S(r.Body, "status")
	if status != "CONFIRMED" && status != "VOID" {
		return nil, p.Validation()
	}
	review := map[string]any{}
	for _, key := range []string{"account_id", "enterprise_id"} {
		if value, ok := r.Body[key]; ok {
			review[key] = value
		}
	}
	r.Body = review
	return savePending(r, status)
}

func (s *Service) updateTransaction(r *p.Request) (any, error) {
	return savePending(r, "PENDING_REVIEW")
}

func savePending(r *p.Request, status string) (any, error) {
	b := r.Body
	id := r.C.Param("txId")
	old, err := p.One(r.Context(), r.DB, `SELECT to_jsonb(t)||jsonb_build_object('section',a.section,'net_amount',t.amount-t.gst_amount)
        FROM finance_transactions t LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id
        WHERE t.ranch_id=$1 AND t.id=$2 AND t.deleted_at IS NULL FOR UPDATE OF t`, r.RanchID, id)
	if err != nil {
		return nil, err
	}
	if old["section"] == "LABOUR" && !r.Perms.CanSeeFinanceSensitive() {
		return nil, p.Forbidden()
	}
	if old["status"] != "PENDING_REVIEW" || old["exported_at"] != nil {
		return nil, p.Conflict("TRANSACTION_STATE_CONFLICT")
	}
	account := p.S(old, "account_id")
	tax := p.S(old, "tax_code")
	changed := false
	if _, ok := b["account_id"]; ok {
		next := p.S(b, "account_id")
		if next == "" && status != "PENDING_REVIEW" {
			return nil, p.Validation()
		}
		fallback, err := accountTax(r, next)
		if err != nil {
			return nil, err
		}
		if next != account {
			tax, account, changed = fallback, next, true
		}
	}
	if status == "CONFIRMED" && account == "" {
		return nil, p.Validation()
	}
	if value, ok := b["enterprise_id"]; ok && value != nil {
		var active bool
		if err := r.DB.QueryRow(r.Context(), "SELECT is_active FROM enterprises WHERE ranch_id=$1 AND id=$2", r.RanchID, value).Scan(&active); err != nil || !active {
			return nil, p.NotFound()
		}
	}
	// 保留原始录入口径和手动调整的税额，避免仅改备注或审核时二次加税。
	if b["tax_inclusive"] == nil {
		b["tax_inclusive"] = old["tax_inclusive"]
	}
	if b["amount"] == nil {
		b["amount"] = old["amount"]
		if b["tax_inclusive"] == false {
			b["amount"] = old["net_amount"]
		}
		if !changed && (b["tax_code"] == nil || b["tax_code"] == old["tax_code"]) && b["gst_amount"] == nil {
			b["gst_amount"] = old["gst_amount"]
		}
	}
	a, err := calculateTax(b, tax)
	if err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, `UPDATE finance_transactions SET account_id=NULLIF($3,'')::uuid,
        enterprise_id=CASE WHEN $4::jsonb ? 'enterprise_id' THEN ($4::jsonb->>'enterprise_id')::uuid ELSE enterprise_id END,
        tx_date=coalesce(($4::jsonb->>'tx_date')::date,tx_date), direction=coalesce($4::jsonb->>'direction',direction),
        is_cash=coalesce(($4::jsonb->>'is_cash')::boolean,is_cash),description=coalesce($4::jsonb->>'description',description),
        counterparty=coalesce($4::jsonb->>'counterparty',counterparty),invoice_no=coalesce($4::jsonb->>'invoice_no',invoice_no),
        receipt_photos=coalesce($4::jsonb->'receipt_photos',receipt_photos),
        amount=$5::numeric,tax_code=$6,tax_inclusive=$7,gst_amount=$8::numeric,status=$9,
        reviewed_by=CASE WHEN $9<>'PENDING_REVIEW' THEN $10::uuid END,
        reviewed_at=CASE WHEN $9<>'PENDING_REVIEW' THEN clock_timestamp() END,updated_at=clock_timestamp()
        WHERE ranch_id=$1 AND id=$2 RETURNING `+txJSON, r.RanchID, id, account, p.JSON(b), decimal.New(a.gross, -2).String(), a.code, a.inclusive, decimal.New(a.gst, -2).String(), status, r.Identity.UserID)
}
