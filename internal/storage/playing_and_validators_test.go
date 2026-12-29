package storage

import (
	"context"
	"errors"
	"path/filepath"
	"testing"
	"time"

	"github.com/rogierlommers/fossip/internal/playback"
	"github.com/rogierlommers/fossip/internal/podcast"
)

func TestPlayingAnEpisodeEndsTheStalePlayingMarkOfAnother(t *testing.T) {
	ctx := context.Background()
	store, err := Open(ctx, filepath.Join(t.TempDir(), "fossip.db"), discardLogger())
	if err != nil {
		t.Fatalf("Open() error = %v", err)
	}
	t.Cleanup(func() { store.Close() })
	feed, _, err := store.AddFeed(ctx, "https://example.com/feed.xml")
	if err != nil {
		t.Fatalf("AddFeed() error = %v", err)
	}
	parsed := podcast.ParsedFeed{Title: "Show", Episodes: []podcast.ParsedEpisode{{GUID: "abandoned", Title: "Abandoned"}, {GUID: "next", Title: "Next"}}}
	if err := store.SaveParsedFeed(ctx, feed.ID, parsed, true); err != nil {
		t.Fatalf("SaveParsedFeed() error = %v", err)
	}
	episodes, err := store.EpisodesForFeed(ctx, feed.ID, 10, 0)
	if err != nil {
		t.Fatalf("EpisodesForFeed() error = %v", err)
	}
	ids := map[string]int64{}
	for _, episode := range episodes {
		ids[episode.GUID] = episode.ID
	}
	at := time.Now()
	save := func(guid string, position float64, playing bool) {
		t.Helper()
		at = at.Add(time.Second)
		if _, err := store.SavePlayback(ctx, playback.State{EpisodeID: ids[guid], Position: position, Duration: 60, Playing: playing, ClientUpdatedAt: at}); err != nil {
			t.Fatalf("SavePlayback(%s) error = %v", guid, err)
		}
	}

	// The client playing this one dies and never reports a pause.
	save("abandoned", 20, true)
	// A paused save of another episode says nothing about what is playing.
	save("next", 1, false)
	if current, err := store.CurrentPlayingEpisode(ctx); err != nil || current.GUID != "abandoned" {
		t.Fatalf("CurrentPlayingEpisode() = %q, %v, want the episode still marked as playing", current.GUID, err)
	}

	save("next", 5, true)
	save("next", 10, false)

	if current, err := store.CurrentPlayingEpisode(ctx); !errors.Is(err, ErrNotFound) {
		t.Fatalf("CurrentPlayingEpisode() = %q, %v, want ErrNotFound", current.GUID, err)
	}
	abandoned, err := store.Episode(ctx, ids["abandoned"])
	if err != nil {
		t.Fatalf("Episode() error = %v", err)
	}
	if abandoned.PositionSeconds != 20 {
		t.Errorf("abandoned position = %v, want its progress kept at 20", abandoned.PositionSeconds)
	}
}

func TestNotModifiedKeepsValidatorsTheResponseLeavesOut(t *testing.T) {
	ctx := context.Background()
	store, err := Open(ctx, filepath.Join(t.TempDir(), "fossip.db"), discardLogger())
	if err != nil {
		t.Fatalf("Open() error = %v", err)
	}
	t.Cleanup(func() { store.Close() })
	added, _, err := store.AddFeed(ctx, "https://example.com/feed.xml")
	if err != nil {
		t.Fatalf("AddFeed() error = %v", err)
	}
	if err := store.SaveParsedFeed(ctx, added.ID, podcast.ParsedFeed{Title: "Show", ETag: `"one"`, LastModified: "Mon, 02 Nov 2026 08:00:00 GMT"}, true); err != nil {
		t.Fatalf("SaveParsedFeed() error = %v", err)
	}

	for _, step := range []struct{ etag, lastModified, wantETag, wantLastModified string }{
		{"", "", `"one"`, "Mon, 02 Nov 2026 08:00:00 GMT"},
		{`"two"`, "", `"two"`, "Mon, 02 Nov 2026 08:00:00 GMT"},
		{"", "Tue, 03 Nov 2026 08:00:00 GMT", `"two"`, "Tue, 03 Nov 2026 08:00:00 GMT"},
	} {
		if err := store.MarkFeedNotModified(ctx, added.ID, step.etag, step.lastModified); err != nil {
			t.Fatalf("MarkFeedNotModified() error = %v", err)
		}
		feed, err := store.Feed(ctx, added.ID)
		if err != nil {
			t.Fatalf("Feed() error = %v", err)
		}
		if feed.ETag != step.wantETag || feed.LastModified != step.wantLastModified {
			t.Errorf("after 304 (%q, %q): validators = %q, %q, want %q, %q", step.etag, step.lastModified, feed.ETag, feed.LastModified, step.wantETag, step.wantLastModified)
		}
	}
}
