# Supabase Database Schema

All tables use Row Level Security (RLS) - users can only access their own data.

## Setup

Run migrations in order:
1. `migrations/00_base_schema.sql` - Base tables, RLS policies, and RPC functions
2. `migrations/projects.sql` - Projects feature (optional)
3. `migrations/images_storage.sql` - Image bucket RLS policies
4. `migrations/project_files_storage.sql` - Project files bucket RLS policies (if using projects)

## Storage Buckets

Create these buckets in Supabase Dashboard → Storage (all must be **private**):
- `images` - Encrypted chat images
- `project-files` - Encrypted project file attachments (if using projects feature)

## Tables

### profiles
User profile with credits and free messages tracking.
```sql
id                    UUID PRIMARY KEY REFERENCES auth.users
display_name          TEXT
credits_remaining     DECIMAL DEFAULT 0
free_messages_total   INTEGER DEFAULT 10
free_messages_used    INTEGER DEFAULT 0
notifications_enabled BOOLEAN DEFAULT true
weekly_summary_enabled BOOLEAN DEFAULT false
created_at            TIMESTAMPTZ
updated_at            TIMESTAMPTZ
```

**RLS Policies:**
- SELECT: `auth.uid() = id`
- INSERT: `auth.uid() = id`
- UPDATE: `auth.uid() = id`

### encrypted_chats
Stores encrypted chat conversations.
```sql
id                UUID PRIMARY KEY
user_id           UUID REFERENCES auth.users
encrypted_payload TEXT  -- AES-256-GCM encrypted JSON (messages, customName)
created_at        TIMESTAMPTZ
updated_at        TIMESTAMPTZ
is_starred        BOOLEAN DEFAULT false
image_paths       TEXT[]  -- Supabase Storage paths ("user-uuid/image-uuid.enc")
```

**RLS Policies:**
- SELECT: `auth.uid() = user_id`
- INSERT: `auth.uid() = user_id`
- UPDATE: `auth.uid() = user_id`
- DELETE: `auth.uid() = user_id`

When chat deleted → images in `image_paths` should be manually deleted from storage.

### theme_settings
User theme/appearance preferences.
```sql
user_id          UUID PRIMARY KEY REFERENCES auth.users
theme_mode       TEXT  -- 'light', 'dark', 'system'
accent_color     TEXT  -- Hex color
icon_color       TEXT  -- Hex color
background_color TEXT  -- Hex color
grain_enabled    BOOLEAN DEFAULT true
created_at       TIMESTAMPTZ
updated_at       TIMESTAMPTZ
```

**RLS Policies:**
- SELECT: `auth.uid() = user_id`
- INSERT: `auth.uid() = user_id`
- UPDATE: `auth.uid() = user_id`

### customization_preferences
User behavior/functionality preferences.
```sql
user_id                       UUID PRIMARY KEY REFERENCES auth.users
auto_send_voice_transcription BOOLEAN DEFAULT false
show_reasoning_tokens         BOOLEAN DEFAULT true
show_model_info               BOOLEAN DEFAULT true
image_gen_enabled             BOOLEAN DEFAULT false
image_gen_default_size        TEXT DEFAULT 'landscape_4_3'
image_gen_custom_width        INTEGER DEFAULT 1024
image_gen_custom_height       INTEGER DEFAULT 768
image_gen_use_custom_size     BOOLEAN DEFAULT false
onboarding_completed          BOOLEAN DEFAULT false  -- tour shown once per user
created_at                    TIMESTAMPTZ
updated_at                    TIMESTAMPTZ
```

**RLS Policies:**
- SELECT: `auth.uid() = user_id`
- INSERT: `auth.uid() = user_id`
- UPDATE: `auth.uid() = user_id`

### user_preferences
General user settings (model selection, system prompts).
```sql
user_id       UUID PRIMARY KEY REFERENCES auth.users
preferences   JSONB DEFAULT '{}'
created_at    TIMESTAMPTZ
updated_at    TIMESTAMPTZ
```

**RLS Policies:**
- SELECT: `auth.uid() = user_id`
- INSERT: `auth.uid() = user_id`
- UPDATE: `auth.uid() = user_id`

### projects
Project workspaces (requires `projects.sql` migration).
```sql
id                   UUID PRIMARY KEY
user_id              UUID REFERENCES auth.users
name                 TEXT NOT NULL  -- '🔒' placeholder; real name in encrypted_meta
description          TEXT           -- NULL; real value in encrypted_meta
custom_system_prompt TEXT           -- NULL; real value in encrypted_meta
encrypted_meta       TEXT           -- AES-GCM envelope {v, tbl, row, name, description, custom_system_prompt}
created_at           TIMESTAMPTZ
updated_at           TIMESTAMPTZ
is_archived          BOOLEAN DEFAULT false
```

