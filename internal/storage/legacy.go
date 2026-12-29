package storage

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
)

const (
	databaseName       = "fossip.db"
	legacyDatabaseName = "castdock.db"
)

// rejectLegacyDatabase stops startup when a new database would be created next
// to one from when Fossip was called CastDock: the library would look empty.
// The file is not renamed here, because the old service may still have it open.
func rejectLegacyDatabase(path string) error {
	if filepath.Base(path) != databaseName {
		return nil
	}
	if _, err := os.Stat(path); !errors.Is(err, fs.ErrNotExist) {
		return nil
	}
	legacy := filepath.Join(filepath.Dir(path), legacyDatabaseName)
	if _, err := os.Stat(legacy); err != nil {
		return nil
	}
	return fmt.Errorf("found %s but no %s: stop CastDock and rename the file (with its -wal and -shm files, if present), or set FOSSIP_DATABASE_PATH to the old file", legacy, path)
}
