package database

import (
	"context"
	"embed"
	"errors"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/000001_core.sql
var migrationFiles embed.FS

const coreMigrationVersion = "000001_core"

func Open(ctx context.Context, databaseURL string) (*pgxpool.Pool, error) {
	if strings.TrimSpace(databaseURL) == "" {
		return nil, errors.New("DATABASE_URL is required")
	}
	config, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		return nil, errors.New("DATABASE_URL must be a valid PostgreSQL connection string")
	}
	pool, err := pgxpool.NewWithConfig(ctx, config)
	if err != nil {
		return nil, errors.New("could not initialize PostgreSQL connection pool")
	}
	pingContext, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	if err := pool.Ping(pingContext); err != nil {
		pool.Close()
		return nil, errors.New("could not connect to PostgreSQL")
	}
	return pool, nil
}

func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	sql, err := migrationFiles.ReadFile("migrations/000001_core.sql")
	if err != nil {
		return errors.New("could not read PostgreSQL migration")
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return errors.New("could not begin PostgreSQL migration")
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx, "SELECT pg_advisory_xact_lock(1297043028, 1)"); err != nil {
		return errors.New("could not acquire PostgreSQL migration lock")
	}
	var schema string
	if err := tx.QueryRow(ctx, "SELECT current_schema()").Scan(&schema); err != nil || schema == "" {
		return errors.New("could not determine PostgreSQL migration schema")
	}
	if _, err := tx.Exec(ctx, "CREATE SCHEMA IF NOT EXISTS _moxton_internal"); err != nil {
		return errors.New("could not create PostgreSQL migration metadata schema")
	}
	if _, err := tx.Exec(ctx, `CREATE TABLE IF NOT EXISTS _moxton_internal.schema_migrations (
		schema_name text NOT NULL,
		version text NOT NULL,
		applied_at timestamptz NOT NULL DEFAULT now(),
		PRIMARY KEY (schema_name, version)
	)`); err != nil {
		return errors.New("could not initialize PostgreSQL migration metadata")
	}
	var alreadyApplied bool
	if err := tx.QueryRow(ctx, "SELECT EXISTS (SELECT 1 FROM _moxton_internal.schema_migrations WHERE schema_name = $1 AND version = $2)", schema, coreMigrationVersion).Scan(&alreadyApplied); err != nil {
		return errors.New("could not check PostgreSQL migration state")
	}
	if alreadyApplied {
		if err := tx.Commit(ctx); err != nil {
			return errors.New("could not close PostgreSQL migration transaction")
		}
		return nil
	}
	if _, err := tx.Exec(ctx, string(sql), pgx.QueryExecModeSimpleProtocol); err != nil {
		var postgresError *pgconn.PgError
		if errors.As(err, &postgresError) {
			return errors.New("PostgreSQL core migration failed with SQLSTATE " + postgresError.Code + " at byte " + strconv.FormatInt(int64(postgresError.Position), 10))
		}
		return errors.New("PostgreSQL core migration failed")
	}
	if _, err := tx.Exec(ctx, "INSERT INTO _moxton_internal.schema_migrations (schema_name, version) VALUES ($1, $2)", schema, coreMigrationVersion); err != nil {
		return errors.New("could not record PostgreSQL migration state")
	}
	if err := tx.Commit(ctx); err != nil {
		return errors.New("could not commit PostgreSQL migration")
	}
	return nil
}
