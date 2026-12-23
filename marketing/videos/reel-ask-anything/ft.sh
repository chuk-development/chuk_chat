#!/usr/bin/env bash
# Run a Dart entry point of this film headless against the real app code.
# The two defines keep SupabaseConfig away from any .env.
cd "$(dirname "$0")/../../.."
exec flutter test --no-pub --timeout none \
  --dart-define=SUPABASE_URL=http://127.0.0.1:9 --dart-define=SUPABASE_ANON_KEY=local \
  "marketing/videos/reel-ask-anything/$1"
