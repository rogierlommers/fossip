package storage

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/rogierlommers/fossip/internal/podcast"
)

func openStarterStore(t *testing.T) *Store {
	t.Helper()
	store, err := Open(context.Background(), filepath.Join(t.TempDir(), "fossip.db"), discardLogger())
	if err != nil {
		t.Fatalf("Open() error = %v", err)
	}
	t.Cleanup(func() { store.Close() })
	return store
}

func assertStartersWanted(t *testing.T, store *Store, want bool) {
	t.Helper()
	if got, err := store.StarterPodcastsWanted(context.Background()); err != nil || got != want {
		t.Fatalf("StarterPodcastsWanted() = %v, %v, want %v", got, err, want)
	}
}

func TestStarterFeedsAreAddedOnceAndDoNotComeBack(t *testing.T) {
	ctx := context.Background()
	store := openStarterStore(t)
	assertStartersWanted(t, store, true)
	assertStartersWanted(t, store, true) // asking settles nothing by itself
	urls := []string{"https://example.com/a.xml", "https://example.com/b.xml"}
	feeds, err := store.AddStarterFeeds(ctx, urls)
	if err != nil || len(feeds) != 2 || feeds[0].URL != urls[0] {
		t.Fatalf("AddStarterFeeds() = %+v, %v", feeds, err)
	}
	for _, feed := range feeds {
		if err := store.DeleteFeed(ctx, feed.ID); err != nil {
			t.Fatal(err)
		}
	}
	assertStartersWanted(t, store, false)
	if feeds, err := store.AddStarterFeeds(ctx, urls); err != nil || len(feeds) != 0 {
		t.Fatalf("second AddStarterFeeds() = %+v, %v, want none", feeds, err)
	}
}

func TestLibraryWithSubscriptionsNeverGetsStarterFeeds(t *testing.T) {
	ctx := context.Background()
	store := openStarterStore(t)
	own, _, err := store.AddFeed(ctx, "https://example.com/own.xml")
	if err != nil {
		t.Fatal(err)
	}
	if feeds, err := store.AddStarterFeeds(ctx, []string{"https://example.com/a.xml"}); err != nil || len(feeds) != 0 {
		t.Fatalf("AddStarterFeeds() = %+v, %v, want none", feeds, err)
	}
	if err := store.DeleteFeed(ctx, own.ID); err != nil {
		t.Fatal(err)
	}
	assertStartersWanted(t, store, false)
}

func TestOnlyAStarterFeedsFirstRefreshFillsTheInbox(t *testing.T) {
	ctx := context.Background()
	store := openStarterStore(t)
	starters, err := store.AddStarterFeeds(ctx, []string{"https://example.com/starter.xml"})
	if err != nil {
		t.Fatal(err)
	}
	ordinary, _, err := store.AddFeed(ctx, "https://example.com/ordinary.xml")
	if err != nil {
		t.Fatal(err)
	}
	older, newer := time.Now().AddDate(0, 0, -8), time.Now().AddDate(0, 0, -1)
	parsed := podcast.ParsedFeed{Title: "Show", Episodes: []podcast.ParsedEpisode{
		{GUID: "newer", Title: "Newer", PublishedAt: &newer, EnclosureURL: "https://example.com/2.mp3"},
		{GUID: "older", Title: "Older", PublishedAt: &older, EnclosureURL: "https://example.com/1.mp3"},
	}}
	for _, id := range []int64{starters[0].ID, ordinary.ID} {
		if err := store.SaveParsedFeed(ctx, id, parsed, true); err != nil {
			t.Fatal(err)
		}
	}
	inbox, err := store.InboxEpisodes(ctx)
	if err != nil || len(inbox) != 1 || inbox[0].GUID != "newer" || inbox[0].FeedID != starters[0].ID {
		t.Fatalf("inbox = %+v, %v, want the starter feed's newest episode", inbox, err)
	}
}
