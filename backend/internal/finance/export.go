package finance

import (
	"bytes"
	"encoding/csv"
	"strconv"
	"strings"
	"time"

	"github.com/shopspring/decimal"
	p "moxton-ranch/backend/internal/platform"
)

const generalHeader = "Date,Direction,Status,Enterprise,AccountCode,AccountName,Section,Counterparty,InvoiceNo,SourceType,TaxCode,NetAmount,GSTAmount,GrossAmount,IsCash,ReceiptCount,ExportBatchID,Description"
const xeroHeader = "*ContactName,EmailAddress,POAddressLine1,POCity,PORegion,POPostalCode,POCountry,*InvoiceNumber,*InvoiceDate,*DueDate,Total,InventoryItemCode,*Description,*Quantity,*UnitAmount,*AccountCode,*TaxType,TaxAmount,TrackingName1,TrackingOption1,Currency,Direction"

func safeText(v string) string {
	if v != "" && strings.ContainsRune("=+-@\t\r\n", rune(v[0])) {
		return "'" + v
	}
	return v
}

func xeroTax(direction, code string) string {
	if code == "BAS_EXCLUDED" {
		return "BAS Excluded"
	}
	suffix := "Expenses"
	if direction == "IN" {
		suffix = "Income"
	}
	if code == "GST_FREE" {
		return "GST Free " + suffix
	}
	return "GST on " + suffix
}

type exportFile struct {
	id, format string
	count      int
	gross, gst decimal.Decimal
	buf        bytes.Buffer
	csv        *csv.Writer
}

func newExport(format, header string) *exportFile {
	f := &exportFile{id: p.ID(), format: format}
	f.buf.WriteString("\xef\xbb\xbf")
	f.csv = csv.NewWriter(&f.buf)
	_ = f.csv.Write(strings.Split(header, ","))
	return f
}
func (f *exportFile) add(fields ...string) {
	_ = f.csv.Write(fields)
	f.count++
}

func (f *exportFile) finish(r *p.Request, filters map[string]any, markIDs []string) (any, error) {
	f.csv.Flush()
	if err := f.csv.Error(); err != nil {
		return nil, err
	}
	name := strings.ToLower(strings.TrimSuffix(f.format, "_CSV")) + "-" + f.id + ".csv"
	filters["sensitive"] = r.Perms.CanSeeFinanceSensitive()
	_, err := r.DB.Exec(r.Context(), `INSERT INTO finance_export_batches
        (id,ranch_id,format,file_name,row_count,total_gross,total_gst,filters,marked_exported,created_by)
        VALUES($1,$2,$3,$4,$5,$6::numeric,$7::numeric,$8::jsonb,$9,$10)`,
		f.id, r.RanchID, f.format, name, f.count, f.gross.String(), f.gst.String(), p.JSON(filters), len(markIDs) > 0, r.Identity.UserID)
	if err != nil {
		return nil, err
	}
	if len(markIDs) > 0 {
		tag, err := r.DB.Exec(r.Context(), `UPDATE finance_transactions SET exported_at=now(),export_batch_id=$2
            WHERE ranch_id=$1 AND id=ANY($3::uuid[])`, r.RanchID, f.id, markIDs)
		if err != nil {
			return nil, err
		}
		if tag.RowsAffected() != int64(len(markIDs)) {
			return nil, p.Conflict("TRANSACTION_STATE_CONFLICT")
		}
	}
	return p.CSVFile{Name: name, BatchID: f.id, Data: f.buf.Bytes()}, nil
}

