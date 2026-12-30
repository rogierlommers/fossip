# Fossip

[![Test and publish container](https://github.com/rogierlommers/fossip/actions/workflows/ci-docker.yml/badge.svg?branch=main)](https://github.com/rogierlommers/fossip/actions/workflows/ci-docker.yml)
[![Docker Hub](https://img.shields.io/docker/pulls/rogierlommers/fossip)](https://hub.docker.com/r/rogierlommers/fossip)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**Your podcasts, on your own server.**

Fossip is a self-hosted podcast library and player for one person: a single Go binary with SQLite that subscribes to your podcasts, keeps an Inbox and an Up Next queue, remembers where you stopped, and plays everything in the browser, the native iPhone app with CarPlay, or the native Mac app. It is designed to run in a Docker container.

## Features

Built for self-hosting!

- **Inbox → Up Next → Archive.** New episodes land in the Inbox; queue them, reorder by drag or keyboard, and finished episodes archive themselves.
- **Playback that follows you.** Positions sync every few seconds between the web player and the iOS app.
- **Chapters.** Read from Podlove Simple Chapters, Podcasting 2.0 JSON, or the MP3's own ID3 tags, with previous/next buttons and a seekable chapter list.
- **Per-podcast playback speed** from 0.5× to 3×, stored on the server and applied on every device.
- **Search** across podcast names, episode titles, and show notes, archived episodes included.
- **OPML import and export**, with background fetching and a progress bar for large imports.
- **Discover and save for later.** Search a podcast directory, subscribe in one click, or bookmark a show on a Saved for later list that is the same on every device.
- **Native iOS app** with offline downloads for Up Next, lock-screen controls, and CarPlay.
- **Native Mac app** with a sidebar, a Playback menu with keyboard shortcuts, and media-key control.
- **Small and private.** One container, one SQLite file, optional login, and a OpenAPI/Swagger contract.

## Screenshots

### Web

![Listen in the web app, with the Inbox and the mini player](docs/screenshots/web-listen.png)

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/web-player.png" alt="Full web player with artwork, seek bar and actions"><br><sub>Full player</sub></td>
    <td width="50%"><img src="docs/screenshots/web-library.png" alt="Library with ten podcast subscriptions"><br><sub>Library</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/web-discover.png" alt="Discover page with trending podcasts"><br><sub>Discover</sub></td>
    <td width="50%"><img src="docs/screenshots/web-statistics.png" alt="Library statistics and trivia"><br><sub>Statistics</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/web-events.png" alt="Live list of network events on the System page"><br><sub>Network events</sub></td>
    <td width="50%"><img src="docs/screenshots/web-traffic.png" alt="Network traffic chart on the System page"><br><sub>Network traffic</sub></td>
  </tr>
</table>

### iPhone

<table>
  <tr>
    <td width="25%"><img src="docs/screenshots/ios-listen.png" alt="Listen on iPhone with Now Playing and the Inbox"><br><sub>Listen</sub></td>
    <td width="25%"><img src="docs/screenshots/ios-library.png" alt="Podcast subscriptions on iPhone"><br><sub>Library</sub></td>
    <td width="25%"><img src="docs/screenshots/ios-statistics.png" alt="Library statistics on iPhone"><br><sub>Statistics</sub></td>
    <td width="25%"><img src="docs/screenshots/ios-discover.png" alt="Trending podcasts on iPhone"><br><sub>Discover</sub></td>
  </tr>
</table>

### Mac

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/macos-listen.png" alt="Listen on the Mac with Now Playing and the Inbox"><br><sub>Listen</sub></td>
    <td width="50%"><img src="docs/screenshots/macos-library.png" alt="Podcast subscriptions on the Mac"><br><sub>Library</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/macos-statistics.png" alt="Library statistics on the Mac"><br><sub>Statistics</sub></td>
    <td width="50%"><img src="docs/screenshots/macos-discover.png" alt="Trending podcasts on the Mac"><br><sub>Discover</sub></td>
  </tr>
</table>

## Quick start

Try it without keeping any data:


```sh
docker run --rm --publish 8080:8080 --env FOSSIP_STARTER_PODCASTS=10 rogierlommers/fossip:latest
```

Then open <http://localhost:8080>. The library starts with ten popular podcasts and the newest episode of each in your inbox; they appear within a few seconds of the first start, so reload the page if it is still empty. Leave `FOSSIP_STARTER_PODCASTS` out to start with an empty library, and subscribe to a feed URL or import an OPML file.

For a permanent install, use Docker Compose and keep the database on a volume:

```yaml
services:
  fossip:
    image: rogierlommers/fossip:latest
    user: "1000:1000"
    ports:
      - "8080:8080"
    volumes:
      - /your_data/fossip:/data
    environment:
      FOSSIP_DATABASE_PATH: "/data/fossip.db"
      FOSSIP_AUTH_USERNAME: "me"
      # Fossip refuses to start until both placeholders are replaced.
      FOSSIP_AUTH_PASSWORD: "replace-with-your-password"
      FOSSIP_SESSION_SECRET: "replace-with-the-output-of: openssl rand -base64 48"
    restart: unless-stopped
```

All settings are listed under [Configuration](#configuration). See [`deploy/compose/README.md`](deploy/compose/README.md) for exposure, backup, and restore guidance.

The image has a health check: every 30 seconds Docker requests `/healthz` inside the container, and `docker ps` shows the container as `healthy` while the service and its database answer. It needs no configuration and follows the port in `FOSSIP_LISTEN_ADDR`.

> [!WARNING]
> Authentication is optional and disabled when credentials are empty. Keep unauthenticated deployments on a trusted private network. Even with login enabled, prefer HTTPS through a trusted reverse proxy or private overlay network so credentials and session cookies are not sent over plaintext HTTP. Login attempts are limited per remote address (ten at once, then one every six seconds); behind a reverse proxy all clients share that allowance.

### Mac app

With the server running, install the Mac app (macOS 15 or newer) with [Homebrew](https://brew.sh):

```sh
brew install --cask rogierlommers/tap/fossip
```

On first launch, enter your server's address and your login if you set one. `brew upgrade --cask fossip` installs new versions.

## Opinionated by design

Fossip is deliberately focused on personal self-hosting, not multi-tenant SaaS or broad podcast-platform compatibility. It assumes one trusted user, one service, SQLite, direct publisher audio streaming, and the Inbox → Up Next → Archive workflow described in [How Fossip works](docs/how-it-works.md). Defaults favor a small private deployment, understandable operations, and portable data over cloud scale or extensive customization. If those constraints match how you want to listen, Fossip aims to provide a coherent experience rather than a collection of interchangeable modes.

## Documentation

- [How Fossip works](docs/how-it-works.md): audio, chapters, unsubscribing, Discover, and the System page
- [Configuration details](docs/configuration.md): authentication, host check, discovery, starter podcasts, and logging
- [Docker Compose deployment, backup, and restore](deploy/compose/README.md)
- [iOS app and CarPlay](clients/apple/ios/Fossip/README.md)
- [Mac app](clients/apple/macos/README.md)
- [Web client development](clients/web/README.md)
- [Running locally and contributing](CONTRIBUTING.md)
- [GitHub CI and Docker Hub publishing](docs/publishing.md)
- API: [`api/openapi.yaml`](api/openapi.yaml), or `/swagger/index.html` on a running server

## Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `FOSSIP_LISTEN_ADDR` | `0.0.0.0:8080` | HTTP listen address |
| `FOSSIP_DATABASE_PATH` | `./data/fossip.db` | SQLite database path |
| `FOSSIP_REFRESH_INTERVAL` | `1h` | Scheduled refresh cadence; `0` disables it |
| `FOSSIP_REFRESH_CONCURRENCY` | `4` | Concurrent feed refreshes, from 1 to 32 |
| `FOSSIP_HTTP_TIMEOUT` | `20s` | Outbound feed request timeout |
| `FOSSIP_MAX_FEED_BYTES` | `33554432` | Maximum feed response size (32 MiB) |
| `FOSSIP_MAX_OPML_BYTES` | `5242880` | Maximum OPML upload size |
| `FOSSIP_MAX_OPML_FEEDS` | `500` | Maximum subscriptions accepted from one OPML file |
| `FOSSIP_ALLOW_PRIVATE_FEEDS` | `false` | Allow feed URLs resolving to private addresses |
| `FOSSIP_LOG_LEVEL` | `info` | `debug`, `info`, `warn`, or `error` |
| `FOSSIP_ACCESS_LOG_ENABLED` | `false` | Emit one access log for each HTTP request |
| `FOSSIP_AUTH_USERNAME` | empty | Single-user login name; both credentials must be set to enable authentication |
| `FOSSIP_AUTH_PASSWORD` | empty | Single-user password; keep it secret and never commit a populated `.env` |
| `FOSSIP_SESSION_SECRET` | empty | Required with authentication; at least 32 random bytes used to hash and bind persistent sessions |
| `FOSSIP_SESSION_TTL` | `720h` | Login session lifetime across Fossip restarts |
| `FOSSIP_ALLOWED_HOSTS` | empty | Comma-separated host names Fossip answers to, besides IP addresses and local names; `*` accepts every host |
| `FOSSIP_STARTER_PODCASTS` | `0` | Number of popular podcasts a new library starts with, from 0 (off) to 25 |
| `FOSSIP_DISCOVERY_PROVIDER` | `auto` | Podcast directory for search and browse: `auto`, `podcastindex`, `apple`, or `off` |
| `FOSSIP_PODCASTINDEX_KEY` | empty | Podcast Index API key; set together with the secret |
| `FOSSIP_PODCASTINDEX_SECRET` | empty | Podcast Index API secret; never logged or displayed |

See [Configuration details](docs/configuration.md) for authentication and sessions, the host check, podcast discovery, starter podcasts, and logging.

## Repository layout

| Path | Ownership |
| --- | --- |
| `api/` | Embedded OpenAPI contract served by Swagger UI |
| `cmd/fossip/` | Process entrypoint, dependency wiring, scheduling, and shutdown |
| `internal/podcast/` | Podcast, feed, subscription, episode, and saved-for-later domain records and rules |
| `internal/playback/` | Playback-state validation |
| `internal/syndication/` | Safe RSS retrieval, parsing, chapter lookup, OPML import, and refresh orchestration |
| `internal/discovery/` | Podcast directory search and trending (Podcast Index, Apple) with caching and rate limits |
| `internal/storage/` | SQLite migrations and persistence |
| `internal/server/` | HTTP routes, middleware, API handlers, and SPA delivery |
| `clients/web/` | React/TypeScript web client source and frontend tests |
| `web/` | Go embed boundary and ignored generated production bundle |
| `migrations/` | Embedded, ordered SQLite migrations |
| `deploy/compose/` | Container image and Compose deployment |
| `.github/` | CI, Docker Hub publishing, and Dependabot configuration |
| `clients/` | Web, iOS, macOS, Android, and command-line clients that consume the HTTP API |

## Contributing

Issues and pull requests are welcome; read [CONTRIBUTING.md](CONTRIBUTING.md) first. Report security problems privately as described in [SECURITY.md](SECURITY.md).

## License

Fossip is open-source software licensed under the [MIT License](LICENSE).
