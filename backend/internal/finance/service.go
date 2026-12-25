package finance

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/shopspring/decimal"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

type Service struct{ App *p.App }

func (s *Service) Register(g *gin.RouterGroup) {
	a := s.App
	base := "/ranches/:ranchId/finance"
	read := p.PermReq{Module: "finance", MinLevel: "read"}
	write := p.PermReq{Module: "finance", MinLevel: "operate"}
	admin := p.PermReq{Module: "finance", MinLevel: "admin"}
	g.POST(base+"/templates/apply", a.HandlePerm("applyFinanceTemplate", 201, admin, s.apply))
	g.GET(base+"/accounts", a.HandlePerm("", 200, read, s.accounts))
	g.POST(base+"/accounts", a.HandlePerm("createFinanceAccount", 201, admin, s.createAccount))
	g.PATCH(base+"/accounts/:accountId", a.HandlePerm("updateFinanceAccount", 200, admin, s.updateAccount))
	g.DELETE(base+"/accounts/:accountId", a.HandlePerm("", 200, admin, s.deleteAccount))
	g.GET(base+"/plans", a.HandlePerm("", 200, read, s.plans))
	g.POST(base+"/plans", a.HandlePerm("createBudgetPlan", 201, write, s.createPlan))
	g.PATCH(base+"/plans/:planId", a.HandlePerm("updateBudgetPlan", 200, write, s.updatePlan))
	g.PUT(base+"/plans/:planId/lines", a.HandlePerm("saveBudgetLines", 200, write, s.saveLines))
	g.GET(base+"/plans/:planId/lines", a.HandlePerm("", 200, read, s.budgetLines))
	g.GET(base+"/transactions", a.HandlePerm("", 200, read, s.transactions))
	g.POST(base+"/transactions", a.HandlePerm("createFinanceTransaction", 201, write, s.createTransaction))
	g.POST(base+"/transactions/:txId/review", a.HandlePerm("reviewFinanceTransaction", 200, write, s.review))
	g.GET(base+"/reports/operating-bva", a.HandlePerm("", 200, read, s.report))
	g.POST(base+"/receipts/sign-upload", a.HandlePerm("signFinanceReceiptUpload", 201, write, s.signReceiptUpload))
	g.POST(base+"/receipts/:uploadId/complete", a.HandlePerm("completeFinanceReceiptUpload", 200, write, s.completeReceiptUpload))
	g.GET(base+"/transactions/:txId/receipts/:photoId/download", a.HandlePerm("", 200, read, s.downloadReceipt))
}