func (s *Service) exportTransactions(r *p.Request) (any, error) {
	b := r.Body
	format := p.S(b, "format")
	header := generalHeader
	if format == "XERO_CSV" {
		header = xeroHeader
	} else if format != "GENERAL_CSV" {
		return nil, p.Validation()
	}
	status := p.S(b, "status")
	if status == "" {
		status = "CONFIRMED"
	}
	mark, onlyNew := b["mark_exported"] != false, b["only_unexported"] != false
	if mark && !r.Perms.Allows(p.PermReq{Module: "finance", MinLevel: "operate"}) {
		return nil, p.Forbidden()
	}
	from, to, enterprise := p.S(b, "date_from"), p.S(b, "date_to"), p.S(b, "enterprise_id")
	if from != "" && to != "" && from > to {
		return nil, p.Validation()
	}
	if enterprise != "" {
		if err := p.Ref(r, "enterprises", enterprise); err != nil {
			return nil, err
		}
	}
	// 默认仅导出已审核流水。ALL 包含待审核，不包含已作废的流水。
	rows, err := r.DB.Query(r.Context(), `SELECT t.id::text,t.tx_date,t.direction,t.status,coalesce(e.name,''),
        coalesce(a.account_code,''),coalesce(a.name,''),coalesce(a.section,''),t.counterparty,t.invoice_no,
        t.source_type,t.tax_code,t.amount::text,t.gst_amount::text,t.is_cash,jsonb_array_length(t.receipt_photos),t.description
        FROM finance_transactions t LEFT JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id
        LEFT JOIN enterprises e ON e.ranch_id=t.ranch_id AND e.id=t.enterprise_id
        WHERE t.ranch_id=$1 AND t.deleted_at IS NULL AND (a.section IS DISTINCT FROM 'LABOUR' OR $2)
        AND (t.status=$3 OR ($3='ALL' AND t.status<>'VOID'))
        AND (NOT $4 OR t.exported_at IS NULL)
        AND (NULLIF($5,'') IS NULL OR t.tx_date>=NULLIF($5,'')::date)
        AND (NULLIF($6,'') IS NULL OR t.tx_date<=NULLIF($6,'')::date)
        AND (NULLIF($7,'') IS NULL OR t.enterprise_id=NULLIF($7,'')::uuid)
        ORDER BY t.tx_date,t.id FOR UPDATE OF t`, r.RanchID, r.Perms.CanSeeFinanceSensitive(), status, onlyNew, from, to, enterprise)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	file := newExport(format, header)
	var ids []string
	for rows.Next() {
		var id, dir, state, ent, code, name, section, party, invoice, source, tax, gross, gst, desc string
		var date time.Time
		var cash bool
		var receipts int
		if err := rows.Scan(&id, &date, &dir, &state, &ent, &code, &name, &section, &party, &invoice, &source, &tax, &gross, &gst, &cash, &receipts, &desc); err != nil {
			return nil, err
		}
		amount, err := decimal.NewFromString(gross)
		if err != nil {
			return nil, err
		}
		duty, err := decimal.NewFromString(gst)
		if err != nil {
			return nil, err
		}
		file.gross = file.gross.Add(amount)
		file.gst = file.gst.Add(duty)
		net := amount.Sub(duty).StringFixed(2)
		if mark {
			ids = append(ids, id)
		}
		if format == "XERO_CSV" {
			day := date.Format("02/01/2006")
			if invoice == "" {
				invoice = "MOX-" + id
			}
			if desc == "" {
				desc = name
			}
			file.add(safeText(party), "", "", "", "", "", "", safeText(invoice), day, day, gross, "", safeText(desc), "1", net, safeText(code), xeroTax(dir, tax), gst, "Enterprise", safeText(ent), "AUD", dir)
		} else {
			file.add(date.Format("2006-01-02"), dir, state, safeText(ent), safeText(code), safeText(name), section, safeText(party), safeText(invoice), source, tax, net, gst, gross, strconv.FormatBool(cash), strconv.Itoa(receipts), file.id, safeText(desc))
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	b["status"], b["only_unexported"], b["mark_exported"] = status, onlyNew, mark
	return file.finish(r, b, ids)
}

// 隐藏含敏感口径的历史批次，避免通过行数、合计或撤销操作反推出工资。
const visibleBatch = `($2::boolean OR (b.filters->>'sensitive'='false' AND NOT EXISTS (
    SELECT 1 FROM finance_transactions t JOIN finance_accounts a ON a.ranch_id=t.ranch_id AND a.id=t.account_id
    WHERE t.ranch_id=b.ranch_id AND t.export_batch_id=b.id AND a.section='LABOUR')))`

func (s *Service) batches(r *p.Request) (any, error) {
	limit, cur, err := p.Page(r)
	if err != nil {
		return nil, err
	}
	items, err := p.Many(r.Context(), r.DB, `SELECT to_jsonb(b) FROM finance_export_batches b
        WHERE b.ranch_id=$1 AND `+visibleBatch+` AND created_at<=$3
        AND (NULLIF($4,'') IS NULL OR (created_at,id)<($5,NULLIF($4,'')::uuid))
        ORDER BY created_at DESC,id DESC LIMIT $6`, r.RanchID, r.Perms.CanSeeFinanceSensitive(), cur.Snapshot, cur.LastID, cur.LastTime, limit+1)
	if err != nil {
		return nil, err
	}
	return p.PageResponse(r, items, limit, cur, "id", "created_at"), nil
}

func (s *Service) revert(r *p.Request) (any, error) {
	id := r.C.Param("exportBatchId")
	batch, err := p.One(r.Context(), r.DB, `UPDATE finance_export_batches b SET reverted_at=now()
        WHERE ranch_id=$1 AND `+visibleBatch+` AND id=$3 AND marked_exported AND reverted_at IS NULL RETURNING to_jsonb(b)`,
		r.RanchID, r.Perms.CanSeeFinanceSensitive(), id)
	if err != nil {
		return nil, err
	}
	_, err = r.DB.Exec(r.Context(), `UPDATE finance_transactions SET exported_at=NULL,export_batch_id=NULL WHERE ranch_id=$1 AND export_batch_id=$2`, r.RanchID, id)
	return batch, err
}
