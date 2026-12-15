# Linux Builds with Fastlane

This document explains how to build all Linux distribution formats (Flatpak, AppImage, DEB, RPM) using Fastlane for chuk_chat.

## Overview

chuk_chat supports multiple Linux distribution formats:

| Format | Use Case | Distribution Method |
|--------|----------|-------------------|
| **Flatpak** | Modern sandboxed apps | Flathub, direct install |
| **AppImage** | Universal portable apps | Direct download |
| **DEB** | Debian/Ubuntu systems | APT repositories, direct install |
| **RPM** | Fedora/RHEL systems | DNF/YUM repositories, direct install |

All formats can be built using Fastlane for a consistent development experience.

### HTML artifacts: WebKitGTK 4.1 (since 2026-12)

The app shows HTML artifacts (three.js, Chart.js, D3) inline with the system
WebKitGTK 4.1 (package `webview_all_linux`,
`lib/features/artifacts/html/linux_inline_webview.dart`). The runner loads the plugin
from the app bundle at runtime. Only the plugin links `libwebkit2gtk-4.1.so.0`.

- **Build:** install `libwebkit2gtk-4.1-dev` (Fedora: `webkit2gtk4.1-devel`,
  Arch: `webkit2gtk-4.1`). Without it CMake stops at
  `pkg_check_modules(WEBKIT ... webkit2gtk-4.1)`.
- **`.deb` / `.rpm`** suggest `libwebkit2gtk-4.1-0` / `webkit2gtk4.1`
  (`scripts/linux_repo/make_deb.sh`, `make_rpm.sh`, `build.sh`).
- **Flatpak:** the GNOME runtime ships WebKitGTK (`dev.chuk.chat.yml`).
- **AppImage** uses the host library. The app can start without WebKitGTK.
  If the library or its helper `WebKitWebProcess` is missing, the preview
  offers to open the page in the default browser. Inline selection and
  browser actions need WebKitGTK. No Chromium download is required.
- **Browser fallback:** the page is served by a token-protected loopback
  server (`artifact_local_server.dart`), not a `file://` temp file.
  `CHUK_ARTIFACT_WEBVIEW=browser` forces it (for example for a GPU that
  breaks WebKit), `CHUK_ARTIFACT_WEBVIEW=inline` skips the check.
- **NVIDIA** drivers can leave the embedded WebKitGTK surface blank when
  GBM buffer allocation fails. The runner defaults
  `WEBKIT_DISABLE_DMABUF_RENDERER` to `1` on these systems. It preserves
  explicit settings and leaves Flutter's GPU renderer alone.
- **Keyboard focus (CHAT-296):** a click into a page gives GTK focus to the
  WebKit widget. FlView does not take it back on a click, so keys kept
  going to the page after a click into the composer. A stray Ctrl+A then
  selected the page; WebKit drew that inactive selection as grey boxes
  behind every text. `linux/runner/webview_focus.cc` (an emission hook on
  `button-press-event`) gives focus back to FlView on every press on the
  Flutter surface. When WebKit passes Ctrl+N or Ctrl+K up to FlView, the
  runner also moves keyboard focus to Flutter. The element picker requests
  the same handoff when a chat accepts a reference. Picking a textarea must
  leave the next word in the chat. The focus request contains no page data. Build
  `tool/web_preview_probe.dart` first, then run `scripts/web_preview_probe.sh`
  on its private Xvfb display. The check types again without a mouse click.

### The `-full` CEF variant is retired

The `-full` packages (CEF via `webview_cef`, `ci/linux_full/`, CI jobs
`build-linux-x64-full` / `build-linux-arm64-full`) are retired since
2026-12. WebKitGTK replaces them: about 0 MB instead of about 210 MB, the
same package for the apt/dnf repository, and a sandboxed web process
(CEF ran with `--no-sandbox`). The CI jobs are still in the workflow, off
unless their inputs are set; `apply.sh` pins `webview_cef` 0.2.2 and would
need rework for 0.6.x. Do not build or release them.

### GPU rendering (since 2026-12-11)

The app must render on the GPU on every Linux system, with no user action.
Flutter 3.50 on Linux renders with OpenGL ES through EGL only (Impeller on
by default, no Vulkan backend; `FLUTTER_LINUX_RENDERER=software` is the only
CPU path). On Wayland it presents through its own `wl_egl_window` on a
synchronized subsurface; on X11 through the GDK GL area.

Rules for every launch path (dev install, desktop entries, AppImage
`AppRun`, Flatpak, deb/rpm):