func (s *Service) accounts(r *p.Request) (any, error) {
	where := "ranch_id=$1"
	if !r.Perms.CanSeeFinanceSensitive() {
		where += " AND section<>'LABOUR'"
	}
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(a) FROM finance_accounts a WHERE "+where+" ORDER BY sort_order,account_code", r.RanchID)
}
func (s *Service) apply(r *p.Request) (any, error) {
	typ := p.S(r.Body, "template")
	if typ != "AU_LIVESTOCK_ONLY" && typ != "AU_MIXED_FARM" {
		return nil, p.Validation()
	}
	if err := p.LockRanch(r.Context(), r.DB, r.RanchID); err != nil {
		return nil, err
	}
	var count int
	if err := r.DB.QueryRow(r.Context(), "SELECT count(*) FROM finance_accounts WHERE ranch_id=$1", r.RanchID).Scan(&count); err != nil {
		return nil, err
	}
	if count > 0 {
		return nil, p.Conflict("TEMPLATE_ALREADY_APPLIED")
	}
	rows := []struct{ code, name, section string }{{"41010", "Wool Sales", "INCOME"}, {"41020", "Sheep Sales", "INCOME"}, {"42020", "Cattle Sales", "INCOME"}, {"43010", "Crop Sales", "INCOME"}, {"51020", "Shearing Adult Sheep", "DIRECT_COST"}, {"51041", "Sheep Drench", "DIRECT_COST"}, {"54141", "Pasture Fertiliser MAP/DAP", "DIRECT_COST"}, {"65010", "Wages Farm Operations", "LABOUR"}, {"65015", "Wages Casual", "LABOUR"}, {"65020", "Superannuation", "LABOUR"}, {"61010", "Fuel and Oil Diesel", "OVERHEAD"}, {"62050", "Repairs Buildings", "OVERHEAD"}}
	for _, v := range rows {
		if typ == "AU_LIVESTOCK_ONLY" && strings.HasPrefix(v.code, "43") {
			continue
		}
		if _, err := r.DB.Exec(r.Context(), "INSERT INTO finance_accounts(ranch_id,account_code,name,section) VALUES($1,$2,$3,$4)", r.RanchID, v.code, v.name, v.section); err != nil {
			return nil, err
		}
	}
	return gin.H{"template": typ, "applied": true}, nil
}
func (s *Service) createAccount(r *p.Request) (any, error) {
	b := r.Body
	if p.S(b, "account_code") == "" || p.S(b, "name") == "" || !validSection(p.S(b, "section")) {
		return nil, p.Validation()
	}
	if !r.Perms.CanSeeFinanceSensitive() && p.S(b, "section") == "LABOUR" {
		return nil, p.Forbidden()
	}
	return p.One(r.Context(), r.DB, `INSERT INTO finance_accounts(ranch_id,parent_id,account_code,name,section,default_is_cash,sort_order) VALUES($1,(NULLIF($2,'')::uuid),$3,$4,$5,coalesce(($6::jsonb->>'default_is_cash')::boolean,true),coalesce(($6::jsonb->>'sort_order')::int,0)) RETURNING to_jsonb(finance_accounts)`, r.RanchID, p.S(b, "parent_id"), p.S(b, "account_code"), p.S(b, "name"), p.S(b, "section"), p.JSON(b))
}
func (s *Service) updateAccount(r *p.Request) (any, error) {
	if !r.Perms.CanSeeFinanceSensitive() {
		var current string
		if err := r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2 FOR UPDATE", r.RanchID, r.C.Param("accountId")).Scan(&current); err != nil {
			return nil, err
		}
		if current == "LABOUR" || p.S(r.Body, "section") == "LABOUR" {
			return nil, p.Forbidden()
		}
	}
	return p.One(r.Context(), r.DB, `UPDATE finance_accounts SET name=coalesce(nullif($3,''),name),section=coalesce(nullif($4,''),section),is_active=coalesce(($5::jsonb->>'is_active')::boolean,is_active),updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(finance_accounts)`, r.RanchID, r.C.Param("accountId"), p.S(r.Body, "name"), p.S(r.Body, "section"), p.JSON(r.Body))
}
func (s *Service) deleteAccount(r *p.Request) (any, error) {
	if !r.Perms.CanSeeFinanceSensitive() {
		var section string
		if err := r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2 FOR UPDATE", r.RanchID, r.C.Param("accountId")).Scan(&section); err != nil {
			return nil, err
		}
		if section == "LABOUR" {
			return nil, p.Forbidden()
		}
	}
	return p.One(r.Context(), r.DB, "UPDATE finance_accounts SET is_active=false,updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(finance_accounts)", r.RanchID, r.C.Param("accountId"))
}
func validSection(v string) bool {
	return v == "INCOME" || v == "DIRECT_COST" || v == "LABOUR" || v == "OVERHEAD"
}
func (s *Service) plans(r *p.Request) (any, error) {
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(b) FROM budget_plans b WHERE ranch_id=$1 ORDER BY fiscal_year_start DESC", r.RanchID)
}
func (s *Service) createPlan(r *p.Request) (any, error) {
	currency, ok := budgetCurrency(r.Body)
	if !ok {
		return nil, p.Validation()
	}
	return p.One(r.Context(), r.DB, `INSERT INTO budget_plans(ranch_id,name,fiscal_year_start,fiscal_year_end,currency) VALUES($1,$2,$3::date,$4::date,$5) RETURNING to_jsonb(budget_plans)`, r.RanchID, p.S(r.Body, "name"), p.S(r.Body, "fiscal_year_start"), p.S(r.Body, "fiscal_year_end"), currency)
}

