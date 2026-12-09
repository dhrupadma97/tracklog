-- Field apps: the technician's phone entries, and the owner's approval
--
-- Asked for on 9 Dec 2026. The main technician logs each day's manpower
-- attendance (names, in and out time) and the other things used that day
-- (Bisleri water, dead weight, rims, workshop, NATRAX services) in the
-- TrackLog Field app. Nothing he sends touches the records: it waits in
-- field_submissions until the owner approves it in TrackLog (web or the
-- admin app). Approval then writes EXACTLY the rows the web app writes when
-- the same thing is typed in by hand, so the Muster, PO Tracker, Analyser
-- and the Excel backup show it like any other entry:
--
--   manpower attendance  -> manpower_muster, kind 'manpower', head_count
--                           = people present (one row per day per PO)
--   workshop bay used    -> manpower_muster, kind 'workshop'
--   MOICARS dead weight  -> manpower_muster, kind 'deadweight'
--   NATRAX services      -> an "Other Services" MISC engineer_sessions row
--                           plus its session_additional_services lines,
--                           as Manual Entry -> Other Services saves them
--   rims rental, other   -> muster_entries (a record, never a cost)
--   names and times      -> attendance_log (the proof behind head_count)
--
-- Who may send: an account the owner has approved in field_users. Anybody
-- can install the app, so an unknown sign-up can only ask for access.
-- Who may approve: TrackLog writers (public.can_write_tracklog(),
-- 20260915050000), the same accounts that may type the rows in by hand.
--
-- approve_field_submission() runs as the CALLER (security invoker), so the
-- existing write policies still decide what lands. It is one transaction:
-- either every row of an entry is written and the entry is marked approved,
-- or nothing is. p_dry_run does the whole thing and then undoes it, to
-- check an entry against the real tables without changing them.
--
-- Safe to re-run.

BEGIN;

-- ── 1. Technician accounts ───────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.field_users (
  email         TEXT PRIMARY KEY,
  display_name  TEXT NOT NULL DEFAULT '',
  phone         TEXT,
  status        TEXT NOT NULL DEFAULT 'requested'
                CHECK (status IN ('requested', 'approved', 'blocked')),
  requested_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  decided_by    TEXT,
  decided_at    TIMESTAMPTZ
);
ALTER TABLE public.field_users ENABLE ROW LEVEL SECURITY;

-- Whether the signed-in account may send field entries.
CREATE OR REPLACE FUNCTION public.is_field_user()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.field_users f
     WHERE lower(f.email) = lower(auth.jwt() ->> 'email')
       AND f.status = 'approved'
  );
$$;
REVOKE ALL ON FUNCTION public.is_field_user() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_field_user() TO authenticated;

DROP POLICY IF EXISTS "field_users_read" ON public.field_users;
CREATE POLICY "field_users_read" ON public.field_users FOR SELECT TO authenticated
  USING (lower(email) = lower(auth.jwt() ->> 'email') OR public.can_write_tracklog());
-- A new account asks for access for itself, and can only ask.
DROP POLICY IF EXISTS "field_users_request" ON public.field_users;
CREATE POLICY "field_users_request" ON public.field_users FOR INSERT TO authenticated
  WITH CHECK (lower(email) = lower(auth.jwt() ->> 'email')
              AND status = 'requested' AND decided_by IS NULL);
DROP POLICY IF EXISTS "field_users_decide" ON public.field_users;
CREATE POLICY "field_users_decide" ON public.field_users FOR ALL TO authenticated
  USING (public.can_write_tracklog()) WITH CHECK (public.can_write_tracklog());