- **No launch environment.** No `GDK_BACKEND`, no
  `__EGL_VENDOR_LIBRARY_FILENAMES`, no `LIBGL_ALWAYS_SOFTWARE`, no
  `FLUTTER_LINUX_RENDERER`. GTK 3 picks Wayland when `WAYLAND_DISPLAY` is
  set, else X11; glvnd picks the GPU's own EGL driver.
- **Why:** until 2026-12-11 `scripts/install_dev.sh` forced
  `GDK_BACKEND=x11` and Mesa's EGL vendor file (`50_mesa.json`). On the
  owner's NVIDIA PC Mesa has no hardware driver, so it fell back to
  llvmpipe: about 600 % CPU, laggy scrolling and dropdowns.
- **The old reason is gone.** The override was for "the frame is drawn in
  the lower left quarter on NVIDIA". The engine does not use
  `glBlitFramebuffer` on NVIDIA and composited the first layer at the wrong
  offset in that path. Flutter 3.50.1 fixes it (flutter/flutter#195885,
  cherry-pick #196418), on X11 and Wayland. The Linux release jobs in
  `build-cross-platform.yml` and the Flatpak manifest therefore pin
  3.50.3. Never build a Linux release with 3.50.0 or 3.50.1.
- **Wayland freeze in Flutter 3.50.1 (Plane CHAT-292, 2026-12-12).** The dev app
  froze after about 13 h on dwl + NVIDIA, although explicit sync was off.
  The GTK thread waited on a futex, the raster thread sat in `poll()` inside
  `eglSwapBuffers`. Cause: flutter/flutter#196529. The raster thread held
  `frame_mutex` while it presented to the Wayland subsurface; the EGL driver
  waited for GTK to commit the parent surface, and GTK waited for
  `frame_mutex`. Fixed in 3.50.2 (stable cherry-pick #197353), so every pin
  is 3.50.3. Check: `/proc/<pid>/task/*/wchan` shows the main thread in
  `futex_wait_queue` and `io.flutter.rast` in `do_poll` (an idle raster
  thread sits in `ep_poll`).
- **NVIDIA + Wayland freeze.** On dwl (wlroots) with driver 610.57.04 the
  app froze after a few minutes: the raster thread waited forever in
  `drm_syncobj_array_wait_timeout`. NVIDIA's explicit sync waits for a
  buffer release that the compositor does not send while the window is not
  shown (the synchronized subsurface does not commit). `linux/runner/main.cc`
  sets `__NV_DISABLE_EXPLICIT_SYNC=1` before GTK starts, only when
  `/proc/driver/nvidia/version` exists and only if the user did not set it.
  Only NVIDIA's EGL code reads it; Mesa (AMD, Intel) and X11 are not
  affected. Rendering stays on the GPU (implicit sync).
- **Nothing in the app needs X11.** `window_manager`/`tray_manager`
  (nativeapi) have Wayland paths for everything the app calls; no global
  shortcuts or window positioning are used. Only test tools force X11
  under their own Xvfb: `scripts/capture_app_window.sh` (xdotool),
  `scripts/bench_startup.sh` (also `LIBGL_ALWAYS_SOFTWARE`, headless),
  `scripts/tray_menu_e2e.py`, `scripts/remote-dev/flutter-hotd`. Nothing
  user-facing starts through them.

**Check a running app:** `linux/runner/renderer_info.cc` answers the method
channel `dev.chuk.chat/renderer`, method `rendererInfo` (Dart:
`LinuxRendererInfo.get()` in `lib/core/diagnostics/linux_renderer_info.dart`) with
`backend`, `eglVendor`, `glVendor`, `glRenderer`, `glVersion`, `software`,
`nvidiaExplicitSyncDisabled` and, on failure, `error`. `software` is true for
llvmpipe, softpipe, swrast, SwiftShader or the Flutter software renderer.
Debug builds print the renderer once after the first frame. From a shell:
an NVIDIA process has `libnvidia-eglcore` in `/proc/<pid>/maps`. Do not
treat `libgallium` alone as software rendering: glvnd may map every vendor,
and AMD/Intel drivers live in `libgallium` too.

## Prerequisites

### System Requirements

```bash
# Ubuntu/Debian
sudo apt-get update
sudo apt-get install -y \
  clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  libwebkit2gtk-4.1-dev \
  libstdc++-12-dev rpm fuse libfuse2 wget file \
  flatpak flatpak-builder \
  ruby-full

# Fedora
sudo dnf install -y \
  clang cmake ninja-build pkg-config gtk3-devel xz-devel \
  webkit2gtk4.1-devel \
  libstdc++-devel rpm fuse fuse-libs wget file \
  flatpak flatpak-builder \
  ruby ruby-devel

# Arch
sudo pacman -S \
  clang cmake ninja pkg-config gtk3 xz webkit2gtk-4.1 \
  rpm fuse2 wget file \
  flatpak flatpak-builder \
  ruby
```

### Install Flutter

Follow the [Flutter Linux installation guide](https://docs.flutter.dev/get-started/install/linux).

### Setup Fastlane

```bash
cd linux
bundle install
```

This installs Fastlane and all Ruby dependencies.

## Quick Start

### Build Everything (Full Release)

```bash
# Set environment variables
export SUPABASE_URL="your-supabase-url"
export SUPABASE_ANON_KEY="your-anon-key"

# Or use .env file
cp .env.example .env
# Edit .env with your credentials
source .env

# Build all formats
cd linux
bundle exec fastlane release
```

This will build:
- Flutter Linux binary
- Flatpak package and bundle
- AppImage
- DEB package
- RPM package

**Output files:**
- `chuk_chat-{version}-linux.flatpak`
- `chuk_chat-{version}-x86_64.AppImage`
- `chuk_chat_{version}_amd64.deb`
- `chuk_chat-{version}-1.x86_64.rpm`

## Fastlane Lanes

### Flatpak Lanes

```bash
cd linux

# Build Flatpak repository
bundle exec fastlane build_flatpak

# Build single-file .flatpak bundle
bundle exec fastlane build_flatpak_bundle

# Install locally for testing
bundle exec fastlane install_flatpak
```

### Traditional Package Lanes

```bash
cd linux

# Build AppImage
bundle exec fastlane build_appimage

# Build DEB package
bundle exec fastlane build_deb

# Build RPM package
bundle exec fastlane build_rpm
```

### Utility Lanes

```bash
cd linux

# Build just the Flutter binary (required for AppImage/DEB/RPM)
bundle exec fastlane build_flutter_linux

# Clean all build artifacts
bundle exec fastlane clean
```

## Detailed Usage

### Building Flatpak

Flatpak is built from the manifest file `dev.chuk.chat.yml` which includes Flutter SDK and all dependencies.

```bash
cd linux
bundle exec fastlane build_flatpak
```

**What it does:**
1. Checks if `flatpak-builder` is installed
2. Installs the GNOME Platform 50 runtime if needed (it ships WebKitGTK 4.1)
3. Downloads Flutter SDK (3.24.5 stable)
4. Builds the Flatpak using the manifest
5. Creates a local repository in `repo/`

**Testing:**
```bash
# Install locally
bundle exec fastlane install_flatpak

# Run
flatpak run dev.chuk.chat

# Uninstall
flatpak uninstall dev.chuk.chat
```

**Create distributable bundle:**
```bash
bundle exec fastlane build_flatpak_bundle
```

This creates a single `.flatpak` file users can install directly.

### Building AppImage

AppImage creates a portable executable that runs on any Linux distribution.

```bash
cd linux
bundle exec fastlane build_appimage
```

**What it does:**
1. Builds Flutter Linux binary if not present
2. Uses `scripts/package-linux.sh` to create AppImage
3. Downloads `appimagetool` if needed
4. Creates `chuk_chat-{version}-x86_64.AppImage`

**Testing:**
```bash
chmod +x chuk_chat-*.AppImage
./chuk_chat-*.AppImage
```

### Building DEB Package

DEB packages are for Debian-based distributions (Debian, Ubuntu, Linux Mint, etc.)

```bash
cd linux
bundle exec fastlane build_deb
```

**What it does:**
1. Builds Flutter Linux binary if not present
2. Creates DEB package structure
3. Builds `chuk_chat_{version}_amd64.deb`

**Testing:**
```bash
sudo dpkg -i chuk_chat_*.deb

# Run
chuk_chat

# Uninstall
sudo apt remove chuk_chat
```

### Building RPM Package

RPM packages are for Red Hat-based distributions (Fedora, RHEL, CentOS, openSUSE, etc.)

```bash
cd linux
bundle exec fastlane build_rpm
```

**What it does:**
1. Builds Flutter Linux binary if not present
2. Creates RPM package structure
3. Builds `chuk_chat-{version}-1.x86_64.rpm`

**Testing:**
```bash
sudo rpm -i chuk_chat-*.rpm

# Or on Fedora
sudo dnf install ./chuk_chat-*.rpm

# Run
chuk_chat

# Uninstall
sudo rpm -e chuk_chat
```

## Environment Variables

### Required for Building

```bash
SUPABASE_URL          # Your Supabase project URL
SUPABASE_ANON_KEY     # Your Supabase anonymous key
```

### Optional

```bash
# If not set, credentials will need to be configured at runtime
```

## CI/CD Integration

The GitHub Actions workflow `.github/workflows/build-cross-platform.yml` builds the Linux packages on a release (see `docs/RELEASE_PIPELINE.md`).

### Manual Workflow Trigger

To build locally as CI does:

```bash
# Install all dependencies
sudo apt-get install -y \
  clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  libstdc++-12-dev rpm fuse libfuse2 wget file \
  flatpak flatpak-builder ruby-full

# Setup Flatpak runtimes
sudo flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
sudo flatpak install -y flathub org.gnome.Platform//50 org.gnome.Sdk//50

# Get dependencies
flutter pub get
cd linux && bundle install

# Build everything
export SUPABASE_URL="your-url"
export SUPABASE_ANON_KEY="your-key"
bundle exec fastlane release
```

## Troubleshooting

### Flatpak: "flatpak-builder not found"

```bash
sudo apt install flatpak flatpak-builder
```

### Flatpak: "GNOME Platform not found"

```bash
flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
flatpak install flathub org.gnome.Platform//50 org.gnome.Sdk//50
```

### AppImage: "appimagetool not found"

The build script downloads it automatically. If it fails:

```bash
wget -O appimagetool https://github.com/AppImage/AppImageKit/releases/download/continuous/appimagetool-x86_64.AppImage
chmod +x appimagetool
sudo mv appimagetool /usr/local/bin/
```

### DEB: "dpkg-deb not found"

```bash
sudo apt install dpkg-dev
```

### RPM: "rpmbuild not found"

```bash
# Ubuntu/Debian
sudo apt install rpm

# Fedora
sudo dnf install rpm-build
```

### Build Fails: "SUPABASE_URL not set"

Set environment variables or use `.env` file:

```bash
export SUPABASE_URL="your-url"
export SUPABASE_ANON_KEY="your-key"
```

Or:
```bash
cp .env.example .env
# Edit .env with credentials
source .env
```

### Clean Build

If you encounter issues, clean and rebuild:

```bash
cd linux
bundle exec fastlane clean
bundle exec fastlane release
```

## File Structure

```
chuk_chat/
├── linux/
│   ├── fastlane/
│   │   ├── Fastfile        # Lane definitions
│   │   └── Appfile         # App identifier
│   └── Gemfile             # Ruby dependencies
├── dev.chuk.chat.yml       # Flatpak manifest
├── build_flatpak.sh        # Standalone Flatpak script
├── flatpak/
│   ├── dev.chuk.chat.desktop      # Desktop entry
│   └── dev.chuk.chat.metainfo.xml # AppStream metadata
└── scripts/
    └── package-linux.sh    # AppImage/DEB/RPM packaging
```

## Distribution

### GitHub Releases

All formats are automatically uploaded to GitHub Releases by CI/CD:

```
https://github.com/your-org/chuk_chat/releases/latest
```

### Manual Distribution

**Flatpak:**
- Direct: Share the `.flatpak` file
- Flathub: Submit to Flathub following their [submission guide](https://docs.flathub.org/docs/for-app-authors/submission)

**AppImage:**
- Direct download from website/GitHub
- AppImageHub (community catalog)

**DEB / RPM:**
- The signed apt and dnf repository (see the next section)
- Direct download from the GitHub release. The slim package adds the
  repository when it is installed.

## apt and dnf repository

Linux users get updates through their package manager:
`sudo apt update && sudo apt install --only-upgrade chuk-chat` or
`sudo dnf upgrade chuk-chat`.

- **URL:** `https://chuk-development.github.io/chuk_chat/` (GitHub Pages of
  this repository, deployed from an Actions artifact, so no `gh-pages`
  branch). The page shows the install commands.
- **Code:** `scripts/linux_repo/`. `make_deb.sh` and `make_rpm.sh` build the
  packages (CI calls them), `build_repo.sh` builds and signs the
  repository, `fetch_release_packages.sh` gets the packages from the
  releases, `test_repo_e2e.sh` tests everything in Docker.
- **Workflow:** `.github/workflows/linux-repo.yml`. The `linux-repo` job at
  the end of `build-cross-platform.yml` calls it after each release. You
  can also start it by hand (Actions > "Linux package repository" > Run
  workflow). It does not build the app.

### Install commands for users

Debian, Ubuntu, Linux Mint:

```bash
sudo curl -fsSLo /usr/share/keyrings/chuk-chat.gpg https://chuk-development.github.io/chuk_chat/chuk-chat.gpg
sudo curl -fsSLo /etc/apt/sources.list.d/chuk-chat.sources https://chuk-development.github.io/chuk_chat/chuk-chat.sources
sudo apt update
sudo apt install chuk-chat
```

Fedora, RHEL:

```bash
sudo rpm --import https://chuk-development.github.io/chuk_chat/chuk-chat.asc
sudo curl -fsSLo /etc/yum.repos.d/chuk-chat.repo https://chuk-development.github.io/chuk_chat/chuk-chat.repo
sudo dnf install chuk-chat
```

A user who installs the `.deb` or `.rpm` file from a release gets the
repository too. Then the update commands above work.

### What the packages do

- **`.deb` (`chuk-chat`):** ships `/usr/share/keyrings/chuk-chat.gpg`. The
  `postinst` writes `/etc/apt/sources.list.d/chuk-chat.sources` when no apt
  source names the repository yet (any file name), so there is never a
  duplicate source. `repo=no` in `/etc/default/chuk-chat` stops it.
  `apt remove` deletes the keyring and the source file (only a file with
  the line `# Managed by the chuk-chat package.`). A source without its
  keyring would make `apt update` fail.
- **`.rpm` (`chuk-chat`):** owns `/etc/yum.repos.d/chuk-chat.repo` as
  `%config(noreplace)`. `enabled=0` in that file survives updates. `dnf
  remove` deletes the file. dnf imports the key from `gpgkey=` on first use.
- **Full variant (retired 2026-12, see "HTML artifacts" above):** the package name is `chuk-chat-full`. It conflicts with
  and replaces `chuk-chat`. It is not in the repository (the files are over
  the 100 MB Pages limit) and does not add it. Thus apt never "upgrades" a
  full install to slim.
- **Versions:** `v1.0.115` gives `1.0.115`. The nightly
  `v1.0.116-nightly.2` gives `1.0.116~nightly.2` (output `pkg_version` of the
  version-bump job). The tilde sorts before the stable release in dpkg and
  rpm, so the stable release upgrades a nightly. Old `v1.0.115-pre.2` tags
  gave `1.0.115~pre.2`. Channels: `docs/RELEASES.md`.
- **App:** `UpdateCheckService.linuxUpdatesViaPackageManager` is true when
  `/opt/chuk-chat/chuk_chat` and the repository file exist. Then the update
  notice opens the repository page, not a package download.

### Layout and channels

```
chuk-chat.asc  chuk-chat.gpg  chuk-chat.sources  chuk-chat.repo  index.html
deb/dists/{stable,beta}/{InRelease,Release,Release.gpg,main/binary-{amd64,arm64}/Packages*}
deb/pool/main/c/chuk-chat/*.deb
rpm/{stable,beta}/{x86_64,aarch64}/*.rpm + repodata/repomd.xml(.asc)
```

`stable` has the last 3 stable releases (`KEEP_STABLE`). The suite
`beta` is the Nightly channel. It has the newest stable release and the
newest nightly that is newer (`KEEP_PRE`). The suite keeps the name `beta`,
so that installs that already use it do not break. Users of the Nightly
channel set `Suites: beta` (apt) or enable `[chuk-chat-beta]` (dnf). The GitHub releases are the source of truth: each
run builds the full site again from them. A release without a `.deb` or
`.rpm` asset is not in the repository.

### Signing and the key

- RSA 4096 key, only for this repository, no expiry date. Fingerprint
  `AB7CA4E20BD8247A92758436B97C16390DC1BF79`, user ID "Chuk Chat Linux
  package repository".
- Public key: `scripts/linux_repo/chuk-chat-repo-key.asc` (committed). The
  fingerprint is also in `scripts/linux_repo/common.sh` (`REPO_KEY_FPR`).
  `build_repo.sh` refuses to sign with any other key.
- Private key: Actions secrets `LINUX_REPO_GPG_PRIVATE_KEY` (armored,
  protected with a passphrase) and `LINUX_REPO_GPG_PASSPHRASE`. Only
  `linux-repo.yml` reads them. The build jobs never see the key, because
  they run third-party build code.
- apt: `InRelease` (clear-signed) and `Release.gpg`, SHA512. Users point to
  the key with `Signed-By:`, never `apt-key`.
- rpm: every `.rpm` in the repository is signed (`rpmsign`), and
  `repomd.xml.asc` signs the metadata. The repo file sets `gpgcheck=1` and
  `repo_gpgcheck=1`. The `.rpm` on the release page is not signed; only
  the repository copy is.
- Offline copy of the private key: the owner keeps it in the password
  manager. Without it, a lost secret means a key rotation.

### Key rotation

1. Make a new key (`gpg --quick-gen-key "Chuk Chat Linux package repository" rsa4096 sign never`).
2. Put **both** public keys into `chuk-chat-repo-key.asc`
   (`gpg --armor --export OLD NEW`). The `.deb` ships that keyring, and dnf
   imports all keys from `gpgkey=`.
3. Ship one release that is still signed with the old key. Users get the
   new keyring with it.
4. Then change `REPO_KEY_FPR`, set the two secrets to the new key and run
   the workflow. Remove the old key from the file after some releases.

If the old key leaks: rotate at once and tell users to run the install
commands again (they download the new keyring).

### End-to-end test

```bash
GNUPG_SRC=<gnupg dir with the secret key> PASSPHRASE_FILE=<file> \
  scripts/linux_repo/test_repo_e2e.sh [real-release.deb]
```

It builds dummy packages with the CI scripts, serves the signed repository
on `127.0.0.1:18765` and checks in Debian, Ubuntu and Fedora containers:
install, `apt install --only-upgrade` / `dnf upgrade`, the `.deb`/`.rpm`
adds and removes the repository, the `beta` suite, the opt-out, and that
changed `InRelease`, `Packages`, `repomd.xml` and `.rpm` files are refused.
It downloads only the container images.

### Traps

- GitHub Pages: 100 MB per file, 1 GB per site. `build_repo.sh` stops above
  950 MB. The `-full` packages do not fit.
- The `github-pages` environment allows deploys from `master` and from tags
  `v*` (a tag push release runs on the tag ref).
- The CDN caches files for about 10 minutes. Right after a deploy, `apt
  update` can see a new `InRelease` with an old `Packages` and report a
  hash error. It goes away when you try again.
- dnf5 does not stop on a bad `repomd.xml` signature. It prints "repomd.xml
  GPG signature verification error" and skips the repository. So a broken
  signature shows as "No match for argument: chuk-chat".
- `rpmsign` on Ubuntu needs `__gpg` set to the gpg path, else it says
  "Could not exec gpg".
- `rpm -qi` on RPM 6 shows an empty `Signature` line. Use `rpm -Kv`.
- Debian 13 apt checks signatures with `sqv` (Sequoia), not `gpgv`. It
  refuses SHA1. We sign with SHA512.
- A nightly (or old pre-release) package without a `~` in its version
  clashes with the stable release. `build_repo.sh` skips such files in the
  `beta` suite.
- A shell with `CDPATH` set prints the folder on `cd`. The scripts use
  `CDPATH= cd`.

## Version Management

Version is read from `pubspec.yaml`:

```yaml
version: 1.0.14+4012
```

Format: `MAJOR.MINOR.PATCH+BUILD`

All packages use this version automatically.

## Performance Notes

### Build Times (Approximate)

| Package | Build Time | Size |
|---------|-----------|------|
| Flutter Binary | 2-5 min | ~80 MB |
| Flatpak | 5-15 min | ~100 MB |
| AppImage | 1-2 min | ~90 MB |
| DEB | 1 min | ~80 MB |
| RPM | 1 min | ~80 MB |

**Full release:** ~15-20 minutes (parallel builds not implemented)

### Caching

Fastlane caches:
- Flutter SDK download (in Flatpak)
- Flatpak build artifacts (ccache enabled)
- Ruby gems (via bundler)

First build is slower, subsequent builds are faster.

## References

- [Fastlane Documentation](https://docs.fastlane.tools/)
- [Flatpak Documentation](https://docs.flatpak.org/)
- [AppImage Documentation](https://docs.appimage.org/)
- [Debian Package Guide](https://www.debian.org/doc/manuals/maint-guide/)
- [RPM Packaging Guide](https://rpm-packaging-guide.github.io/)
- [Flutter Linux Desktop](https://docs.flutter.dev/platform-integration/linux)