func (s *Service) updatePlan(r *p.Request) (any, error) {
	if _, ok := r.Body["currency"]; ok {
		currency, valid := budgetCurrency(r.Body)
		if !valid {
			return nil, p.Validation()
		}
		r.Body["currency"] = currency
	}
	return p.One(r.Context(), r.DB, `UPDATE budget_plans SET
		name=coalesce(nullif($3,''),name),
		fiscal_year_start=coalesce(nullif($4,'')::date,fiscal_year_start),
		fiscal_year_end=coalesce(nullif($5,'')::date,fiscal_year_end),
		currency=coalesce(nullif($6,''),currency),updated_at=clock_timestamp()
		WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(budget_plans)`,
		r.RanchID, r.C.Param("planId"), p.S(r.Body, "name"),
		p.S(r.Body, "fiscal_year_start"), p.S(r.Body, "fiscal_year_end"), p.S(r.Body, "currency"))
}

func budgetCurrency(body map[string]any) (string, bool) {
	currency, exists := body["currency"]
	if !exists || currency == nil || currency == "" {
		return "AUD", true
	}
	value, ok := currency.(string)
	if !ok {
		return "", false
	}
	value = strings.ToUpper(strings.TrimSpace(value))
	return value, value == "AUD" || value == "NZD"
}

func (s *Service) budgetLines(r *p.Request) (any, error) {
	query := `SELECT to_jsonb(l) FROM budget_lines l JOIN finance_accounts a ON a.ranch_id=l.ranch_id AND a.id=l.account_id WHERE l.ranch_id=$1 AND l.plan_id=$2`
	if !r.Perms.CanSeeFinanceSensitive() {
		query += ` AND a.section<>'LABOUR'`
	}
	query += ` ORDER BY l.month_date,a.section,a.account_code,l.enterprise_id`
	return p.Many(r.Context(), r.DB, query, r.RanchID, r.C.Param("planId"))
}

