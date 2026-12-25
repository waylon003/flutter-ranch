package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadEnvPathDoesNotOverwriteProcessEnvironment(t *testing.T) {
	t.Setenv("ENV_FILE_TEST_EXISTING", "process")
	path := filepath.Join(t.TempDir(), ".env")
	if err := os.WriteFile(path, []byte("# comment\nENV_FILE_TEST_EXISTING=file\nENV_FILE_TEST_ADDED=\"hello world\"\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := loadEnvPath(path); err != nil {
		t.Fatal(err)
	}
	if got := os.Getenv("ENV_FILE_TEST_EXISTING"); got != "process" {
		t.Fatalf("existing environment overwritten: %q", got)
	}
	if got := os.Getenv("ENV_FILE_TEST_ADDED"); got != "hello world" {
		t.Fatalf("file value not loaded: %q", got)
	}
}

func TestLoadEnvFileUsesConfiguredPathFirst(t *testing.T) {
	path := filepath.Join(t.TempDir(), "custom.env")
	if err := os.WriteFile(path, []byte("ENV_FILE_TEST_FROM_FILE=custom\n"), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("ENV_FILE", path)
	t.Setenv("ENV_FILE_TEST_FROM_FILE", "")
	loadEnvFile()
	if got := os.Getenv("ENV_FILE_TEST_FROM_FILE"); got != "" {
		t.Fatalf("system environment was overwritten: %q", got)
	}
	if _, err := os.Stat(path); err != nil { t.Fatalf("configured env path was not used: %v", err) }
}
