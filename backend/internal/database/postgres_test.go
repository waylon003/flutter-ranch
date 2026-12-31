package database

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestOpenRejectsMissingAndInvalidConfiguration(t *testing.T) {
	for _, connectionString := range []string{"", "   ", "this-is-not-a-database-url"} {
		pool, err := Open(context.Background(), connectionString)
		if pool != nil || err == nil {
			t.Fatalf("Open(%q) = (%v, %v), want a configuration error", connectionString, pool, err)
		}
		if connectionString != "" && connectionString != "   " && err.Error() == connectionString {
			t.Fatal("connection string leaked in configuration error")
		}
	}
}

func migrationPool(t *testing.T) (context.Context, *pgxpool.Pool) {
	t.Helper()
	databaseURL := os.Getenv("TEST_DATABASE_URL")
	if databaseURL == "" {
		t.Skip("TEST_DATABASE_URL must point to a disposable PostgreSQL test database")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	t.Cleanup(cancel)

	adminPool, err := Open(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(adminPool.Close)

	var random [8]byte
	if _, err := rand.Read(random[:]); err != nil {
		t.Fatal(err)
	}
	schema := "phase2_" + hex.EncodeToString(random[:])
	quotedSchema := pgx.Identifier{schema}.Sanitize()
	if _, err := adminPool.Exec(ctx, "CREATE SCHEMA "+quotedSchema); err != nil {
		t.Fatal("create isolated test schema", err)
	}
	t.Cleanup(func() {
		_, _ = adminPool.Exec(context.Background(), "DROP SCHEMA "+quotedSchema+" CASCADE")
		_, _ = adminPool.Exec(context.Background(), "DELETE FROM _moxton_internal.schema_migrations WHERE schema_name=$1", schema)
	})

	config, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		t.Fatal("parse test database configuration")
	}
	if config.ConnConfig.RuntimeParams == nil {
		config.ConnConfig.RuntimeParams = make(map[string]string)
	}
	config.ConnConfig.RuntimeParams["search_path"] = schema
	testPool, err := pgxpool.NewWithConfig(ctx, config)
	if err != nil {
		t.Fatal("open isolated test schema pool", err)
	}
	t.Cleanup(testPool.Close)
	if err := testPool.Ping(ctx); err != nil {
		t.Fatal("ping isolated test schema", err)
	}
	return ctx, testPool
}

func TestUpgradeRetainsBoundDevicesAndRejectsAmbiguousSN(t *testing.T) {
	ctx, pool := migrationPool(t)
	apply := func(name string) error {
		script, err := migrationFiles.ReadFile("migrations/" + name + ".sql")
		if err != nil {
			t.Fatal(err)
		}
		_, err = pool.Exec(ctx, string(script), pgx.QueryExecModeSimpleProtocol)
		return err
	}
	for _, name := range []string{"000001_core", "000002_batch_history_guard", "000003_camera_sessions"} {
		if err := apply(name); err != nil {
			t.Fatal(err)
		}
	}
	ranch := createOwnedRanch(t, ctx, pool, "upgrade")
	_, err := pool.Exec(ctx, `INSERT INTO devices(ranch_id,device_sn,product_type,name,status,camera_sessions) VALUES
 ($1,'CAM-100','ai_camera','历史','inactive','{"s":{"total":12}}'),
 ($1,'cam-100','ai_camera','误绑','active','{}')`, ranch)
	if err != nil {
		t.Fatal(err)
	}
	assertPostgreSQLConstraint(t, apply("000004_platform_admin"), "23505", "ambiguous active SN")
	var count int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM devices").Scan(&count); err != nil || count != 2 {
		t.Fatal("unexpected data loss", err, count)
	}
	if _, err := pool.Exec(ctx, "DELETE FROM devices WHERE device_sn='cam-100'"); err != nil {
		t.Fatal(err)
	}
	if err := apply("000004_platform_admin"); err != nil {
		t.Fatal(err)
	}
	var ok bool
	if err := pool.QueryRow(ctx, `SELECT unbound_at IS NULL AND status='inactive' AND camera_sessions#>>'{s,total}'='12' FROM devices WHERE device_sn='CAM-100'`).Scan(&ok); err != nil || !ok {
		t.Fatal("device history changed", err)
	}
	_, err = pool.Exec(ctx, `INSERT INTO devices(ranch_id,device_sn,product_type,name) VALUES($1,'cam-100','ai_camera','重复')`, ranch)
	assertPostgreSQLConstraint(t, err, "23505", "inactive bound device still occupies SN")
}