// PostgreSQL numeric arithmetic keeps all driver inputs exact and rounds numeric half away from zero to cents.
func (s *Service) saveLines(r *p.Request) (any, error) {
	lines, ok := r.Body["lines"].([]any)
	if !ok || len(lines) > 2000 {
		return nil, p.Validation()
	}
	out := make([]map[string]any, 0, len(lines))
	for _, v := range lines {
		b, ok := v.(map[string]any)
		if !ok {
			return nil, p.Validation()
		}
		params, ok := b["driver_params"].(map[string]any)
		if !ok {
			params = map[string]any{}
		}
		raw, _ := json.Marshal(params)
		calc, driver := p.S(b, "calc_mode"), p.S(b, "driver_type")
		if calc != "FIXED" && calc != "DRIVER" {
			return nil, p.Validation()
		}
		if calc == "FIXED" && (driver != "" || len(params) != 0) {
			return nil, p.Validation()
		}
		if calc == "DRIVER" && !validDriver(driver, params) {
			return nil, p.Validation()
		}
		month, err := time.Parse("2006-01-02", p.S(b, "month_date"))
		if err != nil || month.Day() != 1 {
			return nil, p.Validation()
		}
		var start, end time.Time
		if err := r.DB.QueryRow(r.Context(), "SELECT fiscal_year_start,fiscal_year_end FROM budget_plans WHERE ranch_id=$1 AND id=$2", r.RanchID, r.C.Param("planId")).Scan(&start, &end); err != nil {
			return nil, err
		}
		if month.Before(start) || month.After(end) {
			return nil, p.Validation()
		}
		accountID := p.S(b, "account_id")
		var section string
		if err := r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2 AND is_active", r.RanchID, accountID).Scan(&section); err != nil {
			return nil, p.NotFound()
		}
		if section == "LABOUR" && !r.Perms.CanSeeFinanceSensitive() {
			return nil, p.Forbidden()
		}
		var amount string
		if calc == "FIXED" {
			value, ok := b["budget_amount"].(json.Number)
			if !ok {
				return nil, p.Validation()
			}
			amount = value.String()
		} else {
			value, err := calculate(driver, params)
			if err != nil {
				return nil, p.Validation()
			}
			amount = value.Round(2).StringFixed(2)
		}
		row, err := p.One(r.Context(), r.DB, `WITH pl AS (SELECT fiscal_year_start,fiscal_year_end FROM budget_plans WHERE ranch_id=$1 AND id=$2), calc AS (SELECT round($3::numeric,2) amount) INSERT INTO budget_lines(ranch_id,plan_id,enterprise_id,account_id,month_date,calc_mode,driver_type,driver_params,budget_amount,is_cash,notes) SELECT $1,$2,$4::uuid,$5::uuid,$6::date,$7,NULLIF($8,''),$9::jsonb,calc.amount,coalesce(($10::jsonb->>'is_cash')::boolean,true),coalesce($10::jsonb->>'notes','') FROM pl,calc WHERE $6::date=date_trunc('month',$6::date)::date AND $6::date BETWEEN pl.fiscal_year_start AND pl.fiscal_year_end AND ($7='FIXED' OR $7='DRIVER') ON CONFLICT(ranch_id,plan_id,enterprise_id,account_id,month_date) DO UPDATE SET calc_mode=excluded.calc_mode,driver_type=excluded.driver_type,driver_params=excluded.driver_params,budget_amount=excluded.budget_amount,is_cash=excluded.is_cash,notes=excluded.notes,updated_at=clock_timestamp() RETURNING to_jsonb(budget_lines)`, r.RanchID, r.C.Param("planId"), amount, p.S(b, "enterprise_id"), p.S(b, "account_id"), p.S(b, "month_date"), calc, driver, raw, p.JSON(b))
		if err != nil {
			return nil, err
		}
		out = append(out, row)
	}
	return gin.H{"lines": out}, nil
}
func validDriver(d string, params map[string]any) bool {
	required := map[string][]string{"PER_HEAD_TREATMENT": {"headcount", "unit_price"}, "PER_HA_INPUT": {"area_ha", "rate_per_ha", "unit_price"}, "LABOUR_HOURS": {"hours", "hourly_rate"}, "PERCENT_OF_BASE": {"base_amount", "rate"}}
	keys, ok := required[d]
	if !ok {
		return false
	}
	for _, k := range keys {
		v, ok := params[k]
		if !ok {
			return false
		}
		n, ok := v.(json.Number)
		if !ok {
			return false
		}
		value, err := decimal.NewFromString(n.String())
		if err != nil || value.IsNegative() {
			return false
		}
	}
	for _, k := range []string{"times", "ratio", "freight_per_unit", "application_cost_per_ha", "on_cost_rate", "rate"} {
		if v, ok := params[k]; ok {
			n, ok := v.(json.Number)
			if !ok {
				return false
			}
			value, err := decimal.NewFromString(n.String())
			if err != nil || value.IsNegative() || ((k == "ratio" || k == "rate") && value.GreaterThan(decimal.NewFromInt(1))) {
				return false
			}
		}
	}
	return true
}

