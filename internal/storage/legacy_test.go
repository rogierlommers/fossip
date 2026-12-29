package storage

import (
	"context"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestOpenRefusesToStartEmptyNextToTheOldDatabase(t *testing.T) {
	directory := t.TempDir()
	legacy := filepath.Join(directory, legacyDatabaseName)
	current := filepath.Join(directory, databaseName)

	// The old file itself stays usable when it is configured.
	store, err := Open(context.Background(), legacy, nil)
	if err != nil {
		t.Fatalf("Open(old file) error = %v", err)
	}
	store.Close()

	if _, err := Open(context.Background(), current, nil); err == nil || !strings.Contains(err.Error(), legacy) {
		t.Fatalf("Open() error = %v, want one naming %s", err, legacy)
	}
	if _, err := os.Stat(current); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("a new database was created: %v", err)
	}

	if err := os.Rename(legacy, current); err != nil {
		t.Fatal(err)
	}
	store, err = Open(context.Background(), current, nil)
	if err != nil {
		t.Fatalf("Open(renamed file) error = %v", err)
	}
	store.Close()
}
