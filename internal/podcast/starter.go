package podcast

import "time"

// StarterEpisode picks the episode of a starter podcast's first fetch that
// goes to the inbox, so a new library has something to play: the newest one
// with audio, ignoring dates in the future. A feed without usable dates offers
// its first playable item, because feeds list the newest first. It returns the
// episode's GUID, or false when nothing can be played.
func StarterEpisode(episodes []ParsedEpisode, now time.Time) (string, bool) {
	var newest, first *ParsedEpisode
	for index := range episodes {
		episode := &episodes[index]
		if episode.EnclosureURL == "" {
			continue
		}
		if first == nil {
			first = episode
		}
		if episode.PublishedAt == nil || episode.PublishedAt.After(now) {
			continue
		}
		if newest == nil || episode.PublishedAt.After(*newest.PublishedAt) {
			newest = episode
		}
	}
	if newest == nil {
		newest = first
	}
	if newest == nil {
		return "", false
	}
	return newest.GUID, true
}