func calculate(driver string, params map[string]any) (decimal.Decimal, error) {
	get := func(key, fallback string) (decimal.Decimal, error) {
		v, ok := params[key]
		if !ok {
			return decimal.NewFromString(fallback)
		}
		n, ok := v.(json.Number)
		if !ok {
			return decimal.Zero, fmt.Errorf("%s must be numeric", key)
		}
		return decimal.NewFromString(n.String())
	}
	switch driver {
	case "PER_HEAD_TREATMENT":
		a, e := get("headcount", "0")
		if e != nil {
			return decimal.Zero, e
		}
		b, e := get("times", "1")
		if e != nil {
			return decimal.Zero, e
		}
		c, e := get("ratio", "1")
		if e != nil {
			return decimal.Zero, e
		}
		d, e := get("unit_price", "0")
		return a.Mul(b).Mul(c).Mul(d), e
	case "PER_HA_INPUT":
		a, e := get("area_ha", "0")
		if e != nil {
			return decimal.Zero, e
		}
		b, e := get("rate_per_ha", "0")
		if e != nil {
			return decimal.Zero, e
		}
		c, e := get("unit_price", "0")
		if e != nil {
			return decimal.Zero, e
		}
		d, e := get("freight_per_unit", "0")
		if e != nil {
			return decimal.Zero, e
		}
		f, e := get("application_cost_per_ha", "0")
		return a.Mul(b.Mul(c.Add(d)).Add(f)), e
	case "LABOUR_HOURS":
		a, e := get("hours", "0")
		if e != nil {
			return decimal.Zero, e
		}
		b, e := get("hourly_rate", "0")
		if e != nil {
			return decimal.Zero, e
		}
		c, e := get("on_cost_rate", "0")
		return a.Mul(b).Mul(decimal.NewFromInt(1).Add(c)), e
	case "PERCENT_OF_BASE":
		a, e := get("base_amount", "0")
		if e != nil {
			return decimal.Zero, e
		}
		b, e := get("rate", "0")
		return a.Mul(b), e
	}
	return decimal.Zero, fmt.Errorf("unknown driver")
}

