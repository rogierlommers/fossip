package config

import (
	"errors"
	"fmt"
	"log/slog"
	"os"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	defaultListenAddr   = "0.0.0.0:8080"
	defaultDatabasePath = "./data/fossip.db"
	defaultRefresh      = time.Hour
	defaultHTTPTimeout  = 20 * time.Second
	defaultMaxFeedBytes = int64(32 << 20)
	defaultMaxOPMLBytes = int64(5 << 20)
	maxStarterPodcasts  = 25
)

// Discovery providers, as resolved from FOSSIP_DISCOVERY_PROVIDER.
const (
	DiscoveryPodcastIndex = "podcastindex"
	DiscoveryApple        = "apple"
	DiscoveryOff          = "off"
)

type Config struct {
	ListenAddr         string
	DatabasePath       string
	RefreshInterval    time.Duration
	HTTPTimeout        time.Duration
	MaxFeedBytes       int64
	MaxOPMLBytes       int64
	MaxOPMLFeeds       int
	RefreshConcurrency int
	AllowPrivateFeeds  bool
	AccessLogEnabled   bool
	AuthUsername       string
	AuthPassword       string
	SessionSecret      string
	SessionTTL         time.Duration
	// AllowedHosts are the host names from FOSSIP_ALLOWED_HOSTS, lower-cased
	// and without a trailing dot; "*" accepts every name.
	AllowedHosts []string
	LogLevel     slog.Level
	// DiscoveryProvider is the resolved directory: podcastindex, apple, or off.
	DiscoveryProvider  string
	PodcastIndexKey    string
	PodcastIndexSecret string
	// StarterPodcasts is how many popular podcasts a new library starts with;
	// zero adds none.
	StarterPodcasts int
}

