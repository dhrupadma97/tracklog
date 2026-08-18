-- Which PO a booking is drawn against
--
-- Spend could be attributed to a PO only after the fact, once an invoice
-- arrived naming it as Buyer's Order No. Nothing logged in the app said which
-- PO it was being booked under, so the gap between "what we have consumed" and
-- "what has been billed" could not be seen until the bill turned up.
--
-- POs are an open pool rather than project-allocated, so this is a loose text
-- reference to po_trackers.po_number, not a foreign key: a booking may cite a
-- PO that has not been loaded into the tracker yet, and that should surface as
-- an unmatched reference rather than block the save.

-- 1. Track sessions and the services logged against them
ALTER TABLE public.engineer_sessions
  ADD COLUMN IF NOT EXISTS po_number TEXT;

ALTER TABLE public.session_additional_services
  ADD COLUMN IF NOT EXISTS po_number TEXT;

-- 2. Manpower muster — headcount × days, the MOICARS billing unit.
--    Created idempotently: the table is already live on some environments,
--    where only the po_number column below is new.
CREATE TABLE IF NOT EXISTS public.manpower_muster (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  muster_date DATE NOT NULL,
  head_count INTEGER NOT NULL CHECK (head_count > 0 AND head_count <= 50),
  project_name TEXT,
  day_rate NUMERIC(10, 2) NOT NULL DEFAULT 1800,
  notes TEXT,
  logged_by UUID REFERENCES public.engineer_profiles(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

ALTER TABLE public.manpower_muster
  ADD COLUMN IF NOT EXISTS po_number TEXT;

-- Days worked before the muster existed, carried on the PO itself: the muster
-- is date-keyed, and inventing dated rows for them would fabricate billing
-- detail nobody recorded. Days used = this opening balance + what is mustered.
-- Declared here so this file stands on its own; it is a no-op where the column
-- was already added by hand.
ALTER TABLE public.po_trackers
  ADD COLUMN IF NOT EXISTS manpower_days_opening INTEGER NOT NULL DEFAULT 0;

-- One muster row per date per PO. Two crews on the same day against the same
-- PO is one row with the headcount summed, which is how the days are billed.
CREATE UNIQUE INDEX IF NOT EXISTS uq_manpower_muster_date_po
  ON public.manpower_muster(muster_date, COALESCE(po_number, ''));

-- 3. Indexes for the drawdown rollups
CREATE INDEX IF NOT EXISTS idx_engineer_sessions_po_number
  ON public.engineer_sessions(po_number);
CREATE INDEX IF NOT EXISTS idx_session_additional_services_po_number
  ON public.session_additional_services(po_number);
CREATE INDEX IF NOT EXISTS idx_manpower_muster_po_number
  ON public.manpower_muster(po_number);
CREATE INDEX IF NOT EXISTS idx_manpower_muster_date
  ON public.manpower_muster(muster_date);

-- 4. RLS — mirrors test_resources: everyone authenticated reads, engineers write.
DO $rls$
DECLARE
  engineer_check CONSTANT TEXT :=
    'EXISTS (SELECT 1 FROM public.engineer_profiles ep'
    || ' WHERE ep.id = auth.uid() AND ep.user_role = ''engineer'')';
BEGIN
  EXECUTE 'ALTER TABLE public.manpower_muster ENABLE ROW LEVEL SECURITY';

  EXECUTE 'DROP POLICY IF EXISTS "authenticated_read_manpower_muster" ON public.manpower_muster';
  EXECUTE
    'CREATE POLICY "authenticated_read_manpower_muster" ON public.manpower_muster '
    'FOR SELECT TO authenticated USING (true)';

  EXECUTE 'DROP POLICY IF EXISTS "engineers_manage_manpower_muster" ON public.manpower_muster';
  EXECUTE format(
    'CREATE POLICY "engineers_manage_manpower_muster" ON public.manpower_muster '
    'FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
    engineer_check, engineer_check);
END
$rls$;

-- 5. Verification: consumption per PO from what has been logged, next to the
--    PO's own value. Manpower is counted in man-days (headcount × days) plus
--    the opening balance carried on the PO, per the MOICARS billing unit.
SELECT
  p.po_number,
  p.category,
  COALESCE(p.total_po_value, 0) + COALESCE(p.tax_amount, 0) AS po_incl_tax,
  COALESCE(t.track_spend, 0)                                AS track_logged,
  COALESCE(s.service_spend, 0)                              AS services_logged,
  COALESCE(p.manpower_days_opening, 0)
    + COALESCE(m.man_days, 0)                               AS manpower_days_used
FROM public.po_trackers p
LEFT JOIN (
  SELECT po_number, SUM(total_cost) AS track_spend
    FROM public.engineer_sessions
   WHERE po_number IS NOT NULL AND session_status = 'completed'
   GROUP BY po_number
) t ON t.po_number = p.po_number
LEFT JOIN (
  SELECT po_number, SUM(total_cost) AS service_spend
    FROM public.session_additional_services
   WHERE po_number IS NOT NULL
   GROUP BY po_number
) s ON s.po_number = p.po_number
LEFT JOIN (
  SELECT po_number, SUM(head_count) AS man_days
    FROM public.manpower_muster
   WHERE po_number IS NOT NULL
   GROUP BY po_number
) m ON m.po_number = p.po_number
ORDER BY p.po_number;