func (s *Service) transactions(r *p.Request) (any, error) {
	where := "t.ranch_id=$1 AND t.deleted_at IS NULL"
	if !r.Perms.CanSeeFinanceSensitive() {
		where += " AND (a.section IS NULL OR a.section<>'LABOUR')"
	}
	return p.Many(r.Context(), r.DB, "SELECT to_jsonb(t) FROM finance_transactions t LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id WHERE "+where+" ORDER BY t.tx_date DESC,t.created_at DESC", r.RanchID)
}
func (s *Service) createTransaction(r *p.Request) (any, error) {
	b := r.Body
	if !validDirection(p.S(b, "direction")) || p.S(b, "tx_date") == "" {
		return nil, p.Validation()
	}
	if account := p.S(b, "account_id"); account != "" {
		var section string
		if err := r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2 AND is_active", r.RanchID, account).Scan(&section); err != nil {
			return nil, p.NotFound()
		}
		if section == "LABOUR" && !r.Perms.CanSeeFinanceSensitive() {
			return nil, p.Forbidden()
		}
	}
	return p.One(r.Context(), r.DB, `INSERT INTO finance_transactions(ranch_id,client_uuid,tx_date,enterprise_id,account_id,direction,amount,is_cash,status,source_type,description,counterparty,invoice_no,receipt_photos,created_by) VALUES($1,NULLIF($2,'')::uuid,$3::date,NULLIF($4,'')::uuid,NULLIF($5,'')::uuid,$6,$7::numeric,coalesce(($8::jsonb->>'is_cash')::boolean,true),'PENDING_REVIEW','MANUAL',coalesce($8::jsonb->>'description',''),coalesce($8::jsonb->>'counterparty',''),coalesce($8::jsonb->>'invoice_no',''),coalesce($8::jsonb->'receipt_photos','[]'),$9::uuid) ON CONFLICT(ranch_id,client_uuid) WHERE client_uuid IS NOT NULL DO UPDATE SET client_uuid=excluded.client_uuid RETURNING to_jsonb(finance_transactions)`, r.RanchID, p.S(b, "client_uuid"), p.S(b, "tx_date"), p.S(b, "enterprise_id"), p.S(b, "account_id"), p.S(b, "direction"), b["amount"], p.JSON(b), r.Identity.UserID)
}
func validDirection(v string) bool { return v == "IN" || v == "OUT" }
func (s *Service) review(r *p.Request) (any, error) {
	action := p.S(r.Body, "status")
	if action != "CONFIRMED" && action != "VOID" {
		return nil, p.Validation()
	}
	var current string
	var account *string
	err := r.DB.QueryRow(r.Context(), "SELECT status,account_id::text FROM finance_transactions WHERE ranch_id=$1 AND id=$2 AND deleted_at IS NULL FOR UPDATE", r.RanchID, r.C.Param("txId")).Scan(&current, &account)
	if err != nil {
		return nil, err
	}
	if current != "PENDING_REVIEW" {
		return nil, p.Conflict("TRANSACTION_STATE_CONFLICT")
	}
	accountValue := account
	if account != nil && !r.Perms.CanSeeFinanceSensitive() {
		var section string
		if err := r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2", r.RanchID, *account).Scan(&section); err != nil {
			return nil, err
		}
		if section == "LABOUR" {
			return nil, p.Forbidden()
		}
	}
	if raw, exists := r.Body["account_id"]; exists {
		value, ok := raw.(string)
		if !ok || !p.ValidUUID(value) {
			return nil, p.Validation()
		}
		var section string
		if err = r.DB.QueryRow(r.Context(), "SELECT section FROM finance_accounts WHERE ranch_id=$1 AND id=$2 AND is_active", r.RanchID, value).Scan(&section); err != nil {
			return nil, p.NotFound()
		}
		if section == "LABOUR" && !r.Perms.CanSeeFinanceSensitive() {
			return nil, p.Forbidden()
		}
		accountValue = &value
	}
	enterpriseValue := (*string)(nil)
	if raw, exists := r.Body["enterprise_id"]; exists {
		value, ok := raw.(string)
		if !ok || !p.ValidUUID(value) {
			return nil, p.Validation()
		}
		var active bool
		if err = r.DB.QueryRow(r.Context(), "SELECT is_active FROM enterprises WHERE ranch_id=$1 AND id=$2", r.RanchID, value).Scan(&active); err != nil || !active {
			return nil, p.NotFound()
		}
		enterpriseValue = &value
	}
	if action == "CONFIRMED" && (accountValue == nil || *accountValue == "") {
		return nil, p.Validation()
	}
	return p.One(r.Context(), r.DB, `UPDATE finance_transactions SET account_id=CASE WHEN $5::boolean THEN $6::uuid ELSE account_id END,enterprise_id=CASE WHEN $7::boolean THEN $8::uuid ELSE enterprise_id END,status=$3,reviewed_by=$4::uuid,reviewed_at=clock_timestamp(),updated_at=clock_timestamp() WHERE ranch_id=$1 AND id=$2 RETURNING to_jsonb(finance_transactions)`, r.RanchID, r.C.Param("txId"), action, r.Identity.UserID, r.Body["account_id"] != nil, accountValue, r.Body["enterprise_id"] != nil, enterpriseValue)
}
func (s *Service) report(r *p.Request) (any, error) {
	plan := r.C.Query("plan_id")
	if !p.ValidUUID(plan) {
		return nil, p.Validation()
	}
	var fiscalStart, fiscalEnd time.Time
	if err := r.DB.QueryRow(r.Context(), "SELECT fiscal_year_start,fiscal_year_end FROM budget_plans WHERE ranch_id=$1 AND id=$2", r.RanchID, plan).Scan(&fiscalStart, &fiscalEnd); err != nil {
		return nil, p.NotFound()
	}
	enterpriseID := r.C.Query("enterprise_id")
	if enterpriseID != "" {
		if !p.ValidUUID(enterpriseID) {
			return nil, p.Validation()
		}
		var active bool
		if err := r.DB.QueryRow(r.Context(), "SELECT is_active FROM enterprises WHERE ranch_id=$1 AND id=$2", r.RanchID, enterpriseID).Scan(&active); err != nil || !active {
			return nil, p.NotFound()
		}
	}
	cashOnly := false
	if raw, ok := r.C.GetQuery("cash_only"); ok {
		parsed, err := strconv.ParseBool(raw)
		if err != nil {
			return nil, p.Validation()
		}
		cashOnly = parsed
	}
	return p.One(r.Context(), r.DB, `WITH pl AS (SELECT fiscal_year_start,fiscal_year_end FROM budget_plans WHERE ranch_id=$1 AND id=$2), months AS (SELECT generate_series(date_trunc('month',fiscal_year_start)::date,date_trunc('month',fiscal_year_end)::date,interval '1 month')::date month_date FROM pl), budget AS (SELECT l.month_date,a.section,sum(l.budget_amount)::numeric amount FROM budget_lines l JOIN finance_accounts a ON a.ranch_id=l.ranch_id AND a.id=l.account_id WHERE l.ranch_id=$1 AND l.plan_id=$2 AND (NULLIF($4,'') IS NULL OR l.enterprise_id=$4::uuid) AND (NOT $5::boolean OR l.is_cash) AND (a.section<>'LABOUR' OR $3::boolean) GROUP BY l.month_date,a.section), actual AS (SELECT date_trunc('month',t.tx_date)::date month_date,a.section,sum(t.amount)::numeric amount FROM finance_transactions t JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id CROSS JOIN pl WHERE t.ranch_id=$1 AND t.status='CONFIRMED' AND t.deleted_at IS NULL AND t.tx_date BETWEEN pl.fiscal_year_start AND pl.fiscal_year_end AND (NULLIF($4,'') IS NULL OR t.enterprise_id=$4::uuid) AND (NOT $5::boolean OR t.is_cash) AND (a.section<>'LABOUR' OR $3::boolean) GROUP BY 1,a.section), data AS (SELECT month_date,'budget'::text kind,section,amount FROM budget UNION ALL SELECT month_date,'actual',section,amount FROM actual), monthly AS (SELECT m.month_date,coalesce(jsonb_object_agg(d.section,d.amount) FILTER(WHERE d.kind='budget'),'{}'::jsonb) budget,coalesce(jsonb_object_agg(d.section,d.amount) FILTER(WHERE d.kind='actual'),'{}'::jsonb) actual,coalesce(sum(CASE WHEN d.kind='actual' AND d.section='INCOME' THEN d.amount WHEN d.kind='actual' THEN -d.amount ELSE 0 END),0)::numeric net FROM months m LEFT JOIN data d ON d.month_date=m.month_date GROUP BY m.month_date), totals AS (SELECT kind,section,sum(amount)::numeric amount FROM data GROUP BY kind,section), summary AS (SELECT coalesce(jsonb_object_agg(section,amount) FILTER(WHERE kind='budget'),'{}'::jsonb) budget,coalesce(jsonb_object_agg(section,amount) FILTER(WHERE kind='actual'),'{}'::jsonb) actual,coalesce(sum(CASE WHEN kind='actual' AND section='INCOME' THEN amount WHEN kind='actual' THEN -amount ELSE 0 END),0)::numeric net FROM totals) SELECT jsonb_build_object('budget',summary.budget,'actual',summary.actual,'months',coalesce((SELECT jsonb_agg(jsonb_build_object('month_date',month_date,'budget',budget,'actual',actual)||CASE WHEN $3 THEN jsonb_build_object('operating_net',round(net,2)) ELSE '{}'::jsonb END ORDER BY month_date) FROM monthly),'[]'::jsonb),'excludes_stock_valuation',true)||CASE WHEN $3 THEN jsonb_build_object('operating_net',round(summary.net,2)) ELSE '{}'::jsonb END FROM summary`, r.RanchID, plan, r.Perms.CanSeeFinanceSensitive(), enterpriseID, cashOnly)
}

