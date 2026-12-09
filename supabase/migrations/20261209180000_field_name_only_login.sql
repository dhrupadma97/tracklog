-- TrackLog Field: the technician signs in with only a name (9 Dec 2026).
--
-- The app uses Supabase anonymous sign-in: the phone gets its own account
-- with no email, and the owner approves that phone in Approvals →
-- Technicians. RUN THIS BEFORE switching on "Allow anonymous sign-ins"
-- (Authentication → Sign In / Providers). An anonymous account is a normal
-- signed-in account to the database, and most TrackLog tables let every
-- signed-in account read them, so without step 3 anyone with the public
-- APK could read sessions, invoices and POs without even an email.
--
-- 1. field_users is keyed by the account (user_id), not the email; email
--    stays for older email accounts. is_field_user() and the policies match
--    either.
-- 2. field_submissions.submitted_email may be empty (no email to record).
-- 3. A RESTRICTIVE policy on every other public table, and on storage,
--    shuts anonymous accounts out. Restrictive policies are AND-ed with the
--    existing ones, so nothing changes for email accounts. projects and
--    project_status stay readable: the field app lists programmes from them.
-- 4. handle_new_engineer() skips accounts with no email: engineer_profiles
--    requires one, and the failed insert would refuse the sign-in itself.
-- 5. Three rental functions run with the owner's rights (SECURITY DEFINER)
--    and were executable by PUBLIC, including the anon key in the public web
--    bundle. They are now for signed-in accounts only.
--
-- Safe to run more than once. Ends by listing any public table WITHOUT row
-- level security: such a table ignores every policy here, so a row in that
-- result needs a look before the setting is switched on.

BEGIN;

-- ── 1. field_users by account ──────────────────────────────────────────
ALTER TABLE public.field_users ADD COLUMN IF NOT EXISTS id UUID NOT NULL DEFAULT gen_random_uuid();
ALTER TABLE public.field_users ADD COLUMN IF NOT EXISTS user_id UUID DEFAULT auth.uid();
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_constraint
              WHERE conrelid = 'public.field_users'::regclass AND contype = 'p'
                AND conname = 'field_users_pkey'
                AND pg_get_constraintdef(oid) ILIKE '%(email)%') THEN
    ALTER TABLE public.field_users DROP CONSTRAINT field_users_pkey;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'public.field_users'::regclass AND contype = 'p') THEN
    ALTER TABLE public.field_users ADD CONSTRAINT field_users_pkey PRIMARY KEY (id);
  END IF;
END $$;
ALTER TABLE public.field_users ALTER COLUMN email DROP NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS field_users_one_account ON public.field_users (user_id)
  WHERE user_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS field_users_one_email ON public.field_users (lower(email))
  WHERE email IS NOT NULL;

CREATE OR REPLACE FUNCTION public.is_field_user()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.field_users f
     WHERE f.status = 'approved'
       AND (f.user_id = auth.uid()
            OR (f.email IS NOT NULL AND lower(f.email) = lower(auth.jwt() ->> 'email')))
  );
$$;
REVOKE ALL ON FUNCTION public.is_field_user() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_field_user() TO authenticated;

DROP POLICY IF EXISTS "field_users_read" ON public.field_users;
CREATE POLICY "field_users_read" ON public.field_users FOR SELECT TO authenticated
  USING (user_id = auth.uid()
         OR (email IS NOT NULL AND lower(email) = lower(auth.jwt() ->> 'email'))
         OR public.can_write_tracklog());
DROP POLICY IF EXISTS "field_users_request" ON public.field_users;
CREATE POLICY "field_users_request" ON public.field_users FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid()
              AND (email IS NULL OR lower(email) = lower(auth.jwt() ->> 'email'))
              AND status = 'requested' AND decided_by IS NULL AND decided_at IS NULL);

-- ── 2. Entries from an account with no email ──────────────────────────
ALTER TABLE public.field_submissions ALTER COLUMN submitted_email DROP NOT NULL;
DROP POLICY IF EXISTS "field_submissions_send" ON public.field_submissions;
CREATE POLICY "field_submissions_send" ON public.field_submissions FOR INSERT TO authenticated
  WITH CHECK (submitted_by = auth.uid()
              AND (submitted_email IS NULL OR lower(submitted_email) = lower(auth.jwt() ->> 'email'))
              AND status = 'pending'
              AND reviewed_by IS NULL AND approved_payload IS NULL AND merged IS NULL
              AND (public.is_field_user() OR public.can_write_tracklog()));