func Load() (Config, error) {
	cfg := Config{
		ListenAddr:         envOrDefault("FOSSIP_LISTEN_ADDR", defaultListenAddr),
		DatabasePath:       envOrDefault("FOSSIP_DATABASE_PATH", defaultDatabasePath),
		RefreshInterval:    defaultRefresh,
		HTTPTimeout:        defaultHTTPTimeout,
		MaxFeedBytes:       defaultMaxFeedBytes,
		MaxOPMLBytes:       defaultMaxOPMLBytes,
		MaxOPMLFeeds:       500,
		RefreshConcurrency: 4,
		SessionTTL:         30 * 24 * time.Hour,
		LogLevel:           slog.LevelInfo,
	}

	var errs []error
	if cfg.ListenAddr == "" {
		errs = append(errs, errors.New("FOSSIP_LISTEN_ADDR must not be empty"))
	}
	if cfg.DatabasePath == "" {
		errs = append(errs, errors.New("FOSSIP_DATABASE_PATH must not be empty"))
	}

	parseDurationEnv("FOSSIP_REFRESH_INTERVAL", &cfg.RefreshInterval, true, &errs)
	parseDurationEnv("FOSSIP_HTTP_TIMEOUT", &cfg.HTTPTimeout, false, &errs)
	parseDurationEnv("FOSSIP_SESSION_TTL", &cfg.SessionTTL, false, &errs)
	parsePositiveInt64Env("FOSSIP_MAX_FEED_BYTES", &cfg.MaxFeedBytes, &errs)
	parsePositiveInt64Env("FOSSIP_MAX_OPML_BYTES", &cfg.MaxOPMLBytes, &errs)
	if raw, ok := os.LookupEnv("FOSSIP_MAX_OPML_FEEDS"); ok {
		value, err := strconv.Atoi(raw)
		if err != nil || value < 1 {
			errs = append(errs, fmt.Errorf("FOSSIP_MAX_OPML_FEEDS must be a positive integer"))
		} else {
			cfg.MaxOPMLFeeds = value
		}
	}
	if raw, ok := os.LookupEnv("FOSSIP_REFRESH_CONCURRENCY"); ok {
		value, err := strconv.Atoi(raw)
		if err != nil || value < 1 || value > 32 {
			errs = append(errs, fmt.Errorf("FOSSIP_REFRESH_CONCURRENCY must be between 1 and 32"))
		} else {
			cfg.RefreshConcurrency = value
		}
	}

	if raw := strings.TrimSpace(os.Getenv("FOSSIP_STARTER_PODCASTS")); raw != "" {
		value, err := strconv.Atoi(raw)
		if err != nil || value < 0 || value > maxStarterPodcasts {
			errs = append(errs, fmt.Errorf("FOSSIP_STARTER_PODCASTS must be between 0 and %d", maxStarterPodcasts))
		} else {
			cfg.StarterPodcasts = value
		}
	}

	if raw, ok := os.LookupEnv("FOSSIP_ALLOW_PRIVATE_FEEDS"); ok {
		value, err := strconv.ParseBool(raw)
		if err != nil {
			errs = append(errs, fmt.Errorf("FOSSIP_ALLOW_PRIVATE_FEEDS: %w", err))
		} else {
			cfg.AllowPrivateFeeds = value
		}
	}
	if raw, ok := os.LookupEnv("FOSSIP_ACCESS_LOG_ENABLED"); ok {
		value, err := strconv.ParseBool(raw)
		if err != nil {
			errs = append(errs, fmt.Errorf("FOSSIP_ACCESS_LOG_ENABLED: %w", err))
		} else {
			cfg.AccessLogEnabled = value
		}
	}
	cfg.AuthUsername = strings.TrimSpace(os.Getenv("FOSSIP_AUTH_USERNAME"))
	cfg.AuthPassword = os.Getenv("FOSSIP_AUTH_PASSWORD")
	cfg.SessionSecret = os.Getenv("FOSSIP_SESSION_SECRET")
	if (cfg.AuthUsername == "") != (cfg.AuthPassword == "") {
		errs = append(errs, errors.New("FOSSIP_AUTH_USERNAME and FOSSIP_AUTH_PASSWORD must either both be set or both be empty"))
	}
	if documentationPlaceholder(cfg.AuthPassword) {
		errs = append(errs, errors.New("FOSSIP_AUTH_PASSWORD is still the sample value from the documentation; choose your own password"))
	}
	if documentationPlaceholder(cfg.SessionSecret) {
		errs = append(errs, errors.New("FOSSIP_SESSION_SECRET is still the sample value from the documentation; generate one, for example with: openssl rand -base64 48"))
	}
	if cfg.SessionSecret != "" && len(cfg.SessionSecret) < 32 {
		errs = append(errs, errors.New("FOSSIP_SESSION_SECRET must contain at least 32 bytes"))
	}
	if cfg.AuthenticationEnabled() && cfg.SessionSecret == "" {
		errs = append(errs, errors.New("FOSSIP_SESSION_SECRET is required when authentication is enabled"))
	}

	allowedHosts, err := parseAllowedHosts(os.Getenv("FOSSIP_ALLOWED_HOSTS"))
	if err != nil {
		errs = append(errs, err)
	}
	cfg.AllowedHosts = allowedHosts

	cfg.PodcastIndexKey = strings.TrimSpace(os.Getenv("FOSSIP_PODCASTINDEX_KEY"))
	cfg.PodcastIndexSecret = strings.TrimSpace(os.Getenv("FOSSIP_PODCASTINDEX_SECRET"))
	podcastIndexConfigured := cfg.PodcastIndexKey != "" && cfg.PodcastIndexSecret != ""
	if (cfg.PodcastIndexKey == "") != (cfg.PodcastIndexSecret == "") {
		errs = append(errs, errors.New("FOSSIP_PODCASTINDEX_KEY and FOSSIP_PODCASTINDEX_SECRET must either both be set or both be empty"))
	}
	switch provider := strings.ToLower(envOrDefault("FOSSIP_DISCOVERY_PROVIDER", "auto")); provider {
	case "", "auto":
		cfg.DiscoveryProvider = DiscoveryApple
		if podcastIndexConfigured {
			cfg.DiscoveryProvider = DiscoveryPodcastIndex
		}
	case DiscoveryPodcastIndex:
		cfg.DiscoveryProvider = provider
		if !podcastIndexConfigured {
			errs = append(errs, errors.New("FOSSIP_DISCOVERY_PROVIDER=podcastindex requires FOSSIP_PODCASTINDEX_KEY and FOSSIP_PODCASTINDEX_SECRET"))
		}
	case DiscoveryApple, DiscoveryOff:
		cfg.DiscoveryProvider = provider
	default:
		errs = append(errs, errors.New("FOSSIP_DISCOVERY_PROVIDER must be auto, podcastindex, apple, or off"))
	}

	if raw, ok := os.LookupEnv("FOSSIP_LOG_LEVEL"); ok {
		switch strings.ToLower(strings.TrimSpace(raw)) {
		case "debug":
			cfg.LogLevel = slog.LevelDebug
		case "info":
			cfg.LogLevel = slog.LevelInfo
		case "warn":
			cfg.LogLevel = slog.LevelWarn
		case "error":
			cfg.LogLevel = slog.LevelError
		default:
			errs = append(errs, fmt.Errorf("FOSSIP_LOG_LEVEL must be debug, info, warn, or error"))
		}
	}

	return cfg, errors.Join(errs...)
}