**RLS Policies:**
- SELECT: `auth.uid() = user_id`
- INSERT: `auth.uid() = user_id`
- UPDATE: `auth.uid() = user_id`
- DELETE: `auth.uid() = user_id`

### project_chats
Many-to-many: projects ↔ chats.
```sql
id         UUID PRIMARY KEY
project_id UUID REFERENCES projects ON DELETE CASCADE
chat_id    UUID REFERENCES encrypted_chats ON DELETE CASCADE
added_at   TIMESTAMPTZ
UNIQUE(project_id, chat_id)
```

**RLS Policies:**
- SELECT: User owns the project
- INSERT: User owns BOTH the project AND the chat
- DELETE: User owns the project

### project_files
Encrypted files attached to projects.
```sql
id                UUID PRIMARY KEY
project_id        UUID REFERENCES projects ON DELETE CASCADE
file_name         TEXT NOT NULL  -- '🔒' placeholder; real name in encrypted_meta
storage_path      TEXT NOT NULL  -- Path in Supabase storage bucket
file_type         TEXT NOT NULL
file_size         INTEGER (max 10MB)
uploaded_at       TIMESTAMPTZ
markdown_summary  TEXT  -- NULL; the file text lives in encrypted_meta
encrypted_meta    TEXT  -- AES-GCM envelope {v, tbl, row, file_name, markdown_summary}
updated_at        TIMESTAMPTZ  -- stamped by trigger; re-seal writes guard on it
```

**RLS Policies:**
- SELECT: User owns the project
- INSERT: User owns the project
- DELETE: User owns the project

Files stored encrypted in `project-files` bucket.

### artifacts / artifact_versions
Editable code/markdown/HTML/drawing panels and their version history.
```sql
-- artifacts
id              TEXT PRIMARY KEY  -- random UUID; legacy rows: the AI slug
chat_id         UUID REFERENCES encrypted_chats ON DELETE CASCADE
user_id         UUID REFERENCES auth.users ON DELETE CASCADE
title           TEXT NOT NULL     -- '🔒' placeholder; real title in encrypted_meta
type            TEXT NOT NULL     -- code | markdown | html | ...
language        TEXT              -- NULL; real value in encrypted_meta
content         TEXT NOT NULL     -- AES-GCM envelope
encrypted_meta  TEXT              -- AES-GCM envelope {v, tbl, row, handle, title, language}
version, is_active, message_id, attachment_path, created_at, updated_at
-- artifact_versions
artifact_id     TEXT REFERENCES artifacts(id) ON DELETE CASCADE ON UPDATE CASCADE
content         TEXT NOT NULL     -- AES-GCM envelope
```

The handle is the name the AI uses (`todo-app`). The app resolves it to the
row id on the client and never sends it to the server as a filter.

### chukdoo_connectors
The encrypted cloud copy of the built-in Chukdoo connector
(`lib/features/connectors/chukdoo/chukdoo_connector_sync.dart`). Owner-only RLS
(`(select auth.uid()) = user_id`), no anon access.
```sql
user_id     UUID PRIMARY KEY REFERENCES auth.users ON DELETE CASCADE
ciphertext  TEXT NOT NULL      -- AES-GCM envelope of a ChukdooRecord
updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
```

### home_pages
The user's Home page (docs/HOME_HTML.md), one row per stored version, sealed
like a chat payload (envelope `v:"2"`). Owner-only RLS, no anon access. A
model edit inserts `version + 1`; a tap updates the newest row; the client
keeps the newest 20.
```sql
user_id     UUID REFERENCES auth.users ON DELETE CASCADE
version     INTEGER NOT NULL CHECK (version > 0)  -- PK (user_id, version)
ciphertext  TEXT NOT NULL      -- AES-GCM envelope of the Home document
created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
```

## Storage RLS Policies

### images bucket
```sql
-- All operations check: bucket_id = 'images' AND auth.uid()::text = folder_name
INSERT: User can upload to their own folder
SELECT: User can read from their own folder
UPDATE: User can update in their own folder
DELETE: User can delete from their own folder
```
Objects: `<user_id>/<uuid>.enc` (picture, JSON envelope),
`<uuid>.file.enc` (other files), `<uuid>.thm` (small display copy of the
picture, compact binary envelope, CHAT-236; deleted with the picture). Only
`.enc` that is not `.file.enc` is listed as a picture.

### project-files bucket
```sql
-- All operations check: bucket_id = 'project-files' AND auth.uid()::text = folder_name
INSERT: User can upload to their own folder
SELECT: User can read from their own folder
UPDATE: User can update in their own folder
DELETE: User can delete from their own folder
```

## RPC Functions

### Free Messages
- `get_free_messages_remaining(p_user_id)` - Returns remaining count (only for own user)
- `increment_free_messages_used(p_user_id)` - Atomically decrements (service role only)

