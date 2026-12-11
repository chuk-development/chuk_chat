#!/bin/bash
# nightly.sh - Cut a nightly now, without waiting for the 02:00 UTC schedule.
#
# Triggers build-cross-platform.yml with nightly=true. The workflow tags it
# v<next>-nightly.N (<next> = the next stable version, N counts up per
# night), builds with Agents on, marks the GitHub release as pre-release and
# keeps it out of the "Latest" slot. It keeps the newest 7 nightlies.
# See docs/RELEASES.md.
#
# Usage:
#   ./scripts/nightly.sh            # Android + Linux x64/arm64 + Windows
#   ./scripts/nightly.sh all        # also macOS
#
# A stable release is the same workflow without nightly, see CLAUDE.md
# "Creating a Release".

set -e

WORKFLOW="build-cross-platform.yml"
REF="${NIGHTLY_REF:-master}"
MAC=false
[ "${1:-}" = "all" ] && MAC=true

echo "Triggering nightly build on ref '$REF'..."
gh workflow run "$WORKFLOW" \
  --ref "$REF" \
  --field build_android=true \
  --field build_linux_x64=true \
  --field build_linux_arm64=true \
  --field build_windows=true \
  --field build_macos="$MAC" \
  --field build_ios=false \
  --field enable_signing=true \
  --field enable_agents=true \
  --field nightly=true

echo "Triggered. Watch it:  gh run watch \$(gh run list --workflow=$WORKFLOW --limit 1 --json databaseId --jq '.[0].databaseId')"