func (c Config) AuthenticationEnabled() bool {
	return c.AuthUsername != "" && c.AuthPassword != ""
}

// HostCheckEnabled reports whether the server must refuse requests whose Host
// header is neither an IP address, a local-only name, nor in AllowedHosts.
// Without authentication the check is what stops a DNS-rebinding page from
// reading the library, so it is on unless "*" turns it off. With
// authentication the session cookie already binds a browser to the real
// host, so the check applies only when hosts were listed.
func (c Config) HostCheckEnabled() bool {
	if slices.Contains(c.AllowedHosts, "*") {
		return false
	}
	return len(c.AllowedHosts) > 0 || !c.AuthenticationEnabled()
}

// parseAllowedHosts reads a comma-separated list of host names. IP addresses
// need no entry, so anything that is not a plain name (a scheme, a port, a
// wildcard pattern) is a mistake worth stopping startup for.
func parseAllowedHosts(raw string) ([]string, error) {
	var hosts []string
	for _, item := range strings.Split(raw, ",") {
		host := strings.TrimSuffix(strings.ToLower(strings.TrimSpace(item)), ".")
		if host == "" {
			continue
		}
		if host != "*" && !validHostName(host) {
			return nil, errors.New("FOSSIP_ALLOWED_HOSTS must be a comma-separated list of host names without scheme, port, or wildcards, or * to accept every host")
		}
		if !slices.Contains(hosts, host) {
			hosts = append(hosts, host)
		}
	}
	return hosts, nil
}

func validHostName(host string) bool {
	for _, label := range strings.Split(host, ".") {
		if label == "" {
			return false
		}
		for _, character := range label {
			switch {
			case character >= 'a' && character <= 'z', character >= '0' && character <= '9', character == '-', character == '_':
			default:
				return false
			}
		}
	}
	return true
}

func envOrDefault(name, fallback string) string {
	if value, ok := os.LookupEnv(name); ok {
		return strings.TrimSpace(value)
	}
	return fallback
}

func parseDurationEnv(name string, target *time.Duration, allowZero bool, errs *[]error) {
	raw, ok := os.LookupEnv(name)
	if !ok {
		return
	}
	value, err := time.ParseDuration(raw)
	if err != nil || value < 0 || (!allowZero && value == 0) {
		*errs = append(*errs, fmt.Errorf("%s must be a valid %sduration", name, map[bool]string{true: "non-negative ", false: "positive "}[allowZero]))
		return
	}
	*target = value
}

func parsePositiveInt64Env(name string, target *int64, errs *[]error) {
	raw, ok := os.LookupEnv(name)
	if !ok {
		return
	}
	value, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || value <= 0 {
		*errs = append(*errs, fmt.Errorf("%s must be a positive integer", name))
		return
	}
	*target = value
}

// documentationPlaceholder reports whether a secret is a sample value copied
// from the documentation: everyone can read those, so running with one is
// running with a public password or session secret. It covers the current
// "replace-with-" samples and the ones earlier READMEs showed, which passed
// the length check.
func documentationPlaceholder(value string) bool {
	normalized := strings.ToLower(strings.TrimSpace(value))
	switch normalized {
	case "change-me", "changeme", "output of: openssl rand -base64 48":
		return true
	}
	return strings.HasPrefix(normalized, "replace-with-")
}
