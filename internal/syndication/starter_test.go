package syndication

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/rogierlommers/fossip/internal/podcast"
)

// starterRepository records what was added on top of the import fake.
type starterRepository struct {
	importRepository
	settled bool
	added   []string
}

func (r *starterRepository) StarterPodcastsWanted(context.Context) (bool, error) {
	return !r.settled, nil
}

func (r *starterRepository) AddStarterFeeds(ctx context.Context, urls []string) ([]podcast.Feed, error) {
	r.settled = true
	r.added = urls
	var feeds []podcast.Feed
	for _, rawURL := range urls {
		feed, _, err := r.AddFeed(ctx, rawURL)
		if err != nil {
			return nil, err
		}
		feeds = append(feeds, feed)
	}
	return feeds, nil
}

func starterFeedServer(t *testing.T) string {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, `<rss version="2.0"><channel><title>Show</title></channel></rss>`)
	}))
	t.Cleanup(server.Close)
	return server.URL
}

func withStarterDelays(t *testing.T, delays ...time.Duration) {
	t.Helper()
	previous := starterRetryDelays
	starterRetryDelays = delays
	t.Cleanup(func() { starterRetryDelays = previous })
}

func TestStarterPodcastsTakeTheFirstUsableChartEntries(t *testing.T) {
	base := starterFeedServer(t)
	repository := &starterRepository{}
	service := NewService(context.Background(), repository, NewFetcher(5*time.Second, 1<<20, true), slog.New(slog.DiscardHandler), 2)
	service.StartStarterPodcasts(repository, func(context.Context) ([]string, error) {
		return []string{base + "/one", "", "ftp://example.com/feed", base + "/one/", base + "/two", base + "/three"}, nil
	}, 2)
	service.WaitForRefreshes()

	if len(repository.added) != 2 || repository.added[0] != base+"/one" || repository.added[1] != base+"/two" {
		t.Fatalf("added = %v, want /one and /two", repository.added)
	}
	progress, ok := service.ImportStatus()
	if !ok || progress.State != ImportCompleted || progress.Total != 2 || progress.Refreshed != 2 || progress.Failed != 0 {
		t.Fatalf("progress = %+v", progress)
	}
}

func TestStarterPodcastsRetryAChartThatFailsOrCrashes(t *testing.T) {
	withStarterDelays(t, time.Millisecond, time.Millisecond)
	base := starterFeedServer(t)
	repository := &starterRepository{}
	service := NewService(context.Background(), repository, NewFetcher(5*time.Second, 1<<20, true), slog.New(slog.DiscardHandler), 2)
	attempts := 0
	service.StartStarterPodcasts(repository, func(context.Context) ([]string, error) {
		attempts++
		switch attempts {
		case 1:
			return nil, errors.New("chart timed out")
		case 2:
			panic("unexpected chart")
		}
		return []string{base + "/one"}, nil
	}, 10)
	service.WaitForRefreshes()
	if attempts != 3 || len(repository.added) != 1 {
		t.Fatalf("attempts = %d, added = %v, want 3 attempts and one feed", attempts, repository.added)
	}
}

func TestStarterPodcastsGiveUpWithoutSettling(t *testing.T) {
	withStarterDelays(t, time.Millisecond)
	repository := &starterRepository{}
	service := NewService(context.Background(), repository, NewFetcher(time.Second, 1<<20, true), slog.New(slog.DiscardHandler), 2)
	attempts := 0
	service.StartStarterPodcasts(repository, func(context.Context) ([]string, error) {
		attempts++
		return nil, nil
	}, 10)
	service.WaitForRefreshes()
	if attempts != 2 || repository.settled {
		t.Fatalf("attempts = %d, settled = %v, want 2 attempts and another chance at the next start", attempts, repository.settled)
	}
}

func TestSettledLibraryNeverAsksTheChart(t *testing.T) {
	repository := &starterRepository{settled: true}
	service := NewService(context.Background(), repository, NewFetcher(time.Second, 1<<20, true), slog.New(slog.DiscardHandler), 2)
	service.StartStarterPodcasts(repository, func(context.Context) ([]string, error) {
		t.Error("the chart was requested")
		return nil, nil
	}, 10)
	service.WaitForRefreshes()
}

func TestShutdownEndsTheWaitForAnotherAttempt(t *testing.T) {
	withStarterDelays(t, time.Hour)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	repository := &starterRepository{}
	service := NewService(ctx, repository, NewFetcher(time.Second, 1<<20, true), slog.New(slog.DiscardHandler), 2)
	failed := make(chan struct{})
	service.StartStarterPodcasts(repository, func(context.Context) ([]string, error) {
		close(failed)
		return nil, errors.New("chart timed out")
	}, 10)
	<-failed
	cancel()
	settled := make(chan struct{})
	go func() { service.WaitForRefreshes(); close(settled) }()
	select {
	case <-settled:
	case <-time.After(5 * time.Second):
		t.Fatal("shutdown waited for the retry delay")
	}
}
