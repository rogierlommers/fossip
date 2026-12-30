package config

import (
	"slices"
	"strings"
	"testing"
	"time"
)

func TestLoadDefaults(t *testing.T) {
	for _, name := range []string{
		"FOSSIP_LISTEN_ADDR", "FOSSIP_DATABASE_PATH", "FOSSIP_REFRESH_INTERVAL",
		"FOSSIP_HTTP_TIMEOUT", "FOSSIP_MAX_FEED_BYTES", "FOSSIP_MAX_OPML_BYTES",
		"FOSSIP_MAX_OPML_FEEDS", "FOSSIP_REFRESH_CONCURRENCY", "FOSSIP_ALLOW_PRIVATE_FEEDS", "FOSSIP_ACCESS_LOG_ENABLED", "FOSSIP_LOG_LEVEL",
		"FOSSIP_AUTH_USERNAME", "FOSSIP_AUTH_PASSWORD", "FOSSIP_SESSION_SECRET", "FOSSIP_SESSION_TTL",
	} {
		t.Setenv(name, "")
	}
	// An explicitly empty value is invalid for required strings, so restore those
	// defaults by testing only variables whose absence has different semantics.
	t.Setenv("FOSSIP_LISTEN_ADDR", defaultListenAddr)
	t.Setenv("FOSSIP_DATABASE_PATH", defaultDatabasePath)
	t.Setenv("FOSSIP_REFRESH_INTERVAL", defaultRefresh.String())
	t.Setenv("FOSSIP_HTTP_TIMEOUT", defaultHTTPTimeout.String())
	t.Setenv("FOSSIP_MAX_FEED_BYTES", "10485760")
	t.Setenv("FOSSIP_MAX_OPML_BYTES", "5242880")
	t.Setenv("FOSSIP_MAX_OPML_FEEDS", "500")
	t.Setenv("FOSSIP_REFRESH_CONCURRENCY", "4")
	t.Setenv("FOSSIP_ALLOW_PRIVATE_FEEDS", "false")
	t.Setenv("FOSSIP_ACCESS_LOG_ENABLED", "false")
	t.Setenv("FOSSIP_AUTH_USERNAME", "")
	t.Setenv("FOSSIP_AUTH_PASSWORD", "")
	t.Setenv("FOSSIP_SESSION_SECRET", "")
	t.Setenv("FOSSIP_SESSION_TTL", "720h")
	t.Setenv("FOSSIP_LOG_LEVEL", "info")

	cfg, err := Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if cfg.RefreshInterval != time.Hour || cfg.HTTPTimeout != 20*time.Second {
		t.Fatalf("unexpected durations: %+v", cfg)
	}
	if cfg.AuthenticationEnabled() || cfg.SessionTTL != 30*24*time.Hour {
		t.Fatalf("unexpected authentication defaults: %+v", cfg)
	}
}

func TestLoadRequiresBothAuthenticationCredentials(t *testing.T) {
	t.Setenv("FOSSIP_AUTH_USERNAME", "listener")
	t.Setenv("FOSSIP_AUTH_PASSWORD", "")
	if _, err := Load(); err == nil {
		t.Fatal("Load() expected incomplete authentication error")
	}
}

func TestLoadRequiresStrongSessionSecretWhenAuthenticationIsEnabled(t *testing.T) {
	t.Setenv("FOSSIP_AUTH_USERNAME", "listener")
	t.Setenv("FOSSIP_AUTH_PASSWORD", "password")
	t.Setenv("FOSSIP_SESSION_SECRET", "")
	if _, err := Load(); err == nil {
		t.Fatal("Load() expected missing session-secret validation error")
	}

	t.Setenv("FOSSIP_SESSION_SECRET", "short")
	if _, err := Load(); err == nil {
		t.Fatal("Load() expected session-secret validation error")
	}

	t.Setenv("FOSSIP_SESSION_SECRET", "0123456789abcdef0123456789abcdef")
	if _, err := Load(); err != nil {
		t.Fatalf("Load() with valid session secret error = %v", err)
	}
}

