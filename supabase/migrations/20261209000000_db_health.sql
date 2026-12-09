-- CHAT-222: database health pass (2026-12-09).
-- Found with the Supabase log stream and the security/performance advisors.
-- Every statement is idempotent; apply through the Management API
-- (docs/DATABASE.md, "Applying a migration to production").

-- 1. SECURITY DEFINER functions were executable by anon/authenticated.
--    increment_free_messages_used(p_user_id) let anyone use up another
--    user's free messages; check_rate_limit could fill rate_limits;
--    get_credits_remaining skipped its own guard for anon (auth.uid() NULL).
--    The api_server calls them with the service role. The app only calls
--    get_credits_remaining for its own id (guarded), so authenticated keeps
--    that one. Trigger functions need no EXECUTE grant to fire.
REVOKE EXECUTE ON FUNCTION public.check_rate_limit(uuid, text, integer) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.compute_rollover_bank(uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.increment_free_messages_used(uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.get_credits_remaining(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_free_messages_remaining(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.create_user_billing() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.encrypted_chats_touch_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_credits_rollover_enable() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.set_default_model_for_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.update_timestamp() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_rate_limit(uuid, text, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.compute_rollover_bank(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.increment_free_messages_used(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_credits_remaining(uuid) TO service_role, authenticated;
GRANT EXECUTE ON FUNCTION public.get_free_messages_remaining(uuid) TO service_role, authenticated;

-- 2. rate_limits had RLS off: anon could read and write every counter.
--    Only check_rate_limit (definer, owner bypasses RLS) and the service
--    role touch it.
ALTER TABLE public.rate_limits ENABLE ROW LEVEL SECURITY;

-- 3. Functions with a mutable search_path.
ALTER FUNCTION public.update_updated_at_column() SET search_path = public, pg_temp;
ALTER FUNCTION public.update_updated_at() SET search_path = public, pg_temp;
ALTER FUNCTION public.cowork_chats_touch_updated_at() SET search_path = public, pg_temp;
ALTER FUNCTION public.get_free_messages_remaining(uuid) SET search_path = public, pg_temp;

-- 4. Redundant permissive policies (each one is evaluated on every row).
--    service_role has BYPASSRLS, so "service role full access" policies
--    never grant anything; the others duplicate a policy that stays.
DROP POLICY IF EXISTS "Service role full access" ON public.user_billing;
DROP POLICY IF EXISTS "Service role full access on subscriptions" ON public.subscriptions;
DROP POLICY IF EXISTS "Users can select own subscriptions" ON public.subscriptions;
DROP POLICY IF EXISTS "Users can view their own projects" ON public.projects;

-- 5. auth.uid() once per statement, not once per row (initplan).
ALTER POLICY "users manage their own chat pins" ON public.agents_chat_pins
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can delete their own tool preferences" ON public.user_tool_preferences
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "cloud_boxes_select_own" ON public.cloud_boxes
  USING ((user_id = (SELECT auth.uid())));

ALTER POLICY "Users can view their own artifacts" ON public.artifacts
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can insert their own artifacts" ON public.artifacts
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can update their own artifacts" ON public.artifacts
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can delete their own artifacts" ON public.artifacts
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can view their own artifact versions" ON public.artifact_versions
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can insert their own artifact versions" ON public.artifact_versions
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can update their own artifact versions" ON public.artifact_versions
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can delete their own artifact versions" ON public.artifact_versions
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can select own billing" ON public.user_billing
  USING ((user_id = (SELECT auth.uid())));

ALTER POLICY "Users can view their own tool preferences" ON public.user_tool_preferences
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can insert their own tool preferences" ON public.user_tool_preferences
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can update their own tool preferences" ON public.user_tool_preferences
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users manage own service credentials" ON public.service_credentials
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can view own or public assistants" ON public.assistants
  USING ((((SELECT auth.uid()) = user_id) OR (is_public = true)));

ALTER POLICY "Users can create their own assistants" ON public.assistants
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can update their own assistants" ON public.assistants
  USING (((SELECT auth.uid()) = user_id))
  WITH CHECK (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can delete their own assistants" ON public.assistants
  USING (((SELECT auth.uid()) = user_id));

ALTER POLICY "Users can view assistant chats for their own assistants" ON public.assistant_chats
  USING ((EXISTS ( SELECT 1
   FROM assistants
  WHERE ((assistants.id = assistant_chats.assistant_id) AND ((assistants.user_id = (SELECT auth.uid())) OR (assistants.is_public = true))))));

ALTER POLICY "Users can link chats to their own assistants" ON public.assistant_chats
  WITH CHECK ((((EXISTS ( SELECT 1
   FROM assistants
  WHERE ((assistants.id = assistant_chats.assistant_id) AND (assistants.user_id = (SELECT auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM assistants
  WHERE ((assistants.id = assistant_chats.assistant_id) AND (assistants.is_public = true))))) AND (EXISTS ( SELECT 1
   FROM encrypted_chats
  WHERE ((encrypted_chats.id = assistant_chats.chat_id) AND (encrypted_chats.user_id = (SELECT auth.uid())))))));

ALTER POLICY "Users can unlink chats from their own assistants" ON public.assistant_chats
  USING ((EXISTS ( SELECT 1
   FROM encrypted_chats
  WHERE ((encrypted_chats.id = assistant_chats.chat_id) AND (encrypted_chats.user_id = (SELECT auth.uid()))))));

ALTER POLICY "Users can view own or public workspaces" ON public.projects
  USING ((((SELECT auth.uid()) = user_id) OR (is_public = true)));

ALTER POLICY "Users can add chats to their own projects" ON public.project_chats
  WITH CHECK (((EXISTS ( SELECT 1
   FROM projects
  WHERE ((projects.id = project_chats.project_id) AND (projects.user_id = (SELECT auth.uid()))))) AND (EXISTS ( SELECT 1
   FROM encrypted_chats
  WHERE ((encrypted_chats.id = project_chats.chat_id) AND (encrypted_chats.user_id = (SELECT auth.uid())))))));

-- 6. Foreign keys without a covering index (slow cascades and joins).
CREATE INDEX IF NOT EXISTS agent_mail_waits_mailbox_id_idx ON public.agent_mail_waits (mailbox_id);
CREATE INDEX IF NOT EXISTS agent_mail_waits_message_id_idx ON public.agent_mail_waits (message_id);
CREATE INDEX IF NOT EXISTS artifact_versions_user_id_idx ON public.artifact_versions (user_id);
CREATE INDEX IF NOT EXISTS cloud_boxes_migration_target_id_idx ON public.cloud_boxes (migration_target_id);
CREATE INDEX IF NOT EXISTS contract_cancellations_user_id_idx ON public.contract_cancellations (user_id);

-- 7. The developer-options toggle syncs through user_preferences.preferences
--    (lib/services/developer_options_service.dart); the column was missing,
--    so every sync logged "column user_preferences.preferences does not exist".
ALTER TABLE public.user_preferences ADD COLUMN IF NOT EXISTS preferences jsonb NOT NULL DEFAULT '{}'::jsonb;
