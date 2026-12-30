# Configuration

The [README](../README.md#configuration) lists every setting with its default. This page explains how they behave.

Every runtime setting is read from the environment and validated during startup. There are no application config files or runtime CLI flags. Startup also refuses the sample password and session secret shown in the README (anything starting with `replace-with-`, and the samples earlier versions showed), because those values are public.

## Feed limits

One refresh stores at most the 10,000 newest episodes of a feed and logs a warning when a feed lists more; episodes stored by earlier refreshes are kept. Titles longer than 1,000 characters and show notes beyond 256 KiB of publisher markup are cut.

## Authentication and sessions

When authentication is enabled, the SPA shell remains public so it can render Sign In, while protected APIs and Swagger require an opaque session. `/api/session` and `/healthz` remain public. Session tokens are random, only keyed hashes are stored in SQLite, and unexpired sessions survive backend restarts. Signing out through `DELETE /api/session` revokes the stored session immediately. Changing the username, password, or `FOSSIP_SESSION_SECRET` invalidates existing sessions; disabling authentication clears them. Keep the secret stable and outside source control, and rotate it when a global logout is required. Generate a suitable value with `openssl rand -base64 48`. The System area reports only whether authentication is enabled and the session lifetime; it never displays credentials or the session secret.

Authenticated deployments must set `FOSSIP_SESSION_SECRET` before upgrading to the persistent-session release. The migration creates an empty session table, so the upgrade itself requires one final login; sessions created afterward survive normal restarts. Restore the database and the matching session secret together when preserving sessions across disaster recovery, or use a new secret to invalidate restored sessions.

## Host check

Fossip checks the `Host` header of every request, so that a web page whose domain is re-pointed at your server (DNS rebinding) cannot read or change your library through your browser. IP addresses, `localhost`, single-label names such as `fossip`, and names under `.local`, `.localhost`, `.home.arpa` and `.internal` are always accepted, because the public DNS cannot answer for them. Any other name, such as `podcasts.example.com` or `nas.lan`, must be listed in `FOSSIP_ALLOWED_HOSTS` (comma-separated, without scheme or port) when authentication is disabled; otherwise Fossip answers `421` with a message naming this setting. With authentication enabled the session cookie already ties a browser to the real host, so the check applies only when you list hosts. `*` turns the check off. Behind a reverse proxy, list the name the proxy forwards in `Host`; `X-Forwarded-Host` is not trusted. The System page shows whether the check is on and which hosts are listed.

## Podcast discovery

Podcast discovery searches a public directory so you can find shows without knowing their feed URL. With `auto`, Fossip uses [Podcast Index](https://podcastindex.org) when both of its keys are set (free at https://api.podcastindex.org) and Apple's public iTunes Search API otherwise; `off` hides discovery entirely. The Go service makes these requests, so keys never reach a browser or app, and answers are cached briefly and rate limited. Search terms, plus the chosen country or language filter, are sent to the directory; nothing else about you or your library is. Apple filters by country and Podcast Index by language. Directory results are only suggestions: subscribing still goes through the normal feed fetch and its safety checks. Saving a result for later contacts nobody: it stores the suggestion in Fossip's own database, and the saved list keeps working when discovery is `off`. Opening the details of a result or a saved show fetches that show's own feed (with the same safety checks, nothing stored) to show its description and latest episodes; that asks no directory, so it works with discovery `off` too. The System area shows only which directory is active.

## Starter podcasts

`FOSSIP_STARTER_PODCASTS` fills a new library once. In the background after startup, Fossip reads Apple's chart of top podcasts in the United States and subscribes to the first ones that have a public feed. This contacts Apple even when discovery is `off` or uses Podcast Index. The newest episode of each show goes to the inbox and its older episodes to the archive. A library that already has subscriptions is left alone, and starter podcasts you unsubscribe from do not come back after a restart. When the chart cannot be read, Fossip starts empty, retries for a few minutes, and tries again at the next start.

## Logging

Logs are written to stdout as human-readable `key=value` text. Set `FOSSIP_LOG_LEVEL=debug` for playback-position saves and one detailed completion event per feed refresh. Set `FOSSIP_ACCESS_LOG_ENABLED=true` independently to emit request method, path, status, response size, and duration at `info`. Logs intentionally identify feeds by database ID, title, and hostname rather than full URL because private feed URLs may contain subscription tokens.

At startup, Fossip logs the database migration check, every migration applied during that run, its duration, and a completion summary containing the current schema version and applied count. With debug logging enabled, already-applied migration files are listed as skipped.