func TestLoadRejectsInvalidValues(t *testing.T) {
	t.Setenv("FOSSIP_HTTP_TIMEOUT", "0")
	t.Setenv("FOSSIP_MAX_FEED_BYTES", "-1")
	t.Setenv("FOSSIP_LOG_LEVEL", "verbose")
	t.Setenv("FOSSIP_ACCESS_LOG_ENABLED", "sometimes")
	if _, err := Load(); err == nil {
		t.Fatal("Load() expected validation error")
	}
}

func TestLoadReadsStarterPodcasts(t *testing.T) {
	for raw, want := range map[string]int{"": 0, "0": 0, "10": 10, " 25 ": 25} {
		t.Setenv("FOSSIP_STARTER_PODCASTS", raw)
		if cfg, err := Load(); err != nil || cfg.StarterPodcasts != want {
			t.Errorf("%q: StarterPodcasts = %d, %v, want %d", raw, cfg.StarterPodcasts, err, want)
		}
	}
	for _, raw := range []string{"-1", "26", "true", "ten"} {
		t.Setenv("FOSSIP_STARTER_PODCASTS", raw)
		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "FOSSIP_STARTER_PODCASTS") {
			t.Errorf("%q: Load() error = %v, want one naming the setting", raw, err)
		}
	}
}

func TestDefaultFeedLimitAllowsLargePodcastFeeds(t *testing.T) {
	if defaultMaxFeedBytes != 32<<20 {
		t.Fatalf("defaultMaxFeedBytes = %d, want %d", defaultMaxFeedBytes, 32<<20)
	}
}

func TestLoadResolvesDiscoveryProvider(t *testing.T) {
	cases := []struct {
		name, provider, key, secret, want string
		wantErr                           bool
	}{
		{name: "auto without keys falls back to Apple", provider: "", want: DiscoveryApple},
		{name: "explicit auto with keys uses Podcast Index", provider: "auto", key: "k", secret: "s", want: DiscoveryPodcastIndex},
		{name: "apple stays apple even with keys", provider: "Apple", key: "k", secret: "s", want: DiscoveryApple},
		{name: "off", provider: "off", want: DiscoveryOff},
		{name: "podcastindex with keys", provider: "podcastindex", key: "k", secret: "s", want: DiscoveryPodcastIndex},
		{name: "podcastindex without keys", provider: "podcastindex", wantErr: true},
		{name: "key without secret", provider: "auto", key: "k", wantErr: true},
		{name: "secret without key", provider: "apple", secret: "s", wantErr: true},
		{name: "unknown provider", provider: "spotify", wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("FOSSIP_DISCOVERY_PROVIDER", tc.provider)
			t.Setenv("FOSSIP_PODCASTINDEX_KEY", tc.key)
			t.Setenv("FOSSIP_PODCASTINDEX_SECRET", tc.secret)
			cfg, err := Load()
			if tc.wantErr {
				if err == nil {
					t.Fatalf("Load() error = nil, want error (provider %q)", cfg.DiscoveryProvider)
				}
				return
			}
			if err != nil {
				t.Fatalf("Load() error = %v", err)
			}
			if cfg.DiscoveryProvider != tc.want {
				t.Fatalf("DiscoveryProvider = %q, want %q", cfg.DiscoveryProvider, tc.want)
			}
		})
	}
}

func TestLoadReadsAllowedHosts(t *testing.T) {
	cases := []struct {
		name, raw string
		want      []string
		wantErr   bool
	}{
		{name: "unset", raw: "", want: nil},
		{name: "names are trimmed, lower-cased and deduplicated", raw: " Podcasts.Example.com , nas.lan., podcasts.example.com,", want: []string{"podcasts.example.com", "nas.lan"}},
		{name: "every host", raw: "*", want: []string{"*"}},
		{name: "scheme", raw: "https://podcasts.example.com", wantErr: true},
		{name: "port", raw: "podcasts.example.com:8080", wantErr: true},
		{name: "wildcard pattern", raw: "*.example.com", wantErr: true},
		{name: "empty label", raw: "podcasts..example.com", wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("FOSSIP_ALLOWED_HOSTS", tc.raw)
			cfg, err := Load()
			if tc.wantErr {
				if err == nil {
					t.Fatalf("Load() error = nil, want error (hosts %q)", cfg.AllowedHosts)
				}
				return
			}
			if err != nil {
				t.Fatalf("Load() error = %v", err)
			}
			if !slices.Equal(cfg.AllowedHosts, tc.want) {
				t.Fatalf("AllowedHosts = %q, want %q", cfg.AllowedHosts, tc.want)
			}
		})
	}
}