func TestMigrationsKeepContractTablesAndEnforceTenantConstraints(t *testing.T) {
	ctx, testPool := migrationPool(t)
	if err := Migrate(ctx, testPool); err != nil {
		t.Fatal("apply PostgreSQL migrations", err)
	}
	if err := Migrate(ctx, testPool); err != nil {
		t.Fatal("repeat idempotent PostgreSQL migration", err)
	}
	var migrationCount int
	if err := testPool.QueryRow(ctx, "SELECT count(*) FROM _moxton_internal.schema_migrations WHERE schema_name = current_schema() AND version = $1", coreMigrationVersion).Scan(&migrationCount); err != nil || migrationCount != 1 {
		t.Fatalf("recorded core migrations = %d, %v; want one applied version", migrationCount, err)
	}

	rows, err := testPool.Query(ctx, "SELECT tablename FROM pg_catalog.pg_tables WHERE schemaname = current_schema() ORDER BY tablename")
	if err != nil {
		t.Fatal("list migrated business tables", err)
	}
	var tableNames []string
	for rows.Next() {
		var tableName string
		if err := rows.Scan(&tableName); err != nil {
			rows.Close()
			t.Fatal("read migrated table", err)
		}
		tableNames = append(tableNames, tableName)
	}
	rows.Close()
	wantTables := []string{"admin_audit_logs", "admin_users", "app_releases", "budget_lines", "budget_plans", "device_registry", "devices", "enterprises", "farm_inventories", "farm_map_pins", "farm_notes", "farm_task_templates", "farm_tasks", "feedback_tickets", "finance_accounts", "finance_export_batches", "finance_transactions", "fixed_assets", "flocks", "inventory_applications", "inventory_restocks", "legal_documents", "livestock_movements", "ranch_members", "ranches", "sheep", "task_cost_items", "user_identities", "users", "wool_batches", "wool_records", "zones"}
	if err := rows.Err(); err != nil {
		t.Fatal("read migrated tables", err)
	}
	if fmt.Sprint(tableNames) != fmt.Sprint(wantTables) {
		t.Fatalf("migration created tables %v, want contract tables %v", tableNames, wantTables)
	}
	ranchOne := createOwnedRanch(t, ctx, testPool, "one")
	ranchTwo := createOwnedRanch(t, ctx, testPool, "two")
	var currency string
	var fiscalStart int16
	if err := testPool.QueryRow(ctx, "SELECT default_currency, fiscal_year_start_month FROM ranches WHERE id=$1", ranchOne).Scan(&currency, &fiscalStart); err != nil {
		t.Fatal("read V2 ranch defaults", err)
	}
	if currency != "AUD" || fiscalStart != 7 {
		t.Fatalf("V2 ranch defaults = %s/%d, want AUD/7", currency, fiscalStart)
	}
	var zoneTwo string
	if err := testPool.QueryRow(ctx, "INSERT INTO zones (ranch_id, name) VALUES ($1, 'other ranch zone') RETURNING id", ranchTwo).Scan(&zoneTwo); err != nil {
		t.Fatal("insert second tenant zone", err)
	}
	_, err = testPool.Exec(ctx, "INSERT INTO devices (ranch_id, device_sn, product_type, name, zone_id) VALUES ($1, $2, 'wool_analyzer', 'device', $3)", ranchOne, "device-one", zoneTwo)
	assertPostgreSQLConstraint(t, err, "23503", "cross-tenant device zone reference")

	owner := createUser(t, ctx, testPool, "duplicate-owner")
	_, err = testPool.Exec(ctx, "INSERT INTO ranch_members (ranch_id, user_id, role, status) VALUES ($1, $2, 'owner', 'active')", ranchOne, owner)
	assertPostgreSQLConstraint(t, err, "23505", "duplicate active ranch owner")
	var currentOwner string
	if err := testPool.QueryRow(ctx, "SELECT user_id FROM ranch_members WHERE ranch_id = $1 AND role = 'owner'", ranchOne).Scan(&currentOwner); err != nil {
		t.Fatal("get ranch owner", err)
	}
	member := createUser(t, ctx, testPool, "v2-permissions")
	var memberID string
	if err := testPool.QueryRow(ctx, "INSERT INTO ranch_members (ranch_id,user_id,role,status) VALUES ($1,$2,'operator','active') RETURNING id", ranchOne, member).Scan(&memberID); err != nil {
		t.Fatal("insert V2 member", err)
	}
	if _, err := testPool.Exec(ctx, `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, memberID,
		`{"iot":{"level":"operate"},"asset":{"level":"operate"},"task":{"level":"operate","scope":"assigned_only"},"finance":{"level":"none","sensitive":false}}`); err != nil {
		t.Fatal("store valid V2 member permissions", err)
	}
	_, err = testPool.Exec(ctx, `UPDATE ranch_members SET module_perms='{"finance":{"level":"operate","sensitive":"yes"}}'::jsonb WHERE id=$1`, memberID)
	assertPostgreSQLConstraint(t, err, "23514", "invalid V2 module permissions")
	var enterpriseID string
	if err := testPool.QueryRow(ctx, `INSERT INTO enterprises (ranch_id,name,category,unit_basis) VALUES ($1,'Merino Breeding','SHEEP','HEAD') RETURNING id`, ranchOne).Scan(&enterpriseID); err != nil {
		t.Fatal("insert V2 enterprise", err)
	}
	_, err = testPool.Exec(ctx, `INSERT INTO enterprises (ranch_id,name,category,unit_basis) VALUES ($1,'Invalid enterprise','UNKNOWN','HEAD')`, ranchOne)
	assertPostgreSQLConstraint(t, err, "23514", "invalid enterprise category")
	_, err = testPool.Exec(ctx, "DELETE FROM ranch_members WHERE ranch_id = $1 AND user_id = $2", ranchOne, currentOwner)
	assertPostgreSQLConstraint(t, err, "23514", "ranch without an active owner")

	var deviceOne, batchOne, sheepOne string
	if err := testPool.QueryRow(ctx, "INSERT INTO devices (ranch_id, device_sn, product_type, name) VALUES ($1, 'device-records', 'wool_analyzer', 'device') RETURNING id", ranchOne).Scan(&deviceOne); err != nil {
		t.Fatal("insert device for records", err)
	}
	if err := testPool.QueryRow(ctx, "INSERT INTO wool_batches (ranch_id, device_id, source_batch_id, name) VALUES ($1, $2, 1, 'source batch') RETURNING id", ranchOne, deviceOne).Scan(&batchOne); err != nil {
		t.Fatal("insert source batch", err)
	}
	if err := testPool.QueryRow(ctx, "INSERT INTO sheep (ranch_id, animal_id, first_seen_at, last_seen_at) VALUES ($1, '00123', now(), now()) RETURNING id", ranchOne).Scan(&sheepOne); err != nil {
		t.Fatal("insert leading-zero ear tag", err)
	}
	wrongSourceRecordID := "00000000-0000-0000-0000-000000000001"
	wrongSourcePayload := validBoardRecord(wrongSourceRecordID)
	wrongSourcePayload["batch_id"] = 2
	wrongSourceRecord, err := json.Marshal(wrongSourcePayload)
	if err != nil {
		t.Fatal("encode mismatched source fixture", err)
	}
	_, err = testPool.Exec(ctx, "INSERT INTO wool_records (record_id, ranch_id, device_id, batch_id, source_batch_id, sheep_id, animal_id, board_record, availability) VALUES ($5, $1, $2, $3, 2, $4, '00123', $6::jsonb, '{}'::jsonb)", ranchOne, deviceOne, batchOne, sheepOne, wrongSourceRecordID, wrongSourceRecord)
	assertPostgreSQLConstraint(t, err, "23503", "mismatched batch source identifier")
	if _, err := testPool.Exec(ctx, "UPDATE wool_batches SET source_batch_id = 2 WHERE id = $1", batchOne); err == nil {
		t.Fatal("source batch identity was mutable")
	}
	var recordID, photoMetadata string
	if err := testPool.QueryRow(ctx, "SELECT gen_random_uuid()::text").Scan(&recordID); err != nil {
		t.Fatal("create record UUID", err)
	}
	validRecord := validBoardRecord(recordID)
	boardRecord, err := json.Marshal(validRecord)
	if err != nil {
		t.Fatal("encode board record fixture", err)
	}
	if _, err := testPool.Exec(ctx, "INSERT INTO wool_records (record_id, ranch_id, device_id, batch_id, source_batch_id, sheep_id, animal_id, board_record, availability) VALUES ($1, $2, $3, $4, 1, $5, '00123', $6::jsonb, '{}'::jsonb)", recordID, ranchOne, deviceOne, batchOne, sheepOne, boardRecord); err != nil {
		t.Fatal("insert immutable record", err)
	}
	if _, err := testPool.Exec(ctx, "UPDATE wool_records SET board_record = $2::jsonb WHERE record_id = $1", recordID, boardRecord); err != nil {
		t.Fatal("identical immutable record update", err)
	}
	invalidRecord := validBoardRecord(recordID)
	invalidRecord["stats"].(map[string]any)["points"] = 2
	invalidBoardRecord, err := json.Marshal(invalidRecord)
	if err != nil {
		t.Fatal("encode invalid histogram fixture", err)
	}
	_, err = testPool.Exec(ctx, "INSERT INTO wool_records (record_id, ranch_id, device_id, batch_id, source_batch_id, sheep_id, animal_id, board_record, availability) VALUES (gen_random_uuid(), $1, $2, $3, 1, $4, '00123', $5::jsonb, '{}'::jsonb)", ranchOne, deviceOne, batchOne, sheepOne, invalidBoardRecord)
	assertPostgreSQLConstraint(t, err, "23514", "histogram sum differs from points")
	if _, err := testPool.Exec(ctx, "UPDATE wool_records SET board_record = '{\"edited\":true}'::jsonb WHERE record_id = $1", recordID); err == nil {
		t.Fatal("immutable board record was updated")
	}
	if _, err := testPool.Exec(ctx, "UPDATE wool_records SET photos = '[{\"preview\":true}]'::jsonb WHERE record_id = $1", recordID); err != nil {
		t.Fatal("independent photo metadata update failed", err)
	}
	if _, err := testPool.Exec(ctx, "UPDATE wool_records SET availability = '{\"details_available\":true,\"original_count\":1}'::jsonb WHERE record_id = $1", recordID); err != nil {
		t.Fatal("availability snapshot update failed", err)
	}
	if err := testPool.QueryRow(ctx, "SELECT photos::text FROM wool_records WHERE record_id = $1", recordID).Scan(&photoMetadata); err != nil || photoMetadata != "[{\"preview\": true}]" {
		t.Fatalf("photo metadata = %s, %v; want independently updated photo metadata", photoMetadata, err)
	}
	if _, err := testPool.Exec(ctx, "INSERT INTO zones (ranch_id, name, boundary_geojson) VALUES ($1, 'self-intersecting', '{\"type\":\"Polygon\",\"coordinates\":[[[0,0],[2,2],[0,2],[2,0],[0,0]]]}')", ranchOne); err == nil {
		t.Fatal("self-intersecting zone polygon was accepted")
	}
}

func TestV21MovementZoneAndTaskDeleteConstraints(t *testing.T) {
	ctx, pool := migrationPool(t)
	if err := Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	ranch := createOwnedRanch(t, ctx, pool, "v21-movement")
	actor := createUser(t, ctx, pool, "v21-movement-actor")
	var zone, flock, task, movement string
	if err := pool.QueryRow(ctx, "INSERT INTO zones(ranch_id,name) VALUES($1,'A') RETURNING id", ranch).Scan(&zone); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `INSERT INTO flocks(ranch_id,number,name,flock_type,breed,zone_id,quantity,health_status,status)
		VALUES($1,'V21','V21','mixed','Merino',$2,12,'healthy','active') RETURNING id`, ranch, zone).Scan(&flock); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, "INSERT INTO farm_tasks(ranch_id,title) VALUES($1,'Camera count') RETURNING id", ranch).Scan(&task); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `INSERT INTO livestock_movements(ranch_id,flock_id,event_type,event_date,headcount_delta,
		source_ref_type,source_ref_id,source_ref_key,created_by,from_zone_id,to_zone_id,target_task_id)
		VALUES($1,$2,'TRANSFER',current_date,0,'MANUAL',NULL,NULL,$3,$4,$4,$5) RETURNING id`,
		ranch, flock, actor, zone, task).Scan(&movement); err != nil {
		t.Fatal(err)
	}
	_, err := pool.Exec(ctx, "DELETE FROM zones WHERE ranch_id=$1 AND id=$2", ranch, zone)
	assertPostgreSQLConstraint(t, err, "23503", "zone referenced by flock and movement")
	if _, err := pool.Exec(ctx, "DELETE FROM farm_tasks WHERE ranch_id=$1 AND id=$2", ranch, task); err != nil {
		t.Fatal("delete linked task", err)
	}
	var cleared bool
	if err := pool.QueryRow(ctx, "SELECT target_task_id IS NULL FROM livestock_movements WHERE ranch_id=$1 AND id=$2", ranch, movement).Scan(&cleared); err != nil || !cleared {
		t.Fatalf("task delete did not clear only target_task_id: %v", err)
	}
}

func TestFullMigrationUpgradePreservesV1RanchInvitationAndShearingData(t *testing.T) {
	ctx, pool := migrationPool(t)
	if _, err := pool.Exec(ctx, `CREATE TABLE IF NOT EXISTS _moxton_internal.schema_migrations (schema_name text NOT NULL,version text NOT NULL,applied_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(schema_name,version))`); err != nil {
		t.Fatal(err)
	}
	files, err := migrationFiles.ReadDir("migrations")
	if err != nil {
		t.Fatal(err)
	}
	apply := func(file string) {
		t.Helper()
		script, readErr := migrationFiles.ReadFile("migrations/" + file)
		if readErr != nil {
			t.Fatal(readErr)
		}
		if _, execErr := pool.Exec(ctx, string(script), pgx.QueryExecModeSimpleProtocol); execErr != nil {
			t.Fatalf("apply %s: %v", file, execErr)
		}
		version := strings.TrimSuffix(file, ".sql")
		if _, execErr := pool.Exec(ctx, "INSERT INTO _moxton_internal.schema_migrations(schema_name,version) VALUES(current_schema(),$1)", version); execErr != nil {
			t.Fatal(execErr)
		}
	}
	for _, file := range files {
		if !file.IsDir() && strings.HasSuffix(file.Name(), ".sql") && file.Name() < "000013_v2_foundation.sql" {
			apply(file.Name())
		}
	}
	ranch := createOwnedRanch(t, ctx, pool, "full-upgrade")
	invitee := createUser(t, ctx, pool, "full-upgrade-invitee")
	if _, err := pool.Exec(ctx, `INSERT INTO ranch_members(ranch_id,user_id,role,status,invitation_digest,invitation_expires_at) VALUES($1,$2,'viewer','invited',repeat('a',64),now()+interval '7 days')`, ranch, invitee); err != nil {
		t.Fatal(err)
	}
	var device, batch, sheep string
	if err := pool.QueryRow(ctx, `INSERT INTO devices(ranch_id,device_sn,product_type,name) VALUES($1,'V1-UPGRADE-WOOL','wool_analyzer','Legacy wool analyzer') RETURNING id::text`, ranch).Scan(&device); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `INSERT INTO sheep(ranch_id,animal_id,first_seen_at,last_seen_at) VALUES($1,'00123',now(),now()) RETURNING id::text`, ranch).Scan(&sheep); err != nil {
		t.Fatal(err)
	}
	if err := pool.QueryRow(ctx, `INSERT INTO wool_batches(ranch_id,device_id,source_batch_id,name) VALUES($1,$2,1,'V1 historical batch') RETURNING id::text`, ranch, device).Scan(&batch); err != nil {
		t.Fatal(err)
	}
	var record string
	if err := pool.QueryRow(ctx, "SELECT gen_random_uuid()::text").Scan(&record); err != nil {
		t.Fatal(err)
	}
	board, err := json.Marshal(validBoardRecord(record))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO wool_records(record_id,ranch_id,device_id,batch_id,source_batch_id,sheep_id,animal_id,board_record,availability) VALUES($1,$2,$3,$4,1,$5,'00123',$6::jsonb,'{}'::jsonb)`, record, ranch, device, batch, sheep, board); err != nil {
		t.Fatal(err)
	}
	for _, file := range files {
		if !file.IsDir() && strings.HasSuffix(file.Name(), ".sql") && file.Name() >= "000013_v2_foundation.sql" && file.Name() < "000020_v2_2_finance_gst_and_export.sql" {
			apply(file.Name())
		}
	}
	if _, err := pool.Exec(ctx, `WITH account AS (
        INSERT INTO finance_accounts(ranch_id,name,account_code,section)
        VALUES($1,'Wages','600','LABOUR'),($1,'Feed','500','DIRECT_COST') RETURNING id,ranch_id
    ) INSERT INTO finance_transactions(ranch_id,account_id,direction,amount,tx_date,created_by)
        SELECT ranch_id,id,'OUT',110.05,current_date,$2 FROM account`, ranch, invitee); err != nil {
		t.Fatal(err)
	}
	if err := Migrate(ctx, pool); err != nil {
		t.Fatalf("upgrade v2 finance migration: %v", err)
	}
	var retained int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM finance_transactions t JOIN finance_accounts a ON a.id=t.account_id
        WHERE t.ranch_id=$1 AND t.amount=110.05 AND t.gst_amount=0 AND t.tax_inclusive AND t.tax_code='BAS_EXCLUDED'
        AND a.default_tax_code=CASE WHEN a.section='LABOUR' THEN 'BAS_EXCLUDED' ELSE 'GST_10' END`, ranch).Scan(&retained); err != nil || retained != 2 {
		t.Fatalf("legacy finance rows=%d err=%v", retained, err)
	}
	var retainedInvite int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM ranch_members WHERE ranch_id=$1 AND user_id=$2 AND status='invited' AND invitation_digest=repeat('a',64)", ranch, invitee).Scan(&retainedInvite); err != nil || retainedInvite != 1 {
		t.Fatalf("invitation retained=%d err=%v", retainedInvite, err)
	}
	var retainedRecord int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM wool_records WHERE ranch_id=$1 AND record_id=$2 AND animal_id='00123' AND board_record->>'record_id'=$2::text", ranch, record).Scan(&retainedRecord); err != nil || retainedRecord != 1 {
		t.Fatalf("shearing record retained=%d err=%v", retainedRecord, err)
	}
	for _, table := range []string{"enterprises", "fixed_assets", "livestock_movements", "farm_tasks", "task_cost_items", "finance_accounts", "budget_plans", "budget_lines", "finance_transactions"} {
		var exists bool
		if err := pool.QueryRow(ctx, "SELECT to_regclass(current_schema()||'.'||$1) IS NOT NULL", table).Scan(&exists); err != nil || !exists {
			t.Fatalf("migration table %s exists=%t err=%v", table, exists, err)
		}
	}
}

func validBoardRecord(recordID string) map[string]any {
	legacyBins := make([]int, 31)
	legacyBins[0] = 1
	distributionBins := make([]int, 256)
	distributionBins[0] = 1
	return map[string]any{
		"record_id": recordID, "batch_id": 1, "animal_id": "00123", "time": "2026-12-11 10:00:00",
		"measured_at": nil, "mode": 0, "source": 0, "unit": "μm",
		"stats":        map[string]any{"mean": 1, "stddev": 0, "cv": 0, "minimum": 1, "maximum": 1, "median": 1, "points": 1, "bins": legacyBins},
		"distribution": map[string]any{"bin_width_um": 1, "bins": distributionBins},
		"complete":     true, "requested": 1, "captured": 1, "analyzed": 1, "light": nil,
		"comparison_id": "", "comparison_round": 0, "retest_group": nil, "retest_number": 0,
	}
}

func createOwnedRanch(t *testing.T, ctx context.Context, pool *pgxpool.Pool, suffix string) string {
	t.Helper()
	userID := createUser(t, ctx, pool, suffix+"-owner")
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal("begin ranch creation transaction", err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	var ranchID string
	err = tx.QueryRow(ctx, "INSERT INTO ranches (name, state_code, locality, time_zone) VALUES ($1, 'NSW', 'Narrandera', 'Australia/Sydney') RETURNING id", "ranch-"+suffix).Scan(&ranchID)
	if err != nil {
		t.Fatal("insert ranch", err)
	}
	if _, err := tx.Exec(ctx, "INSERT INTO ranch_members (ranch_id, user_id, role, status) VALUES ($1, $2, 'owner', 'active')", ranchID, userID); err != nil {
		t.Fatal("insert active ranch owner", err)
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal("commit ranch creation transaction", err)
	}
	return ranchID
}

func createUser(t *testing.T, ctx context.Context, pool *pgxpool.Pool, suffix string) string {
	t.Helper()
	var userID string
	if err := pool.QueryRow(ctx, "INSERT INTO users (email, password_hash) VALUES ($1, 'test-only-hash') RETURNING id", suffix+"@example.test").Scan(&userID); err != nil {
		t.Fatal("insert user", err)
	}
	return userID
}

func assertPostgreSQLConstraint(t *testing.T, err error, sqlState, description string) {
	t.Helper()
	var postgresError *pgconn.PgError
	if !errors.As(err, &postgresError) || postgresError.Code != sqlState {
		t.Fatalf("%s: got error %v, want PostgreSQL SQLSTATE %s", description, err, sqlState)
	}
}

func TestM1UpgradePreservesSnapshotsAndEnforcesTenantKeys(t *testing.T) {
	ctx, pool := migrationPool(t)
	files, err := migrationFiles.ReadDir("migrations")
	if err != nil {
		t.Fatal(err)
	}
	apply := func(file string) {
		t.Helper()
		script, err := migrationFiles.ReadFile("migrations/" + file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := pool.Exec(ctx, string(script), pgx.QueryExecModeSimpleProtocol); err != nil {
			t.Fatalf("迁移 %s 失败 %v", file, err)
		}
	}
	const migration = "000014_v2_assets.sql"
	for _, file := range files {
		if file.Name() >= migration {
			break
		}
		apply(file.Name())
	}
	ranch := createOwnedRanch(t, ctx, pool, "local")
	other := createOwnedRanch(t, ctx, pool, "foreign")
	insertID := func(query string, args ...any) string {
		t.Helper()
		var id string
		if err := pool.QueryRow(ctx, query+" RETURNING id", args...).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	zone := insertID("INSERT INTO zones(ranch_id,name) VALUES ($1,'West')", ranch)
	flock := insertID(`INSERT INTO flocks(ranch_id,zone_id,number,name,flock_type,breed,quantity,health_status,status,version)
		VALUES ($1,$2,'E','Ewes','mixed','Merino',200,'healthy','active',5)`, ranch, zone)
	enterprise := insertID("INSERT INTO enterprises(ranch_id,name,category,unit_basis) VALUES ($1,'Other','CATTLE','HEAD')", other)
	device := insertID("INSERT INTO devices(ranch_id,device_sn,product_type,name) VALUES ($1,'CAM-1','ai_camera','Counter')", other)
	apply(migration)
	var preserved bool
	if err := pool.QueryRow(ctx, `SELECT z.area_ha IS NULL AND z.land_use='PASTURE' AND z.extra_json='{}'
		AND f.species='SHEEP' AND f.livestock_class='' AND f.quantity=200 AND f.version=5
		FROM flocks f JOIN zones z ON z.id=f.zone_id WHERE f.id=$1`, flock).Scan(&preserved); err != nil || !preserved {
		t.Fatalf("旧分区或存栏快照异常 %v", err)
	}
	_, err = pool.Exec(ctx, "UPDATE zones SET enterprise_id=$1 WHERE id=$2", enterprise, zone)
	assertPostgreSQLConstraint(t, err, "23503", "跨牧场分区业务线")
	_, err = pool.Exec(ctx, "UPDATE flocks SET enterprise_id=$1 WHERE id=$2", enterprise, flock)
	assertPostgreSQLConstraint(t, err, "23503", "跨牧场畜群业务线")
	_, err = pool.Exec(ctx, "INSERT INTO fixed_assets(ranch_id,zone_id,asset_group,name) VALUES ($1,$2,'PLANT','Tractor')", other, zone)
	assertPostgreSQLConstraint(t, err, "23503", "跨牧场固定资产分区")
	actor := createUser(t, ctx, pool, "caller")
	const movement = `INSERT INTO livestock_movements(ranch_id,flock_id,event_type,event_date,headcount_delta,created_by,client_uuid)
		VALUES ($1,$2,'BIRTH',current_date,1,$3,$4)`
	_, err = pool.Exec(ctx, movement, other, flock, actor, nil)
	assertPostgreSQLConstraint(t, err, "23503", "跨牧场异动")
	_, err = pool.Exec(ctx, `INSERT INTO livestock_movements(ranch_id,flock_id,event_type,event_date,headcount_delta,
		created_by,source_ref_type,source_ref_id,source_ref_key) VALUES ($1,$2,'COUNT_ADJUST',current_date,1,$3,'CAMERA_SESSION',$4,'s')`,
		ranch, flock, actor, device)
	assertPostgreSQLConstraint(t, err, "23503", "跨牧场数羊仪")
	const key = "2ad71518-fc65-43d8-9cd7-07931ddc2cea"
	if _, err := pool.Exec(ctx, movement, ranch, flock, actor, key); err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, movement, ranch, flock, actor, key)
	assertPostgreSQLConstraint(t, err, "23505", "重复异动幂等键")
}

func TestHistoricalWoolSourceMigration(t *testing.T) {
	ctx, pool := migrationPool(t)
	if err := Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	id := "8e23c140-3cd1-4b6a-ab76-212f1af95328"
	histogram31 := make([]int, 31)
	histogram31[19] = 1
	histogram256 := make([]int, 256)
	histogram256[9] = 1
	payload := map[string]any{
		"record_id": id, "batch_id": 7, "animal_id": "TMP-1", "time": "2026-12-10 10:12:15", "measured_at": nil,
		"mode": 0, "unit": "μm", "stats": map[string]any{"mean": 19.8, "stddev": 3.2, "cv": 16.16, "minimum": 18, "maximum": 22, "median": 20, "points": 1, "bins": histogram31},
		"distribution": map[string]any{"bin_width_um": 2, "bins": histogram256}, "complete": true, "requested": 1, "captured": 1, "analyzed": 1, "light": nil,
		"comparison_id": "", "comparison_round": 0, "retest_group": nil, "retest_number": 0,
	}
	check := func(want bool) {
		t.Helper()
		data, err := json.Marshal(payload)
		if err != nil {
			t.Fatal(err)
		}
		var got bool
		if err := pool.QueryRow(ctx, "SELECT ranch_board_histograms_valid($1::jsonb,$2::uuid,$3::bigint,$4::text)", string(data), id, 7, "TMP-1").Scan(&got); err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("historical source valid = %v, want %v", got, want)
		}
	}
	check(true)
	payload["source"] = 2
	check(true)
	payload["source"] = 3
	check(false)
	payload["source"] = nil
	check(false)
	payload["source"] = 0
	payload["animal_id"] = "000017"
	check(false)
}

func TestOptionalQuantityUpgrade(t *testing.T) {
	ctx, pool := migrationPool(t)
	// 模拟已应用前八个迁移的库。
	if err := Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	id := createOwnedRanch(t, ctx, pool, "upgrade")
	_, err := pool.Exec(ctx, `ALTER TABLE flocks ALTER COLUMN quantity SET NOT NULL;
 DROP INDEX sheep_current_flock,wool_records_sheep,wool_batches_flock,wool_records_batch;
 DELETE FROM _moxton_internal.schema_migrations WHERE schema_name=current_schema() AND version='000009_optional_flock_quantity'`)
	if err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, `INSERT INTO flocks(ranch_id,number,name,flock_type,breed,quantity,health_status,status)
 SELECT $1,n::text,'A','mixed','Merino',n,'unknown','active' FROM (VALUES (0),(200)) stock(n)`, id)
	if err != nil {
		t.Fatal(err)
	}
	if err := Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	var ok bool
	if err := pool.QueryRow(ctx, "SELECT count(*)=2 AND min(quantity)=0 AND max(quantity)=200 FROM flocks").Scan(&ok); err != nil || !ok {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, "UPDATE flocks SET quantity=NULL WHERE quantity=200"); err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, "UPDATE flocks SET quantity=-1")
	assertPostgreSQLConstraint(t, err, "23514", "负存栏")
}