### Credits
- `get_credits_remaining(p_user_id)` - Returns credit balance (only for own user)

**Security Notes:**
- `get_free_messages_remaining` and `get_credits_remaining` verify `p_user_id = auth.uid()`
- `increment_free_messages_used` is restricted to `service_role` only

## Realtime

Two mechanisms. Both only tell the client to pull again. The 30 s polls stay
as the fallback.

**Sync signals (broadcast).** Migration
`supabase/migrations/20261020000000_realtime_sync_signals.sql`. The trigger
function `public.notify_user_change()` calls `realtime.send` on the private
topic `user:<uid>`, event `changed`, payload `{t: table, op, id}`. The signal
never carries row data: applying rows from realtime caused the races fixed in
`dee848a8`. An RLS policy on `realtime.messages` lets an authenticated user
read only their own topic, broadcast only; there is no insert policy.
The client is `lib/features/authentication/services/user_sync_signal_service.dart`. It debounces per
table (750 ms), runs every pull once on each (re)subscribe, and keeps the
channel open only while the app is in the foreground (push notifications
cover the background).

| Table | Client reaction |
|-------|-----------------|
| `encrypted_chats` | `ChatSyncService.syncNow()` |
| `cowork_chats` | `AgentsChatStorageBootstrap.flushNow()` (Agents build only) |
| `agents_chat_pins` | `RosterPins.instance.load(force: true)` (Agents build only) |
| `user_billing` | `UserSyncSignalService.billingChanged` → credit widgets reload |

**postgres_changes.** `user_preferences` and `user_model_providers` keep
their own subscription (`user_model_prefs_realtime_service.dart`).

**No realtime, on purpose:** `profiles`, `projects` and project files,
settings, `usage_logs`, the cowork mirror tables, device tokens and run
notifications. They change rarely, change only on the device that shows them,
are server-side bookkeeping, or already reach the user by push. A pull on
open or on the poll is enough.

## Migrations

Located in `migrations/` folder:

| File | Description | Prerequisites |
|------|-------------|---------------|
| `00_base_schema.sql` | Base tables + RLS + functions | None |
| `projects.sql` | Projects feature | `00_base_schema.sql` |
| `images_storage.sql` | Image bucket RLS | `images` bucket created |
| `project_files_storage.sql` | Project files bucket RLS | `project-files` bucket created |
| `free_messages.sql` | Add free messages to existing profiles | For existing deployments |
| `project_files_markdown.sql` | Add markdown column | For existing projects deployments |
| `image_gen_settings.sql` | Add image gen settings | For existing deployments |

### Applying a migration to production

New migrations live in `supabase/migrations/`. **Never run `supabase db
push` or `supabase migration up --linked`**: the remote migration history
does not match the local file names, so the CLI would replay everything.
Apply the SQL through the Management API instead:

- `POST https://api.supabase.com/v1/projects/xooposctxswumvgtyqlg/database/query`
  with body `{"query": "<sql>"}` (project "Chuk Chat").
- Token: the Supabase CLI login in the Linux keyring (Secret Service,
  attribute `service='Supabase CLI'`, value may carry a
  `go-keyring-base64:` prefix). Read it in-process (Python `secretstorage`),
  never print it.
- Send a `User-Agent` such as `SupabaseCLI/2.72.8`, or Cloudflare answers 403
  (error 1010).
- Check the result with a query on `information_schema.columns` and
  `pg_policies` through the same endpoint.
- The table must exist in production before client code that uses it lands
  on master (a push to master deploys the web app).
- `scripts/check_prod_migrations.py --all` checks every migration's tables,
  columns, functions and policies against production. The pre-push hook
  runs it on the migration files in the push and stops the push when one is
  not applied (skip once: `NO_MIGCHECK=1`). Without the CLI login it warns.
  Reason: on 2026-12-05 the CHAT-177 `cowork_pairings.host_id` column had
  been missing for two weeks; every new install lost its paired computer
  and showed the cloud computer setup instead.
- The pairing mirror client also survives a lagging table: on "column does
  not exist" it falls back to the pre-CHAT-177 shape
  (`SupabaseAgentsPairingCloud.isSchemaLag`).

### Finding database errors (logs, advisors)

`scripts/supabase_inspect.py` asks production with the same keyring login:

```bash
# Postgres errors of the last 72 h, grouped
scripts/supabase_inspect.py logs "select substring(event_message,1,300) m, count() n, max(timestamp) last from logs where source='postgres_logs' and severity_text='ERROR' group by m order by n desc limit 40" 72
# Failed REST calls (4xx/5xx) through the gateway
scripts/supabase_inspect.py logs "select substring(event_message,1,200) m, count() n from logs where source='edge_logs' and (event_message like '%| 4%' or event_message like '%| 5%') group by m order by n desc limit 40" 72
# Lint lists
scripts/supabase_inspect.py get /advisors/security
scripts/supabase_inspect.py get /advisors/performance
```