func TestHostCheckIsOnWithoutAuthenticationOrWithListedHosts(t *testing.T) {
	cases := []struct {
		name          string
		authenticated bool
		hosts         string
		want          bool
	}{
		{name: "no authentication, no hosts", want: true},
		{name: "no authentication, listed hosts", hosts: "podcasts.example.com", want: true},
		{name: "no authentication, every host", hosts: "*", want: false},
		{name: "authentication, no hosts", authenticated: true, want: false},
		{name: "authentication, listed hosts", authenticated: true, hosts: "podcasts.example.com", want: true},
		{name: "authentication, every host", authenticated: true, hosts: "podcasts.example.com,*", want: false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("FOSSIP_AUTH_USERNAME", "")
			t.Setenv("FOSSIP_AUTH_PASSWORD", "")
			t.Setenv("FOSSIP_SESSION_SECRET", "")
			if tc.authenticated {
				t.Setenv("FOSSIP_AUTH_USERNAME", "listener")
				t.Setenv("FOSSIP_AUTH_PASSWORD", "password")
				t.Setenv("FOSSIP_SESSION_SECRET", "0123456789abcdef0123456789abcdef")
			}
			t.Setenv("FOSSIP_ALLOWED_HOSTS", tc.hosts)
			cfg, err := Load()
			if err != nil {
				t.Fatalf("Load() error = %v", err)
			}
			if got := cfg.HostCheckEnabled(); got != tc.want {
				t.Fatalf("HostCheckEnabled() = %t, want %t", got, tc.want)
			}
		})
	}
}

// The documentation's sample secrets are public, and the older ones were long
// enough to pass the length check.
func TestLoadRejectsTheDocumentationSampleSecrets(t *testing.T) {
	const goodSecret = "0123456789abcdef0123456789abcdef"
	for name, test := range map[string]struct{ password, secret, want string }{
		"earlier sample password": {"change-me", goodSecret, "FOSSIP_AUTH_PASSWORD is still the sample value"},
		"sample password":         {"replace-with-your-password", goodSecret, "FOSSIP_AUTH_PASSWORD is still the sample value"},
		"sample password, cased":  {" Change-Me ", goodSecret, "FOSSIP_AUTH_PASSWORD is still the sample value"},
		"earlier sample secret":   {"a real password", "output of: openssl rand -base64 48", "FOSSIP_SESSION_SECRET is still the sample value"},
		"sample secret":           {"a real password", "replace-with-the-output-of: openssl rand -base64 48", "FOSSIP_SESSION_SECRET is still the sample value"},
	} {
		t.Run(name, func(t *testing.T) {
			t.Setenv("FOSSIP_AUTH_USERNAME", "me")
			t.Setenv("FOSSIP_AUTH_PASSWORD", test.password)
			t.Setenv("FOSSIP_SESSION_SECRET", test.secret)
			_, err := Load()
			if err == nil || !strings.Contains(err.Error(), test.want) {
				t.Fatalf("Load() error = %v, want %q", err, test.want)
			}
			if strings.Contains(err.Error(), strings.TrimSpace(test.password)) || strings.Contains(err.Error(), test.secret) {
				t.Fatalf("Load() error repeats the configured value: %v", err)
			}
		})
	}

	t.Setenv("FOSSIP_AUTH_USERNAME", "me")
	t.Setenv("FOSSIP_AUTH_PASSWORD", "a real password that mentions change-me")
	t.Setenv("FOSSIP_SESSION_SECRET", goodSecret)
	if _, err := Load(); err != nil {
		t.Fatalf("Load() with real values error = %v", err)
	}
}