-- ── 2. The people the technician ticks off ────────────────────────────────
CREATE TABLE IF NOT EXISTS public.manpower_roster (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name        TEXT NOT NULL CHECK (btrim(name) <> ''),
  role        TEXT,
  active      BOOLEAN NOT NULL DEFAULT true,
  created_by  TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS manpower_roster_one_name
  ON public.manpower_roster (lower(btrim(name)));
ALTER TABLE public.manpower_roster ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "manpower_roster_read" ON public.manpower_roster;
CREATE POLICY "manpower_roster_read" ON public.manpower_roster FOR SELECT TO authenticated
  USING (public.can_write_tracklog() OR public.is_field_user());
-- New names arrive inside an entry and join the roster when it is approved.
DROP POLICY IF EXISTS "manpower_roster_manage" ON public.manpower_roster;
CREATE POLICY "manpower_roster_manage" ON public.manpower_roster FOR ALL TO authenticated
  USING (public.can_write_tracklog()) WITH CHECK (public.can_write_tracklog());

-- ── 3. Entries waiting for approval ───────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.field_submissions (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Made on the phone. An entry re-sent after a dropped connection carries
  -- the same id and is refused as a duplicate instead of arriving twice.
  client_id        TEXT NOT NULL UNIQUE,
  entry_date       DATE NOT NULL,
  project_name     TEXT,
  payload          JSONB NOT NULL,
  status           TEXT NOT NULL DEFAULT 'pending'
                   CHECK (status IN ('pending', 'approved', 'rejected', 'withdrawn')),
  submitted_by     UUID NOT NULL DEFAULT auth.uid(),
  submitted_email  TEXT NOT NULL DEFAULT (auth.jwt() ->> 'email'),
  submitted_name   TEXT,
  submitted_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  reviewed_by      TEXT,
  reviewed_at      TIMESTAMPTZ,
  review_note      TEXT,
  -- What was actually written (the owner may leave lines out), and counts.
  approved_payload JSONB,
  merged           JSONB
);
CREATE INDEX IF NOT EXISTS field_submissions_status_date
  ON public.field_submissions (status, entry_date DESC);
ALTER TABLE public.field_submissions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "field_submissions_read" ON public.field_submissions;
CREATE POLICY "field_submissions_read" ON public.field_submissions FOR SELECT TO authenticated
  USING (submitted_by = auth.uid() OR public.can_write_tracklog());
DROP POLICY IF EXISTS "field_submissions_send" ON public.field_submissions;
CREATE POLICY "field_submissions_send" ON public.field_submissions FOR INSERT TO authenticated
  WITH CHECK (submitted_by = auth.uid()
              AND lower(submitted_email) = lower(auth.jwt() ->> 'email')
              AND status = 'pending'
              AND reviewed_by IS NULL AND approved_payload IS NULL AND merged IS NULL
              AND (public.is_field_user() OR public.can_write_tracklog()));
-- The sender may correct or withdraw an entry while it is still waiting,
-- and never mark it approved.
DROP POLICY IF EXISTS "field_submissions_edit_own" ON public.field_submissions;
CREATE POLICY "field_submissions_edit_own" ON public.field_submissions FOR UPDATE TO authenticated
  USING (submitted_by = auth.uid() AND status = 'pending')
  WITH CHECK (submitted_by = auth.uid()
              AND status IN ('pending', 'withdrawn')
              AND reviewed_by IS NULL AND approved_payload IS NULL AND merged IS NULL);
DROP POLICY IF EXISTS "field_submissions_review" ON public.field_submissions;
CREATE POLICY "field_submissions_review" ON public.field_submissions FOR ALL TO authenticated
  USING (public.can_write_tracklog()) WITH CHECK (public.can_write_tracklog());

CREATE OR REPLACE FUNCTION public.touch_field_submissions_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_field_submissions_updated_at ON public.field_submissions;
CREATE TRIGGER trg_field_submissions_updated_at
  BEFORE UPDATE ON public.field_submissions
  FOR EACH ROW EXECUTE FUNCTION public.touch_field_submissions_updated_at();

-- ── 4. Attendance: who was there, and when ────────────────────────────────
CREATE TABLE IF NOT EXISTS public.attendance_log (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  attendance_date  DATE NOT NULL,
  person_name      TEXT NOT NULL CHECK (btrim(person_name) <> ''),
  time_in          TIME,
  time_out         TIME,
  project_name     TEXT,
  po_number        TEXT,
  submission_id    UUID REFERENCES public.field_submissions(id) ON DELETE SET NULL,
  recorded_by      TEXT,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- One row per person per day: re-approving a day corrects it.
CREATE UNIQUE INDEX IF NOT EXISTS attendance_log_one_per_person_day
  ON public.attendance_log (attendance_date, lower(btrim(person_name)));
ALTER TABLE public.attendance_log ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "attendance_log_read" ON public.attendance_log;
CREATE POLICY "attendance_log_read" ON public.attendance_log FOR SELECT TO authenticated
  USING (true);
DROP POLICY IF EXISTS "attendance_log_manage" ON public.attendance_log;
CREATE POLICY "attendance_log_manage" ON public.attendance_log FOR ALL TO authenticated
  USING (public.can_write_tracklog()) WITH CHECK (public.can_write_tracklog());

-- ── 5. Approval: every row of an entry, or none ───────────────────────────
-- p_plan is built by the app (lib/services/field_submission.dart,
-- FieldMergePlan) from the entry, with the POs filled in, and shown to the
-- owner line by line before he approves it:
--   { "muster":   [{muster_date, po_number, kind, head_count, project_name, notes}],
--     "entries":  [{entry_date, item, quantity, rate, project_name, po_number, notes}],
--     "services_session": {started_at, project_name, venue, notes} | null,
--     "service_lines":    [{service_name, quantity, rate, notes}],
--     "attendance":       [{name, time_in, time_out, po_number}] }
CREATE OR REPLACE FUNCTION public.approve_field_submission(
  p_id       UUID,
  p_plan     JSONB,
  p_note     TEXT DEFAULT NULL,
  p_dry_run  BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $$
DECLARE
  v_sub      public.field_submissions%ROWTYPE;
  v_session  UUID;
  v_who      TEXT := auth.jwt() ->> 'email';
  v_muster   INT := 0;
  v_entries  INT := 0;
  v_lines    INT := 0;
  v_people   INT := 0;
  v_names    INT := 0;
  v_result   JSONB;
BEGIN
  IF NOT public.can_write_tracklog() THEN
    RAISE EXCEPTION 'Only a TrackLog writer can approve field entries'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_sub FROM public.field_submissions WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Field entry % not found', p_id;
  END IF;
  IF v_sub.status <> 'pending' THEN
    RAISE EXCEPTION 'This entry is already %', v_sub.status;
  END IF;

  BEGIN
    -- Muster days, on the key the app upserts on, so a day already in the
    -- muster is corrected rather than counted twice. Only manpower carries a
    -- head count (MusterDay.toJson forces the others to 0).
    INSERT INTO public.manpower_muster
           (muster_date, po_number, kind, head_count, project_name, notes)
    SELECT x.muster_date, btrim(x.po_number), x.kind,
           CASE WHEN x.kind = 'manpower' THEN coalesce(x.head_count, 0) ELSE 0 END,
           x.project_name, x.notes
      FROM jsonb_to_recordset(coalesce(p_plan -> 'muster', '[]'::jsonb))
           AS x(muster_date DATE, po_number TEXT, kind TEXT, head_count INT,
                project_name TEXT, notes TEXT)
    ON CONFLICT (muster_date, po_number, kind) DO UPDATE
       SET head_count   = EXCLUDED.head_count,
           project_name = EXCLUDED.project_name,
           notes        = EXCLUDED.notes,
           updated_at   = now();
    GET DIAGNOSTICS v_muster = ROW_COUNT;

    -- Rims rental and anything else: a record of the day, never a cost.
    INSERT INTO public.muster_entries
           (entry_date, item, quantity, rate, project_name, po_number, notes, created_by)
    SELECT x.entry_date, btrim(x.item), coalesce(x.quantity, 1), x.rate,
           x.project_name, nullif(btrim(coalesce(x.po_number, '')), ''), x.notes, v_who
      FROM jsonb_to_recordset(coalesce(p_plan -> 'entries', '[]'::jsonb))
           AS x(entry_date DATE, item TEXT, quantity NUMERIC, rate NUMERIC,
                project_name TEXT, po_number TEXT, notes TEXT);
    GET DIAGNOSTICS v_entries = ROW_COUNT;

    -- NATRAX services: one "Other Services" container, as Manual Entry
    -- makes it, and its lines. total_cost on a line is generated
    -- (quantity * rate), so it is never sent.
    IF jsonb_array_length(coalesce(p_plan -> 'service_lines', '[]'::jsonb)) > 0 THEN
      INSERT INTO public.engineer_sessions
             (engineer_id, track_code, venue, track_name, vehicle_category,
              booking_type, session_status, started_at, ended_at,
              duration_minutes, hourly_rate, total_cost, project_name, notes)
      VALUES (auth.uid(), 'MISC',
              coalesce(p_plan -> 'services_session' ->> 'venue', 'NATRAX'),
              'Other Services', 'below_3_5t', 'standard', 'completed',
              (p_plan -> 'services_session' ->> 'started_at')::timestamptz,
              (p_plan -> 'services_session' ->> 'started_at')::timestamptz,
              0, 0, 0,
              p_plan -> 'services_session' ->> 'project_name',
              p_plan -> 'services_session' ->> 'notes')
      RETURNING id INTO v_session;

      INSERT INTO public.session_additional_services
             (session_id, service_name, quantity, rate, notes)
      SELECT v_session, x.service_name, x.quantity, x.rate, x.notes
        FROM jsonb_to_recordset(p_plan -> 'service_lines')
             AS x(service_name TEXT, quantity NUMERIC, rate NUMERIC, notes TEXT);
      GET DIAGNOSTICS v_lines = ROW_COUNT;
    END IF;

    -- Who was there, and when.
    INSERT INTO public.attendance_log
           (attendance_date, person_name, time_in, time_out, project_name,
            po_number, submission_id, recorded_by)
    SELECT v_sub.entry_date, btrim(x.name), x.time_in, x.time_out,
           v_sub.project_name, x.po_number, p_id, v_who
      FROM jsonb_to_recordset(coalesce(p_plan -> 'attendance', '[]'::jsonb))
           AS x(name TEXT, time_in TIME, time_out TIME, po_number TEXT)
     WHERE btrim(coalesce(x.name, '')) <> ''
    ON CONFLICT (attendance_date, lower(btrim(person_name))) DO UPDATE
       SET time_in       = EXCLUDED.time_in,
           time_out      = EXCLUDED.time_out,
           project_name  = EXCLUDED.project_name,
           po_number     = EXCLUDED.po_number,
           submission_id = EXCLUDED.submission_id,
           recorded_by   = EXCLUDED.recorded_by;
    GET DIAGNOSTICS v_people = ROW_COUNT;

    -- A name typed in on the phone joins the roster for next time.
    INSERT INTO public.manpower_roster (name, created_by)
    SELECT DISTINCT ON (lower(btrim(x.name))) btrim(x.name), v_who
      FROM jsonb_to_recordset(coalesce(p_plan -> 'attendance', '[]'::jsonb))
           AS x(name TEXT)
     WHERE btrim(coalesce(x.name, '')) <> ''
    ON CONFLICT (lower(btrim(name))) DO NOTHING;
    GET DIAGNOSTICS v_names = ROW_COUNT;

    v_result := jsonb_build_object(
      'muster_rows', v_muster, 'other_entries', v_entries,
      'service_session', v_session, 'service_lines', v_lines,
      'people', v_people, 'new_names', v_names);

    UPDATE public.field_submissions
       SET status = 'approved', reviewed_by = v_who, reviewed_at = now(),
           review_note = p_note, approved_payload = p_plan, merged = v_result
     WHERE id = p_id;

    IF p_dry_run THEN
      -- Caught just below: undoes every write in this block.
      RAISE EXCEPTION 'tracklog_dry_run';
    END IF;
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'tracklog_dry_run' THEN
      RETURN v_result || jsonb_build_object('dry_run', true);
    END IF;
    RAISE;
  END;

  RETURN v_result;
END;
$$;
REVOKE ALL ON FUNCTION public.approve_field_submission(UUID, JSONB, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_field_submission(UUID, JSONB, TEXT, BOOLEAN) TO authenticated;

COMMIT;

-- ── Verification (run after) ─────────────────────────────────────────────
-- SELECT to_regclass('public.field_submissions'), to_regclass('public.field_users'),
--        to_regclass('public.manpower_roster'), to_regclass('public.attendance_log');
-- SELECT public.is_field_user();   -- false for the owner, until added