Traps: the old `logs.all` endpoint and the per-source tables
(`postgres_logs`, `edge_logs`) are gone. There is one ClickHouse table
`logs`; filter with `source = '...'`, nested fields are
`log_attributes['...']`. `select *` is refused. The endpoint throttles
hard (429), the script waits and retries.

Health pass 2026-12-09 (CHAT-222, `20261209000000_db_health.sql`): RPC
grants closed for `anon`, `rate_limits` RLS on, RLS policies with
`(SELECT auth.uid())`, duplicate policies dropped, missing FK indexes,
`user_preferences.preferences` added. Expected advisor rest: two
`authenticated_security_definer_function_executable` warnings
(`get_credits_remaining`, `get_free_messages_remaining`: the app calls
them, both check `p_user_id = auth.uid()`) and `rls_enabled_no_policy`
infos (service-role-only tables, intended).

### Deploying an Edge Function

Functions live in `supabase/functions/<name>/index.ts`. Deploy one with the
CLI login from the keyring (no Docker needed):

```bash
supabase functions deploy <name> --project-ref xooposctxswumvgtyqlg --use-api
supabase functions list --project-ref xooposctxswumvgtyqlg   # check
```

`notify-run` (the host's completion push) was missing in production until
2026-11-12: every run notice ended in `notify: cloud delivery failed: 404`
in `journalctl --user -u agents-manager`. Push to a phone also needs
`FCM_PROJECT_ID` and `FCM_SERVICE_ACCOUNT` as function secrets
(`supabase secrets set`) and a Firebase project with `google-services.json`
in the Android build; neither exists yet. Without them the function marks
the row `pushed_at` and sends nothing.

## Encryption

All sensitive data is encrypted client-side using AES-256-GCM before being stored:
- Chat messages (`encrypted_payload`) and titles (`encrypted_title`)
- Images (stored as encrypted blobs in Storage)
- Project files (stored as encrypted blobs in Storage)
- Row metadata in `encrypted_meta` (`lib/core/encryption/encrypted_meta.dart`):
  artifact handle/title/language, project name/description/system prompt,
  project file name and text

**`encrypted_meta` and old app builds.** The server cannot encrypt (zero
knowledge), so the app seals rows itself: new rows are written sealed, and
each app re-seals the signed-in user's legacy rows in the background when it
loads them. The plaintext columns keep a `'🔒'` placeholder (they carry
non-empty CHECK constraints, and old builds still read them). Old builds keep
writing plaintext; on read, a real plaintext value (not empty, not `'🔒'`)
wins over the sealed one, and the row is re-sealed on the next load.
Every envelope names its row (`tbl` + `row` = table and row id), and the app
refuses an envelope found on any other row: the server cannot move sealed
metadata between rows of the same user. So a row id is chosen on the client
before the insert, and an artifact that gets a new id is sealed again in the
same write.
Migration: `supabase/migrations/20260930000000_encrypted_meta_artifacts_projects.sql`
(apply it before the app ships; it also contains the progress query) and
`20260930010000_project_files_updated_at.sql`. Every re-seal write filters
on the `updated_at` it read, so it never overwrites a newer edit made on
another device in between.

The encryption key is derived from the user's password using PBKDF2 with 600,000 iterations.

## When Supabase is slow (found 2026-11-13)

The project runs on the smallest compute size. Read the cause in this order:

1. **Is the server itself slow?** Time pure CPU work:
   `echo "explain (analyze, timing off, summary on) select count(*) from generate_series(1,2000000)" | python3 scripts/supabase/query.py`.
   Normal: 0.3 to 0.5 s. On 2026-11-13 it was 36 s while the database did
   almost no work (1 % of a core, no disk reads, no replication lag). Then no
   query of ours is the cause: the server is starved. A project restart fixed
   it in three minutes: `python3 scripts/supabase/api.py POST /v1/projects/<ref>/restart`.
   The dashboard shows this state as "CPU 93 %".
2. **Which query costs time now?** `python3 scripts/supabase/load.py 60`
   prints the queries by execution time over the window. The Realtime poll
   (`SELECT wal->>...`, about one call per second) is normal at 5 ms a call;
   at 500 ms a call the server is starved (step 1).
3. **What got it there?** `pg_stat_statements` ordered by `wal_bytes`: the
   update of `encrypted_chats` wrote 12 GB of WAL, because every save writes
   the whole encrypted chat row. Agents threads are throttled since CHAT-91;
   plain chats are not yet.

The scripts read the Supabase CLI token from the keyring and print no secret.
The instance metrics endpoint (`/customer/v1/privileged/metrics`) refused the
legacy service key, the secret key and a self-signed token (401).
