-- 8242443273 — contracted manpower days
--
-- 60 manpower days, per the programme owner (7 Dec 2026). The PO Tracker
-- showed "Days not set on this PO" with 11 man-days already mustered against
-- it. The value is the check: Rs 1,08,000 / 60 = Rs 1,800 a day, the same
-- rate as 8242356330 and 8242399275. A different rate would have meant the
-- day count or the value was misread.
--
-- Value and GST are left as they are; only the day count was missing.

UPDATE public.po_trackers
   SET manpower_days = 60
 WHERE po_number = '8242443273';

-- ── Verification ────────────────────────────────────────────────────────────
-- Expect one row: 60 contracted, rate 1800.00, days_left = 60 - mustered.
SELECT
  p.po_number,
  p.total_po_value                                        AS value_excl_gst,
  p.manpower_days                                         AS days_contracted,
  round(p.total_po_value / NULLIF(p.manpower_days, 0), 2) AS rate_per_day,
  COALESCE(mus.man_days, 0)                               AS days_mustered,
  p.manpower_days - COALESCE(mus.man_days, 0)             AS days_left
FROM public.po_trackers p
LEFT JOIN (
  SELECT po_number, SUM(head_count) AS man_days
    FROM public.manpower_muster GROUP BY po_number
) mus ON mus.po_number = p.po_number
WHERE p.po_number = '8242443273';
