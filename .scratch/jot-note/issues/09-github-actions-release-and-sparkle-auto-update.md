# 09: GitHub Actions builds, tagged releases, and Sparkle auto-update

**What to build:** Automated verification and release of `JotNote.app`: GitHub Actions runs tests and a build on every push to `main` and every PR, and pushing a version tag (`vX.Y.Z`) packages the app, signs the update, and publishes it with a Sparkle `appcast.xml` to a separate public releases repository. Installed copies of Jot Note find, verify, and install new versions through Sparkle 2, with a `Check for Updates...` menu bar item.

**Blocked by:** 01: Menu bar app shell, global shortcut (Cmd+J), and Capture Panel tracer bullet

**Status:** ready-for-agent

## Decisions

- **Public releases repository**: The source repository is private, so installed apps cannot download its Release files without credentials. Publish to a public repository (proposed name: `oyatmin1031/jot-note-releases`) that holds only release files. Never embed a GitHub token in the app.
- **Feed URL**: `https://github.com/oyatmin1031/jot-note-releases/releases/latest/download/appcast.xml`.
- **Update signing is mandatory**: Every update archive carries a Sparkle EdDSA signature.
- **Apple signing is optional at first**: Use Developer ID signing and notarization when the Apple secrets exist; otherwise fall back to ad-hoc signing. Ad-hoc builds must not enable the hardened runtime, because library validation would stop the app from loading `Sparkle.framework`.
- **No new Settings control**: Daily checks are on by default (`SUEnableAutomaticChecks`). Installing needs one confirmation unless the user ticks the automatic install option in Sparkle's update window.
- **Quiet reminders**: A scheduled check never opens a window. It adds a dot beside the menu bar icon and renames the menu item to `Update to X.Y.Z...`.
- **Local builds do not update themselves**: Without `SPARKLE_PUBLIC_ED_KEY`, the packaging script leaves out the feed and the app hides `Check for Updates...`.

## Human setup

The agent can write the code and workflows without these, but the first real release needs them.

- [ ] Create the public releases repository with an initial commit.
- [ ] Generate the EdDSA key pair with Sparkle's `generate_keys`, back up the private key, and save it as the `SPARKLE_PRIVATE_KEY` Actions secret. Save the public key as the `SPARKLE_PUBLIC_ED_KEY` Actions variable.
- [ ] Create a fine-grained token with `Contents: write` on the releases repository only, and save it as the `RELEASES_REPO_TOKEN` Actions secret.
- [ ] Optional: join the Apple Developer Program and add the five `APPLE_*` secrets listed at the top of `.github/workflows/release.yml`.

## Acceptance criteria

- [ ] Pushes to `main` and PRs run `swift test` and a release build on a macOS runner; they never publish anything.
- [ ] Pushing a `vX.Y.Z` tag runs the tests, then builds `JotNote.app` with the same packaging script used locally, with `CFBundleShortVersionString` taken from the tag and a `CFBundleVersion` that increases with every release.
- [x] The packaging script embeds `Sparkle.framework` in `Contents/Frameworks` with a working rpath, preserves its symlinks, and signs nested code from the inside out (without `codesign --deep`).
- [ ] When the Apple secrets exist, the release is signed with Developer ID and the hardened runtime, notarized, and stapled before it is archived; when they are absent, the workflow uses ad-hoc signing and says so in the release notes, including how to allow the first launch in macOS.
- [x] `generate_appcast` receives the private key through standard input (`--ed-key-file -`), never as a command-line argument, and the key never appears in logs.
- [ ] The archive and `appcast.xml` are published together in one release, so the feed never points to a missing file; a failed step leaves the previous release as the latest one.
- [x] `Info.plist` contains `SUFeedURL` and `SUPublicEDKey`, and the menu bar menu includes a working `Check for Updates...` item.
- [x] Update windows come to the front even though Jot Note is an `LSUIElement` app, and scheduled checks do not steal focus while the user is typing.
- [x] Installing an update quits through the normal app termination path, so the Active Note and all Note Windows are flushed before relaunch.
- [ ] Manual smoke test: an installed older version updates to a newer tagged release and relaunches, and an archive modified after signing is rejected.

## Comments

- Implemented on `feat/release-auto-update`, based on `feat/jot-note-v1`.
- Verified locally with an isolated bundle ID, a throwaway key, and a local feed: an ad-hoc signed 1.0.0 updated to 1.0.10 both silently on quit and through `Install Update` with relaunch, `applicationWillTerminate` ran first, a modified archive was rejected, and a private key that does not match the app stops the appcast script.
- Unchecked criteria need GitHub: the workflows have not run yet, and Developer ID signing and notarization need the Apple secrets. Releases are built for Apple silicon only.
- Changed on 2026-12-07: releases are published in this repository once it is public, instead of a separate `jot-note-releases` repository. This replaces the "Public releases repository" and "Feed URL" decisions; `RELEASES_REPO_TOKEN` is no longer needed.
