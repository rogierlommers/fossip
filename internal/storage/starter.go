package storage

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	"github.com/rogierlommers/fossip/internal/podcast"
)

// StarterPodcastsWanted reports whether this library may still receive starter
// podcasts: it has no subscriptions and the question was never settled. A
// library that has subscriptions is settled here, so emptying it later does
// not bring starter podcasts in.
func (s *Store) StarterPodcastsWanted(ctx context.Context) (bool, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return false, fmt.Errorf("begin starter podcast check: %w", err)
	}
	defer tx.Rollback()
	wanted, err := starterPodcastsWantedTx(ctx, tx)
	if err != nil {
		return false, err
	}
	if err := tx.Commit(); err != nil {
		return false, fmt.Errorf("commit starter podcast check: %w", err)
	}
	return wanted, nil
}

// AddStarterFeeds subscribes to the given feeds in one transaction and settles
// the question for good. It adds nothing and returns no feeds when the library
// got a subscription in the meantime or was settled before.
func (s *Store) AddStarterFeeds(ctx context.Context, urls []string) ([]podcast.Feed, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, fmt.Errorf("begin starter podcasts: %w", err)
	}
	defer tx.Rollback()
	wanted, err := starterPodcastsWantedTx(ctx, tx)
	if err != nil {
		return nil, err
	}
	var added []string
	if wanted {
		for _, rawURL := range urls {
			created, err := insertFeedTx(ctx, tx, rawURL, true)
			if err != nil {
				return nil, err
			}
			if created {
				added = append(added, rawURL)
			}
		}
		if err := settleStarterPodcastsTx(ctx, tx); err != nil {
			return nil, err
		}
	}
	if err := tx.Commit(); err != nil {
		return nil, fmt.Errorf("commit starter podcasts: %w", err)
	}
	feeds := make([]podcast.Feed, 0, len(added))
	for _, rawURL := range added {
		feed, err := s.FeedByURL(ctx, rawURL)
		if err != nil {
			return nil, err
		}
		feeds = append(feeds, feed)
	}
	return feeds, nil
}

func starterPodcastsWantedTx(ctx context.Context, tx *sql.Tx) (bool, error) {
	var settled, subscribed bool
	if err := tx.QueryRowContext(ctx, `
		SELECT EXISTS(SELECT 1 FROM starter_podcasts), EXISTS(SELECT 1 FROM feeds)`).Scan(&settled, &subscribed); err != nil {
		return false, fmt.Errorf("check starter podcasts: %w", err)
	}
	if settled {
		return false, nil
	}
	if subscribed {
		return false, settleStarterPodcastsTx(ctx, tx)
	}
	return true, nil
}

func settleStarterPodcastsTx(ctx context.Context, tx *sql.Tx) error {
	if _, err := tx.ExecContext(ctx, "INSERT INTO starter_podcasts(id, decided_at) VALUES (1, ?)", formatTime(time.Now())); err != nil {
		return fmt.Errorf("settle starter podcasts: %w", err)
	}
	return nil
}
