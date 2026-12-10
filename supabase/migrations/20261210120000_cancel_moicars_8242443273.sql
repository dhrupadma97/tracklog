-- MOICARS PO 8242443273 — cancelled; its days wait for the next PO
--
-- The owner, 10 Dec 2026: "we need to cancel the running manpower PO moi
-- cars - and put comments", and on the 14 days already booked on it: "dont
-- book the days consider as a pending and waiting for PO".
--
-- 8242443273 (MOICARS, vendor 623246, dated 01.10.2026, Rs 1,08,000 for 60
-- days at Rs 1,800) had 14 man-days on it, 24 Nov - 9 Dec 2026. The two
-- older MOICARS POs are full (8242356330: 38 of 38; 8242399275: 60 of 60),
-- so those days, and any new ones, go on the "Waiting for PO" stand-in
-- (MusterService kWaitingForPo = 'WAITING-FOR-PO'; manpower_muster.po_number
-- is NOT NULL). The Muster's "waiting for a PO" card moves them onto the new
-- PO once it is added.
--
-- APPLY ONLY ONCE THE APP VERSION WITH THE "cancelled" STATUS IS LIVE
-- (website and phone apps, v1.73.0): earlier versions ignore po_status when
-- picking the next manpower PO and would book new days straight back onto
-- this one. The supplier stays as recorded (the owner: leave it).

UPDATE public.po_trackers
   SET po_status   = 'cancelled',
       description = 'Cancelled on 10 Dec 2026. Manpower days from 24 Nov 2026 '
                     'are waiting for a new PO.'
 WHERE po_number = '8242443273';

UPDATE public.manpower_muster
   SET po_number = 'WAITING-FOR-PO'
 WHERE po_number = '8242443273';

-- ── Verification ────────────────────────────────────────────────────────────
-- Expect: 8242443273 cancelled with the comment; no muster rows left on it;
-- 14 man-days on WAITING-FOR-PO, 24 Nov - 9 Dec 2026.
SELECT po_number, po_status, description
  FROM public.po_trackers
 WHERE po_number = '8242443273';

SELECT po_number, kind, COUNT(*) AS rows, SUM(head_count) AS man_days,
       MIN(muster_date) AS first_day, MAX(muster_date) AS last_day
  FROM public.manpower_muster
 WHERE po_number IN ('8242443273', 'WAITING-FOR-PO')
 GROUP BY po_number, kind;
