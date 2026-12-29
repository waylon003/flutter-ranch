package finance

import (
	"strconv"

	p "moxton-ranch/backend/internal/platform"
)

func bvaArgs(r *p.Request) ([]any, error) {
	plan := r.C.Query("plan_id")
	if !p.ValidUUID(plan) {
		return nil, p.Validation()
	}
	if err := p.Ref(r, "budget_plans", plan); err != nil {
		return nil, err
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
	return []any{r.RanchID, plan, r.Perms.CanSeeFinanceSensitive(), enterpriseID, cashOnly}, nil
}

// 报表与导出共用财年、业务线、现金口径及权限过滤。
const bvaData = `WITH pl AS (
    SELECT fiscal_year_start,fiscal_year_end FROM budget_plans WHERE ranch_id=$1 AND id=$2
), months AS (
    SELECT generate_series(date_trunc('month',fiscal_year_start)::date,date_trunc('month',fiscal_year_end)::date,interval '1 month')::date month_date FROM pl
), accounts AS (
    SELECT id,section,account_code,name FROM finance_accounts WHERE ranch_id=$1 AND (section<>'LABOUR' OR $3::boolean)
), entries AS (
    SELECT l.month_date,l.account_id,'budget'::text kind,sum(l.budget_amount) amount
    FROM budget_lines l JOIN months m USING(month_date)
    WHERE l.ranch_id=$1 AND l.plan_id=$2 AND (NULLIF($4,'') IS NULL OR l.enterprise_id=NULLIF($4,'')::uuid)
      AND (NOT $5::boolean OR l.is_cash) GROUP BY 1,2
    UNION ALL
    SELECT date_trunc('month',t.tx_date)::date,t.account_id,'actual',sum(t.amount-t.gst_amount)
    FROM finance_transactions t CROSS JOIN pl
    WHERE t.ranch_id=$1 AND t.status='CONFIRMED' AND t.deleted_at IS NULL AND t.tx_date BETWEEN pl.fiscal_year_start AND pl.fiscal_year_end
      AND (NULLIF($4,'') IS NULL OR t.enterprise_id=NULLIF($4,'')::uuid) AND (NOT $5::boolean OR t.is_cash)
    GROUP BY 1,2
)`

func (s *Service) report(r *p.Request) (any, error) {
	args, err := bvaArgs(r)
	if err != nil {
		return nil, err
	}
	return p.One(r.Context(), r.DB, bvaData+`, data AS (
        SELECT month_date,kind,section,sum(amount) amount FROM entries JOIN accounts ON id=account_id GROUP BY 1,2,3
    ), totals AS (
        SELECT month_date,kind,section,sum(amount) amount FROM data GROUP BY GROUPING SETS ((month_date,kind,section),(kind,section))
    ), reports AS (
        SELECT m.month_date,jsonb_build_object(
            'budget',coalesce(jsonb_object_agg(section,amount) FILTER(WHERE kind='budget'),'{}'::jsonb),
            'actual',coalesce(jsonb_object_agg(section,amount) FILTER(WHERE kind='actual'),'{}'::jsonb))
            || CASE WHEN $3 THEN jsonb_build_object('operating_net',round(coalesce(sum(
                CASE WHEN section='INCOME' THEN amount ELSE -amount END) FILTER(WHERE kind='actual'),0),2))
                ELSE '{}'::jsonb END body
        FROM (SELECT month_date FROM months UNION ALL SELECT NULL::date) m
        LEFT JOIN totals t ON t.month_date IS NOT DISTINCT FROM m.month_date
        GROUP BY m.month_date
    )
    SELECT body||jsonb_build_object('tax_basis','EX_GST','excludes_stock_valuation',true,
        'months',(SELECT jsonb_agg(body||jsonb_build_object('month_date',month_date) ORDER BY month_date)
            FROM reports WHERE month_date IS NOT NULL)) FROM reports WHERE month_date IS NULL`, args...)
}

func (s *Service) exportBVA(r *p.Request) (any, error) {
	args, err := bvaArgs(r)
	if err != nil {
		return nil, err
	}
	rows, err := r.DB.Query(r.Context(), bvaData+`, detail AS (
        SELECT m.month_date,a.section,a.account_code,a.name,
            coalesce(sum(amount) FILTER(WHERE kind='budget'),0) budget,
            coalesce(sum(amount) FILTER(WHERE kind='actual'),0) actual
        FROM months m CROSS JOIN accounts a LEFT JOIN entries e ON e.month_date=m.month_date AND e.account_id=a.id
        GROUP BY 1,2,3,4
    ), lines AS (
        SELECT month_date,section,account_code,name,sum(budget) budget,sum(actual) actual
        FROM detail GROUP BY GROUPING SETS ((month_date,section,account_code,name),(month_date,section))
        UNION ALL
        SELECT month_date,'operating_net',NULL,NULL,
            sum(CASE WHEN section='INCOME' THEN budget ELSE -budget END),
            sum(CASE WHEN section='INCOME' THEN actual ELSE -actual END)
        FROM detail WHERE $3 GROUP BY 1
    )
    SELECT to_char(month_date,'YYYY-MM'),section,coalesce(account_code,''),coalesce(name,''),
        round(budget,2)::text,round(actual,2)::text,
        round(CASE WHEN section IN ('INCOME','operating_net') THEN actual-budget ELSE budget-actual END,2)::text
    FROM lines ORDER BY month_date,section,account_code`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	file := newExport("BVA_CSV", "Month,Section,AccountCode,AccountName,Budget,Actual (Ex-GST),Variance")
	for rows.Next() {
		var month, section, code, name, budget, actual, variance string
		if err := rows.Scan(&month, &section, &code, &name, &budget, &actual, &variance); err != nil {
			return nil, err
		}
		file.add(month, section, safeText(code), safeText(name), budget, actual, variance)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return file.finish(r, map[string]any{"plan_id": args[1], "enterprise_id": args[3], "cash_only": args[4]}, nil)
}
