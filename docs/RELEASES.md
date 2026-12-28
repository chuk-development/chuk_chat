# Releases: Stable and Nightly

Chuk Chat has two release channels. There are no other channels. Do not cut
manual pre-releases or "beta" releases.

| Channel | Tag | Made by | GitHub release |
|---------|-----|---------|----------------|
| Stable | `vX.Y.Z` | Manual `workflow_dispatch` (CLAUDE.md "Creating a Release") | Latest |
| Nightly | `vX.Y.Z-nightly.N` | Schedule at 02:00 UTC, or `scripts/nightly.sh` | Pre-release, never latest |

Old `vX.Y.Z-pre.N` tags stay as history. The app and the scripts read them,
but they belong to no channel.

## Nightly

- The workflow `build-cross-platform.yml` runs every night at 02:00 UTC.
- The job `nightly-gate` compares `master` with the newest nightly tag and
  the newest stable tag. When `master` points at one of them, the run stops.
  So there are no empty nightlies. A manual run always builds.
- `X.Y.Z` is the NEXT stable version: the `pubspec.yaml` version when it is
  above the newest stable tag, else the newest stable tag plus one patch.
- `N` starts at 1 for each `X.Y.Z` and increases by one per nightly.
- Platforms: Android (all ABIs), Linux x64 and arm64, Windows. Agents is on
  (`FEATURE_AGENTS=true`). Signing is on. Voice calls are off.
- The build version (`--build-name`) is `X.Y.Z`. The tag goes into the app
  as `RELEASE_TAG`, the channel as `RELEASE_CHANNEL=nightly`.
- Release notes: `scripts/release_notes.py`. A nightly lists the commits
  since the previous nightly. A stable lists the commits since the previous
  stable.
- The workflow keeps the newest 7 nightlies. It deletes older nightly
  releases and their tags.
- Nightlies do not get the stable-named assets (`chuk_chat-android-armv8.apk`
  and so on). Those feed `releases/latest/download/`, which is stable only.

Start a nightly now: `scripts/nightly.sh` (add `all` for macOS too).

## Android versionCode

The formula is `major*100000 + minor*1000 + patch`. It is the same in
`build-cross-platform.yml`, `build.sh` and `android/fastlane/Fastfile`.
`--split-per-abi` then adds `abi * 1000`. The base code must stay below
2 100 000. Stable codes do not change.

A nightly gets the code of its `X.Y.Z`, the next stable:

| Install | Code | Android |
|---------|------|---------|
| `v1.0.115` (stable) | 100115 | |
| `v1.0.116-nightly.1` over `v1.0.115` | 100116 | Higher: installs |
| `v1.0.116-nightly.2` over `nightly.1` | 100116 | Equal: installs |
| `v1.0.116` (stable) over `nightly.2` | 100116 | Equal: installs |

Android refuses only a LOWER code. Stable codes are consecutive integers, so
there is no free code between two stables. A code that grows per night would
pass the next stable, and Android would then refuse that stable. So nightly
codes stay equal within one version. The same key signs both channels.

## Linux packages

A nightly `.deb`/`.rpm` has the version `X.Y.Z~nightly.N`. The tilde sorts
before `X.Y.Z`, so apt and dnf upgrade a nightly to the stable. The apt suite
and the dnf repository for nightlies keep the old name `beta`
(`docs/LINUX_BUILDS.md`).

## In-app update check

`lib/app/bootstrap/update_check_service.dart` with
`lib/app/bootstrap/release_channel.dart`:

- The app reads `GET /repos/chuk-development/chuk_chat/releases?per_page=30`.
- A stable build (also every local build) sees only stable releases.
- A nightly build sees nightly and stable releases and takes the newer one.
  When the stable of its version comes out, the nightly user gets it.
- The installed version is `RELEASE_TAG`, else the package version.
- The sidebar row (`lib/app/shell/update_banner.dart`) shows the version and
  the channel of the offered release, for example `v1.0.116-nightly.3 ·
  Nightly`. A tap starts the update inside the app (next section).
- There is no setting to change the channel. To change to Nightly, install a
  nightly from the GitHub releases page. To change back to Stable, install
  the next stable. It installs over the nightly.

## In-app install

The app downloads and installs the update itself. No browser opens. Code:
`lib/app/bootstrap/app_updater.dart` (the steps), `update_installer_io.dart`
(the platform work), `update_asset.dart` (which file). The sidebar row and the
badge on the About page show the state.

The download goes to `updates/` in the app cache directory. The app checks the
size and the SHA-256 (field `digest` of the GitHub API) before the install. An
asset without a digest, or with a URL outside the project's releases, is not
used. When the app is up to date, it deletes the directory.

| Install | How it updates |
|---------|----------------|
| Android | Asks one time for "Install unknown apps", then opens the system installer. Android accepts only the same signing key. |
| Linux `.deb` | `pkexec apt-get install` (password prompt), then "Tap to restart" |
| Linux `.rpm` | `pkexec` with `dnf`, `zypper` or `rpm`, then "Tap to restart" |
| Linux AppImage | Replaces its own file. Asks for the password only when the directory is not writable. |
| Windows setup | Starts the new setup with `/SILENT` and exits. The setup starts the app again (`[Run]` in `build-cross-platform.yml`). |
| Flatpak, Windows ZIP, macOS, local builds | Cannot update itself: a tap opens the browser |

- **Play build:** `FEATURE_SELF_UPDATE` has the value of
  `FEATURE_PAYMENTS_DIRECT` as its default, so `build_aab` has it off. Then
  there is no update check, and Gradle leaves out `src/selfUpdate/`
  (`REQUEST_INSTALL_PACKAGES`). Google Play does not allow this permission for
  self-updates.
- **AppImage trap:** a terminal that is an AppImage gives its `APPIMAGE`
  variable to all programs it starts. The app uses the variable only when its
  own binary is in `APPDIR`. Without this check it would overwrite the
  terminal.
- **No password prompt** (no polkit agent runs, `pkexec` code 127): the row
  offers the `sudo` command to copy.
- A version without this feature still uses the browser one last time.

## Tests

`test/app/bootstrap/release_channel_test.dart` (order, versionCode, channel
filter), `test/app/shell/update_banner_test.dart` (sidebar row),
`update_asset_test.dart`, `update_installer_test.dart` and
`app_updater_test.dart` (in-app install).
