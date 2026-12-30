# Releasing the Mac app

The Mac app is distributed as a signed and notarized zip on GitHub Releases, installed through a cask in a separate `rogierlommers/homebrew-tap` repository. Its version is independent of the server's: releases are tagged `macos-v<version>`, and the version comes from the command line, not from the Xcode project.

## One-time setup

1. Create a **Developer ID Application** certificate: Xcode → Settings → Accounts → Manage Certificates → **+**. Only the team's Account Holder can do this. Keep a backup of its private key.
2. Create an app-specific password at <https://account.apple.com> and store it in the keychain. The command asks for the password:

   ```sh
   xcrun notarytool store-credentials fossip-notary --apple-id <apple-id> --team-id <team-id>
   ```

   To use another profile name, set `FOSSIP_NOTARY_PROFILE`.
3. Create the public GitHub repository `rogierlommers/homebrew-tap` with a `Casks` folder.

## Every release

Run from the repository root, with everything committed:

```sh
clients/apple/macos/release/release.sh build 0.1.0
```

This builds a universal app, signs, notarizes and staples it, and writes the app, zip and cask to `clients/apple/macos/build/0.1.0/` (ignored by Git). Nothing is published. Open that app and check it: connect to a server, play an episode, and restart it.

Then push the commit to `main` and publish that same build:

```sh
clients/apple/macos/release/release.sh publish 0.1.0
```

This creates the GitHub release and then pushes the new cask to the tap. If the tap update fails, run the same command again: it keeps the published release and only finishes the tap. Then test the installation (`brew upgrade --cask fossip` when it is already installed):

```sh
brew install --cask rogierlommers/tap/fossip
```

Use the full name in instructions to users: Homebrew requires trust for third-party taps, and the full name trusts only this cask. Never replace the zip of a published release, because the cask's checksum would no longer match; release a new version instead.

## Trying the script without a certificate

`release.sh dry-run 0.1.0` does everything except Developer ID signing and notarization, and writes to `build/dry-run-0.1.0/`. The result is for local use only; `publish` never uses it.

## Changing the cask

Edit `fossip.rb.template` here, not the copy in the tap, which the next release overwrites. `zap` removes the app's sandbox container. The saved server login is in the login keychain, which a cask cannot clean up; **Disconnect** in the app's settings removes it.
