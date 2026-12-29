package config

import (
	"strings"
	"testing"
)

func TestLoadRejectsSettingsWithTheOldName(t *testing.T) {
	t.Setenv("CASTDOCK_AUTH_PASSWORD", "old-password-value")
	t.Setenv("CASTDOCK_AUTH_USERNAME", "")
	t.Setenv("CASTDOCK_PORT", "tcp://10.0.0.1:8080")

	_, err := Load()
	if err == nil {
		t.Fatal("Load() accepted CASTDOCK_AUTH_PASSWORD")
	}
	message := err.Error()
	if !strings.Contains(message, "CASTDOCK_AUTH_PASSWORD") || !strings.Contains(message, "FOSSIP_") {
		t.Fatalf("error does not explain the rename: %v", err)
	}
	if strings.Contains(message, "old-password-value") || strings.Contains(message, "CASTDOCK_AUTH_USERNAME") || strings.Contains(message, "CASTDOCK_PORT") {
		t.Fatalf("error names a value, an empty setting or CASTDOCK_PORT: %v", err)
	}
}
