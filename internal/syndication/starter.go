package syndication

import (
	"context"
	"errors"
	"time"

	"github.com/rogierlommers/fossip/internal/podcast"
)

// StarterStore decides whether a library gets starter podcasts and stores them.
type StarterStore interface {
	StarterPodcastsWanted(context.Context) (bool, error)
	AddStarterFeeds(context.Context, []string) ([]podcast.Feed, error)
}

// PopularFeeds returns the feed URLs of currently popular podcasts, most
// popular first.
type PopularFeeds func(context.Context) ([]string, error)

// starterRetryDelays are the waits between attempts to read the chart, whose
// host often stalls. After the last one the next start tries again.
var starterRetryDelays = []time.Duration{15 * time.Second, time.Minute, 5 * time.Minute}

var errNoPopularFeeds = errors.New("the podcast chart listed no usable feeds")

// StartStarterPodcasts subscribes a new library to the count most popular
// podcasts, once. Everything runs in the background under the application
// context, so a chart that is slow or out of reach never delays startup;
// WaitForRefreshes waits for it.
func (s *Service) StartStarterPodcasts(store StarterStore, popular PopularFeeds, count int) {
	s.starters.Add(1)
	go func() {
		defer s.starters.Done()
		for attempt := 0; ; attempt++ {
			err := s.addStarterPodcasts(store, popular, count)
			if err == nil || s.appContext.Err() != nil {
				return
			}
			if attempt == len(starterRetryDelays) {
				s.logger.Warn("starter podcasts could not be added; the next start tries again", "error", err)
				return
			}
			delay := starterRetryDelays[attempt]
			s.logger.Warn("starter podcasts could not be added yet", "retry_in", delay, "error", err)
			select {
			case <-time.After(delay):
			case <-s.appContext.Done():
				return
			}
		}
	}()
}

func (s *Service) addStarterPodcasts(store StarterStore, popular PopularFeeds, count int) error {
	wanted, err := store.StarterPodcastsWanted(s.appContext)
	if err != nil {
		return err
	}
	if !wanted {
		s.logger.Info("starter podcasts skipped: this library already has or had subscriptions")
		return nil
	}
	var candidates []string
	err = contained(s.logger, "starter podcast chart", 0, func() (err error) {
		candidates, err = popular(s.appContext)
		return err
	})
	if err != nil {
		return err
	}
	urls := make([]string, 0, count)
	seen := make(map[string]bool, count)
	for _, candidate := range candidates {
		if len(urls) == count {
			break
		}
		normalized, err := NormalizeURL(candidate)
		if err != nil || seen[podcast.FeedKey(normalized)] {
			continue
		}
		seen[podcast.FeedKey(normalized)] = true
		urls = append(urls, normalized)
	}
	if len(urls) == 0 {
		return errNoPopularFeeds
	}

	// From here on it is an import like any other: one at a time, with the
	// progress clients already show.
	if !s.importMu.TryLock() {
		return ErrImportInProgress
	}
	defer s.importMu.Unlock()
	feeds, err := store.AddStarterFeeds(s.appContext, urls)
	if err != nil {
		return err
	}
	if len(feeds) == 0 {
		s.logger.Info("starter podcasts skipped: this library already has or had subscriptions")
		return nil
	}
	progress := ImportProgress{ID: newImportID(), State: ImportRunning, Total: len(feeds), Imported: len(feeds), StartedAt: time.Now().UTC()}
	s.setImport(progress)
	s.logger.Info("adding starter podcasts", "import_id", progress.ID, "feeds", len(feeds))
	s.fetchImported(feeds, "starter podcasts added")
	return nil
}
