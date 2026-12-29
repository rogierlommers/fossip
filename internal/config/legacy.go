package config

import (
	"fmt"
	"os"
	"strings"
)

// legacySettings are the settings from when Fossip was called CastDock, without
// their CASTDOCK_ prefix. BIND_ADDRESS and DATA_DIR are Compose-only; Compose
// passes them on so that they are noticed too. PORT is left out: Docker links
// and Kubernetes set CASTDOCK_PORT themselves for a service of that name.
var legacySettings = []string{
	"LISTEN_ADDR", "DATABASE_PATH", "REFRESH_INTERVAL", "REFRESH_CONCURRENCY",
	"HTTP_TIMEOUT", "MAX_FEED_BYTES", "MAX_OPML_BYTES", "MAX_OPML_FEEDS",
	"ALLOW_PRIVATE_FEEDS", "LOG_LEVEL", "ACCESS_LOG_ENABLED",
	"AUTH_USERNAME", "AUTH_PASSWORD", "SESSION_SECRET", "SESSION_TTL",
	"ALLOWED_HOSTS", "DISCOVERY_PROVIDER", "PODCASTINDEX_KEY", "PODCASTINDEX_SECRET",
	"BIND_ADDRESS", "DATA_DIR",
}

// rejectLegacySettings stops startup when a setting still has its old name.
// Ignoring it would be dangerous: a server whose credentials are not read runs
// without authentication. The error names the settings, never their values.
func rejectLegacySettings() error {
	var found []string
	for _, name := range legacySettings {
		if os.Getenv("CASTDOCK_"+name) != "" {
			found = append(found, "CASTDOCK_"+name)
		}
	}
	if len(found) == 0 {
		return nil
	}
	return fmt.Errorf("CastDock is now called Fossip; rename the CASTDOCK_ prefix to FOSSIP_ in: %s", strings.Join(found, ", "))
}
