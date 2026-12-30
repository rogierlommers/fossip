package podcast

import (
	"testing"
	"time"
)

func TestStarterEpisodePicksTheNewestPlayableEpisode(t *testing.T) {
	now := time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)
	at := func(days int) *time.Time { value := now.AddDate(0, 0, days); return &value }
	const audio = "https://example.com/audio.mp3"
	for name, tc := range map[string]struct {
		episodes []ParsedEpisode
		want     string
		ok       bool
	}{
		"newest date wins over feed order": {[]ParsedEpisode{{GUID: "old", PublishedAt: at(-9), EnclosureURL: audio}, {GUID: "new", PublishedAt: at(-1), EnclosureURL: audio}}, "new", true},
		"future date ignored":              {[]ParsedEpisode{{GUID: "future", PublishedAt: at(3), EnclosureURL: audio}, {GUID: "new", PublishedAt: at(-1), EnclosureURL: audio}}, "new", true},
		"no audio ignored":                 {[]ParsedEpisode{{GUID: "text", PublishedAt: at(-1)}, {GUID: "audio", PublishedAt: at(-2), EnclosureURL: audio}}, "audio", true},
		"undated feed uses its first item": {[]ParsedEpisode{{GUID: "first", EnclosureURL: audio}, {GUID: "second", EnclosureURL: audio}}, "first", true},
		"nothing playable":                 {[]ParsedEpisode{{GUID: "text", PublishedAt: at(-1)}}, "", false},
		"empty feed":                       {nil, "", false},
	} {
		t.Run(name, func(t *testing.T) {
			if got, ok := StarterEpisode(tc.episodes, now); got != tc.want || ok != tc.ok {
				t.Fatalf("StarterEpisode() = %q, %v, want %q, %v", got, ok, tc.want, tc.ok)
			}
		})
	}
}
