# GitHub CI and Docker Hub publishing

`.github/workflows/ci-docker.yml` installs Node.js 24, verifies generated API types, runs frontend checks and Chromium tests, builds the embedded bundle, and then runs Go formatting, static analysis, and race-enabled tests before building a `linux/amd64` and `linux/arm64` container. Pull requests and runs on other branches build without publishing. Pushes to `main` and manually dispatched runs on `main` publish to [`rogierlommers/fossip`](https://hub.docker.com/r/rogierlommers/fossip). The workflow's actions are pinned to commits and the Dockerfile's base images to digests; Dependabot proposes the updates.

Configure these GitHub repository secrets before the first publishing run:

- `DOCKERHUB_USERNAME` — Docker Hub account name with write access to `rogierlommers/fossip`
- `DOCKERHUB_TOKEN` — Docker Hub access token; do not use an account password

`main` publishes `latest` and `1.0.<run number>`. The `1.0.<run number>` tag only goes up, so What's Up Docker can detect and roll out new releases. Pin a `1.0.x` tag to get those updates through WUD. Dependabot checks Go modules, the Docker base image, and GitHub Actions every Monday. Updates are grouped per ecosystem, producing at most one normal Go PR, one Docker PR, and one GitHub Actions PR per run instead of one PR per dependency.

## Mac app

`.github/workflows/ci-macos.yml` runs the FossipKit tests and an unsigned Release build when the shared Apple code or the Mac app changes. It publishes nothing. Releases are made on a Mac with a script; see [Releasing the Mac app](../clients/apple/macos/release/README.md).
