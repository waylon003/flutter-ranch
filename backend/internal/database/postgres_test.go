package database

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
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

func TestMigrationsKeepNineTablesAndEnforceTenantConstraints(t *testing.T) {
	databaseURL := os.Getenv("TEST_DATABASE_URL")
	if databaseURL == "" {
		t.Skip("TEST_DATABASE_URL must point to a disposable PostgreSQL test database")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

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
	wantTables := []string{"devices", "flocks", "ranch_members", "ranches", "sheep", "users", "wool_batches", "wool_records", "zones"}
	if err := rows.Err(); err != nil {
		t.Fatal("read migrated tables", err)
	}
	if fmt.Sprint(tableNames) != fmt.Sprint(wantTables) {
		t.Fatalf("migration created tables %v, want exactly the nine contract tables %v", tableNames, wantTables)
	}

	ranchOne := createOwnedRanch(t, ctx, testPool, "one")
	ranchTwo := createOwnedRanch(t, ctx, testPool, "two")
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