type receiptTicket struct {
	UserID, RanchID, UploadID, ContentType, SHA256 string
	ByteSize                                       int64
	ExpiresAt                                      time.Time
}

const maxReceiptBytes = 20 << 20

func (s *Service) signReceiptUpload(r *p.Request) (any, error) {
	contentType, digest, size := p.S(r.Body, "content_type"), p.S(r.Body, "sha256"), p.I(r.Body, "byte_size")
	if contentType != "image/jpeg" && contentType != "image/png" && contentType != "image/webp" {
		return nil, p.Validation()
	}
	raw, err := hex.DecodeString(digest)
	if err != nil || len(raw) != 32 || size < 1 || size > maxReceiptBytes {
		return nil, p.Validation()
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	ticket := receiptTicket{UserID: r.Identity.UserID, RanchID: r.RanchID, UploadID: uuid.NewString(), ContentType: contentType, SHA256: digest, ByteSize: size, ExpiresAt: s.App.Now().Add(24 * time.Hour)}
	url, headers, err := s.App.Storage.PresignPut(r.Context(), "staging/"+ticket.UploadID, contentType, size, digest, 15*time.Minute)
	if err != nil {
		return nil, err
	}
	return gin.H{"upload_id": ticket.UploadID, "upload_url": url, "method": "PUT", "headers": headers, "expires_at": s.App.Now().Add(15 * time.Minute).UTC(), "completion_token": s.App.Sign(ticket)}, nil
}

func receiptKey(ranch, photo string) string { return "verified/finance/" + ranch + "/" + photo }

func (s *Service) completeReceiptUpload(r *p.Request) (any, error) {
	var ticket receiptTicket
	if s.App.Verify(p.S(r.Body, "completion_token"), &ticket) != nil || ticket.UserID != r.Identity.UserID || ticket.RanchID != r.RanchID || ticket.UploadID != r.C.Param("uploadId") || !ticket.ExpiresAt.After(s.App.Now()) {
		return nil, p.NotFound()
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	key := receiptKey(ticket.RanchID, ticket.UploadID)
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()
	if err := p.ValidateObject(ctx, s.App.Storage, "staging/"+ticket.UploadID, key, ticket.ContentType, ticket.ByteSize, ticket.SHA256); err != nil {
		return nil, err
	}
	return gin.H{"photo_id": ticket.UploadID, "object_key": key}, nil
}

func (s *Service) downloadReceipt(r *p.Request) (any, error) {
	txID, photoID := r.C.Param("txId"), r.C.Param("photoId")
	key := receiptKey(r.RanchID, photoID)
	var attached bool
	var section string
	if err := r.DB.QueryRow(r.Context(), "SELECT t.receipt_photos ? $3,coalesce(a.section,'') FROM finance_transactions t LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id WHERE t.ranch_id=$1 AND t.id=$2 AND t.deleted_at IS NULL", r.RanchID, txID, key).Scan(&attached, &section); err != nil || !attached || (section == "LABOUR" && !r.Perms.CanSeeFinanceSensitive()) {
		return nil, p.NotFound()
	}
	if s.App.Storage == nil {
		return nil, apierror.New(503, "OBJECT_STORAGE_UNAVAILABLE", "对象存储未配置。")
	}
	body, _, err := s.App.Storage.Open(r.Context(), key)
	if err != nil {
		return nil, p.NotFound()
	}
	_ = body.Close()
	url, err := s.App.Storage.PresignGet(r.Context(), key, 5*time.Minute)
	if err != nil {
		return nil, err
	}
	return gin.H{"download_url": url, "expires_at": s.App.Now().Add(5 * time.Minute).UTC()}, nil
}
