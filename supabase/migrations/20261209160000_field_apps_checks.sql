-- Field apps: two fixes from the review of 9 Dec 2026, on top of
-- 20261209120000_field_apps.sql. Safe to run more than once.
--
-- 1. Approving an old version. approve_field_submission() writes the plan the
--    owner's card built from the entry as it was loaded. The technician may
--    correct a waiting entry meanwhile, and that correction was then lost:
--    the older version was merged and the entry marked approved. The app now
--    calls approve_field_submission_checked(), which locks the row, refuses if
--    the date, programme or contents differ from what the card showed, and
--    only then runs the approval in the same transaction.
--
-- 2. attendance_log was readable by every signed-in account. The field app's
--    download is public and anyone can create an account from it; an account
--    still waiting for access could read every worker's name and times. Reads
--    now match manpower_roster: owners (writers) and approved field users.

BEGIN;

CREATE OR REPLACE FUNCTION public.approve_field_submission_checked(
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
  v_row public.field_submissions%ROWTYPE;
  v_exp JSONB := p_plan -> 'expected';
BEGIN
  SELECT * INTO v_row FROM public.field_submissions WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Field entry % not found', p_id;
  END IF;
  -- jsonb compares by value: key order and 2 vs 2.0 do not matter.
  IF v_exp IS NOT NULL AND (
       v_row.payload      IS DISTINCT FROM (v_exp -> 'payload')
    OR v_row.entry_date   IS DISTINCT FROM (v_exp ->> 'entry_date')::date
    OR v_row.project_name IS DISTINCT FROM (v_exp ->> 'project_name')
  ) THEN
    RAISE EXCEPTION 'The technician changed this entry after you opened it. Reload and check it again.';
  END IF;
  RETURN public.approve_field_submission(p_id, p_plan - 'expected', p_note, p_dry_run);
END;
$$;

REVOKE ALL ON FUNCTION public.approve_field_submission_checked(UUID, JSONB, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_field_submission_checked(UUID, JSONB, TEXT, BOOLEAN) TO authenticated;

DROP POLICY IF EXISTS "attendance_log_read" ON public.attendance_log;
CREATE POLICY "attendance_log_read" ON public.attendance_log FOR SELECT TO authenticated
  USING (public.can_write_tracklog() OR public.is_field_user());

COMMIT;

-- ── Verification (run after) ──────────────────────────────────────────────
-- SELECT to_regprocedure('public.approve_field_submission_checked(uuid,jsonb,text,boolean)');
