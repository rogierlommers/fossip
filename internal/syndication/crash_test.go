package syndication

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rogierlommers/fossip/internal/podcast"
)

const crashTestFeed = `<?xml version="1.0"?><rss version="2.0"><channel><title>Fine</title><item><guid>1</guid><title>One</title></item></channel></rss>`

// crashingTransport panics on the calling goroutine, as a parser would, for
// hosts named "crash" and answers others with a small feed.
type crashingTransport struct{ value any }

func (t crashingTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	if request.URL.Hostname() == "crash.example" {
		panic(t.value)
	}
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(crashTestFeed)), ContentLength: -1, Request: request}, nil
}

func crashingFetcher(value any) *Fetcher {
	fetcher := NewFetcher(time.Second, 1<<20, true)
	replace := func(http.RoundTripper) http.RoundTripper { return crashingTransport{value} }
	fetcher.WrapTransports(TransportWrappers{Feed: replace, Media: replace})
	return fetcher
}

type crashRepository struct {
	mu        sync.Mutex
	feeds     []podcast.Feed
	crashSave int64
	saved     map[int64]bool
	errors    map[int64]error
}

func (r *crashRepository) AddFeed(context.Context, string) (podcast.Feed, bool, error) {
	return podcast.Feed{}, false, errors.New("not used")
}
func (r *crashRepository) Feed(_ context.Context, id int64) (podcast.Feed, error) {
	for _, feed := range r.feeds {
		if feed.ID == id {
			return feed, nil
		}
	}
	return podcast.Feed{}, errors.New("not found")
}
func (r *crashRepository) ListFeeds(context.Context) ([]podcast.Feed, error) { return r.feeds, nil }
func (r *crashRepository) SaveParsedFeed(_ context.Context, id int64, _ podcast.ParsedFeed, _ bool) error {
	if id == r.crashSave {
		var none []int
		_ = none[id]
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.saved[id] = true
	return nil
}
func (r *crashRepository) MarkFeedError(_ context.Context, id int64, err error) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.errors[id] = err
	return nil
}
func (r *crashRepository) MarkFeedNotModified(context.Context, int64, string, string) error {
	return nil
}

func TestACrashOnOneFeedFailsOnlyThatFeed(t *testing.T) {
	repository := &crashRepository{
		feeds: []podcast.Feed{
			{ID: 1, URL: "https://crash.example/feed?token=secret"},
			{ID: 2, URL: "https://fine.example/feed"},
			{ID: 3, URL: "https://fine.example/crashes-while-saving"},
			{ID: 4, URL: "https://fine.example/other"},
		},
		crashSave: 3, saved: map[int64]bool{}, errors: map[int64]error{},
	}
	var logs bytes.Buffer
	service := NewService(context.Background(), repository, crashingFetcher("bad feed https://crash.example/feed?token=secret"), slog.New(slog.NewTextHandler(&logs, nil)), 1)

	result := service.RefreshAll(context.Background())

	if result.Refreshed != 2 || result.Failed != 2 {
		t.Fatalf("RefreshAll() = %+v, want 2 refreshed and 2 failed", result)
	}
	if !repository.saved[2] || !repository.saved[4] {
		t.Errorf("saved = %v, want the feeds after a crash refreshed too", repository.saved)
	}
	for _, id := range []int64{1, 3} {
		if !errors.Is(repository.errors[id], errCrashed) {
			t.Errorf("feed %d error = %v, want errCrashed", id, repository.errors[id])
		}
	}
	if output := logs.String(); strings.Contains(output, "secret") {
		t.Errorf("log exposes the feed token: %s", output)
	} else if !strings.Contains(output, "index out of range") || !strings.Contains(output, "stack=") {
		t.Errorf("log lacks the cause or the stack: %s", output)
	}
	if again := service.RefreshAll(context.Background()); again.Busy {
		t.Error("a crash left the library refresh marked as running")
	}
}

// crashingChapterRepository panics when the chapters of one episode are saved.
type crashingChapterRepository struct {
	*fakeChapterRepository
	crashSave int64
}

func (r *crashingChapterRepository) SaveEpisodeChapters(ctx context.Context, target podcast.ChapterTarget, source podcast.ChapterSource, chapters []podcast.Chapter) (bool, error) {
	if target.EpisodeID == r.crashSave {
		panic("crash while saving")
	}
	return r.fakeChapterRepository.SaveEpisodeChapters(ctx, target, source, chapters)
}

type chapterFetcherFunc func(podcast.ChapterTarget) []podcast.Chapter

func (f chapterFetcherFunc) FetchChapters(_ context.Context, target podcast.ChapterTarget) (podcast.ChapterSource, []podcast.Chapter, error) {
	return podcast.ChapterSourceID3, f(target), nil
}

func TestACrashOnOneEpisodesChaptersCountsAsAFailedLookup(t *testing.T) {
	repository := &crashingChapterRepository{newFakeChapterRepository(pendingTarget(1), pendingTarget(2), pendingTarget(3)), 2}
	repository.pending = []int64{1, 2, 3}
	fetcher := chapterFetcherFunc(func(target podcast.ChapterTarget) []podcast.Chapter {
		if target.EpisodeID == 1 {
			panic("crash while reading")
		}
		return []podcast.Chapter{{Title: "Intro"}}
	})
	service := NewChapterService(context.Background(), repository, fetcher, slog.New(slog.NewTextHandler(io.Discard, nil)))

	service.drain(context.Background())

	for _, id := range []int64{1, 2} {
		if failures := repository.failures[id]; len(failures) != 1 || failures[0] == nil {
			t.Errorf("episode %d failures = %v, want one with a retry time", id, failures)
		}
	}
	if len(repository.saved[3]) != 1 {
		t.Errorf("episode 3 chapters = %v, want the episodes after a crash looked up too", repository.saved[3])
	}
}