-- ── 3. Anonymous accounts: technician tables only ─────────────────────
CREATE OR REPLACE FUNCTION public.is_anonymous_user()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false);
$$;
GRANT EXECUTE ON FUNCTION public.is_anonymous_user() TO authenticated, anon;

DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT c.relname
      FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p')
  LOOP
    IF t.relname IN ('field_users', 'field_submissions', 'manpower_roster') THEN
      CONTINUE;  -- their own policies already limit a technician to their rows
    END IF;
    EXECUTE format('DROP POLICY IF EXISTS tracklog_no_anonymous ON public.%I', t.relname);
    EXECUTE format('DROP POLICY IF EXISTS tracklog_no_anonymous_insert ON public.%I', t.relname);
    EXECUTE format('DROP POLICY IF EXISTS tracklog_no_anonymous_update ON public.%I', t.relname);
    EXECUTE format('DROP POLICY IF EXISTS tracklog_no_anonymous_delete ON public.%I', t.relname);
    IF t.relname IN ('projects', 'project_status') THEN
      -- The field app reads the programme list; it never writes these.
      EXECUTE format('CREATE POLICY tracklog_no_anonymous_insert ON public.%I AS RESTRICTIVE '
                     'FOR INSERT TO authenticated WITH CHECK (NOT public.is_anonymous_user())', t.relname);
      EXECUTE format('CREATE POLICY tracklog_no_anonymous_update ON public.%I AS RESTRICTIVE '
                     'FOR UPDATE TO authenticated USING (NOT public.is_anonymous_user())', t.relname);
      EXECUTE format('CREATE POLICY tracklog_no_anonymous_delete ON public.%I AS RESTRICTIVE '
                     'FOR DELETE TO authenticated USING (NOT public.is_anonymous_user())', t.relname);
    ELSE
      EXECUTE format('CREATE POLICY tracklog_no_anonymous ON public.%I AS RESTRICTIVE '
                     'FOR ALL TO authenticated USING (NOT public.is_anonymous_user()) '
                     'WITH CHECK (NOT public.is_anonymous_user())', t.relname);
    END IF;
  END LOOP;
END $$;

-- Invoice PDFs and other files.
DROP POLICY IF EXISTS tracklog_no_anonymous ON storage.objects;
CREATE POLICY tracklog_no_anonymous ON storage.objects AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (NOT public.is_anonymous_user()) WITH CHECK (NOT public.is_anonymous_user());

-- ── 4. No engineer profile for an account with no email ───────────────
CREATE OR REPLACE FUNCTION public.handle_new_engineer()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    -- Field-app phones sign in with no email (anonymous); engineer_profiles
    -- needs one, and an error here would refuse the sign-in itself.
    IF NEW.email IS NULL THEN
        RETURN NEW;
    END IF;
    INSERT INTO public.engineer_profiles (id, engineer_name, engineer_id, email, department)
    VALUES (
        NEW.id,
        COALESCE(NEW.raw_user_meta_data->>'engineer_name', split_part(NEW.email, '@', 1)),
        COALESCE(NEW.raw_user_meta_data->>'engineer_id', 'ENG-' || substring(NEW.id::TEXT, 1, 6)),
        NEW.email,
        COALESCE(NEW.raw_user_meta_data->>'department', 'Tyre Testing')
    )
    ON CONFLICT (id) DO UPDATE SET
        engineer_name = EXCLUDED.engineer_name,
        engineer_id = COALESCE(EXCLUDED.engineer_id, engineer_profiles.engineer_id),
        email = EXCLUDED.email,
        department = EXCLUDED.department,
        updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
EXCEPTION
    WHEN unique_violation THEN
        UPDATE public.engineer_profiles
        SET
            engineer_name = COALESCE(NEW.raw_user_meta_data->>'engineer_name', split_part(NEW.email, '@', 1)),
            email = NEW.email,
            updated_at = CURRENT_TIMESTAMP
        WHERE id = NEW.id;
        RETURN NEW;
END;
$$;

-- ── 5. Rental functions: signed-in accounts only ──────────────────────
REVOKE ALL ON FUNCTION public.update_all_rental_costs() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_all_rental_costs() TO authenticated;
REVOKE ALL ON FUNCTION public.return_sand_bag_rental(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.return_sand_bag_rental(UUID, UUID) TO authenticated;
REVOKE ALL ON FUNCTION public.return_instrument_rental(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.return_instrument_rental(UUID, UUID) TO authenticated;

COMMIT;

-- Any public table without row level security ignores every policy above.
-- No rows here is the good result.
SELECT c.relname AS table_without_row_security
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND NOT c.relrowsecurity
 ORDER BY 1;
