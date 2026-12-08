-- ============================================================
-- NATRAX mail log — every email from a @natrax.in address
-- Migration: 20261207090000_natrax_mails.sql
-- ============================================================
--
-- Filled by the unattended NATRAX automation (tools/outlook): the Outlook
-- script saves each email from @natrax.in, and tool/natrax_ingest.dart writes
-- one row here per email. The Updates tab lists them.
--
-- When an email carries a utilisation / service sheet, the ingest also saves
-- the sheet to recon_months (exactly as the Reconcile tab's upload does) and
-- reconciles it against what the team entered. The outcome lands here:
--   status   = 'logged'     plain correspondence, nothing to process
--              'clear'      sheet reconciled, nothing NATRAX bills above us
--              'concerns'   sheet reconciled, lines that need raising
--              'invoice'    invoice read (and recorded)
--              'error'      something could not be read; see summary
--   concerns = [{title, subtitle, stance, theirs, ours, date, project}]
--
-- The email body is stored because "what did NATRAX tell us, and when" is
-- the point of the log. It is supplier correspondence that only signed-in
-- users can read; the same as the invoices already held here.

BEGIN;

CREATE TABLE IF NOT EXISTS public.natrax_mails (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Outlook's EntryID: re-running the ingest updates, never duplicates.
  entry_id      TEXT NOT NULL UNIQUE,
  received_at   TIMESTAMPTZ NOT NULL,
  from_name     TEXT,
  from_email    TEXT NOT NULL,
  to_list       TEXT,
  cc_list       TEXT,
  subject       TEXT,
  conversation  TEXT,
  body          TEXT,
  attachments   JSONB NOT NULL DEFAULT '[]'::jsonb,
  kind          TEXT NOT NULL DEFAULT 'general'
                CHECK (kind IN ('general', 'utilisation', 'invoice')),
  month         TEXT CHECK (month IS NULL OR month ~ '^\d{4}-\d{2}$'),
  status        TEXT NOT NULL DEFAULT 'logged'
                CHECK (status IN ('logged', 'clear', 'concerns', 'invoice', 'error')),
  summary       TEXT,
  concerns      JSONB NOT NULL DEFAULT '[]'::jsonb,
  processed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  processed_by  TEXT
);

CREATE INDEX IF NOT EXISTS natrax_mails_received
  ON public.natrax_mails (received_at DESC);
CREATE INDEX IF NOT EXISTS natrax_mails_month
  ON public.natrax_mails (month);

-- Read: everyone signed in. Write: TrackLog owners only, the same rule as
-- every other data table (see 20260915050000_writer_whitelist.sql). The
-- automation signs in as an owner, so it passes.
ALTER TABLE public.natrax_mails ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "authenticated_read_natrax_mails" ON public.natrax_mails;
CREATE POLICY "authenticated_read_natrax_mails"
  ON public.natrax_mails FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "writers_manage_natrax_mails" ON public.natrax_mails;
CREATE POLICY "writers_manage_natrax_mails"
  ON public.natrax_mails FOR ALL TO authenticated
  USING (public.can_write_tracklog())
  WITH CHECK (public.can_write_tracklog());

COMMIT;

-- Verification — every row should read OK.
SELECT check_name, CASE WHEN passed THEN 'OK' ELSE 'MISSING' END AS status
FROM (VALUES
  ('table public.natrax_mails', to_regclass('public.natrax_mails') IS NOT NULL),
  ('RLS enabled', COALESCE((SELECT relrowsecurity FROM pg_class
                            WHERE oid = to_regclass('public.natrax_mails')), false)),
  ('policies (expect 2)', (SELECT count(*) FROM pg_policies
                           WHERE schemaname = 'public' AND tablename = 'natrax_mails') = 2)
) AS t(check_name, passed);
