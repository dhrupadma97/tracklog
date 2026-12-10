-- Item register: tyres, vehicles, tools and anything else, in and out
--
-- The owner, 10 Dec 2026: "since its a tire company we get tire entries so
-- many also we need to add the vehicle entries as well whatever the new items
-- we are receiving we need to log … remarks if possible pic". Answers:
--   * the technician (TrackLog Field) logs tyres, vehicles and tools; the
--     owner (Admin app, website) logs those and "other" (any item by name);
--   * NO approval step: an entry goes straight into the register;
--   * tyres are logged per lot (size, brand/pattern, spec, quantity, optional
--     serial/DOT list);
--   * In and Out both, so the register shows what is still on site.
--
-- No prices anywhere: this is a record of goods, not a cost.
--
-- Photos live in the private "item-photos" bucket, at
-- <yyyy-mm>/<client_id>/<n>.<ext>; the row keeps their paths.

CREATE TABLE IF NOT EXISTS public.item_register (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  -- Made on the device. A save re-sent after a dropped connection carries the
  -- same id and is refused as a duplicate instead of arriving twice.
  client_id     TEXT NOT NULL UNIQUE,
  entry_date    DATE NOT NULL,
  direction     TEXT NOT NULL CHECK (direction IN ('in', 'out')),
  kind          TEXT NOT NULL CHECK (kind IN ('tyre', 'vehicle', 'tool', 'other')),
  -- Tyre: brand / pattern. Vehicle: make / model. Tool and other: its name.
  name          TEXT NOT NULL DEFAULT '',
  tyre_size     TEXT,
  -- Tyre spec or test code.
  spec          TEXT,
  quantity      NUMERIC(10, 2) NOT NULL DEFAULT 1 CHECK (quantity > 0),
  -- Tyre serial / DOT numbers, when typed.
  serials       TEXT[] NOT NULL DEFAULT '{}',
  reg_number    TEXT,
  odometer_km   NUMERIC(10, 1),
  -- Received from (in) or sent to (out).
  party         TEXT,
  project_name  TEXT,
  remarks       TEXT,
  photos        TEXT[] NOT NULL DEFAULT '{}',
  created_by    UUID NOT NULL DEFAULT auth.uid(),
  created_name  TEXT,
  source        TEXT NOT NULL DEFAULT 'web' CHECK (source IN ('field', 'admin', 'web')),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- Something to tell the item by.
  CHECK (kind = 'tyre' AND coalesce(btrim(tyre_size), '') <> ''
         OR kind = 'vehicle' AND (coalesce(btrim(reg_number), '') <> '' OR btrim(name) <> '')
         OR kind IN ('tool', 'other') AND btrim(name) <> '')
);
CREATE INDEX IF NOT EXISTS item_register_date ON public.item_register (entry_date DESC, created_at DESC);
ALTER TABLE public.item_register ENABLE ROW LEVEL SECURITY;

-- Read: owners and approved technicians (an Out needs to see what came In).
DROP POLICY IF EXISTS "item_register_read" ON public.item_register;
CREATE POLICY "item_register_read" ON public.item_register FOR SELECT TO authenticated
  USING (public.can_write_tracklog() OR public.is_field_user());

-- Owners: everything.
DROP POLICY IF EXISTS "item_register_owner" ON public.item_register;
CREATE POLICY "item_register_owner" ON public.item_register FOR ALL TO authenticated
  USING (public.can_write_tracklog()) WITH CHECK (public.can_write_tracklog());

-- Technicians: tyres, vehicles and tools, as themselves, from the field app.
DROP POLICY IF EXISTS "item_register_field_add" ON public.item_register;
CREATE POLICY "item_register_field_add" ON public.item_register FOR INSERT TO authenticated
  WITH CHECK (public.is_field_user()
              AND created_by = auth.uid()
              AND source = 'field'
              AND kind IN ('tyre', 'vehicle', 'tool'));

-- With no approval step, a technician can take back their own mistake for a
-- day; after that only the owner can.
DROP POLICY IF EXISTS "item_register_field_delete" ON public.item_register;
CREATE POLICY "item_register_field_delete" ON public.item_register FOR DELETE TO authenticated
  USING (public.is_field_user()
         AND created_by = auth.uid()
         AND created_at > now() - interval '24 hours');

CREATE OR REPLACE FUNCTION public.touch_item_register_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_item_register_updated_at ON public.item_register;
CREATE TRIGGER trg_item_register_updated_at
  BEFORE UPDATE ON public.item_register
  FOR EACH ROW EXECUTE FUNCTION public.touch_item_register_updated_at();

-- ── Photos ──────────────────────────────────────────────────────────────────
-- Private. The phones send JPEGs scaled to 1600 px (a few hundred KB); 8 MB
-- leaves room for a full-size picture from the website.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('item-photos', 'item-photos', FALSE, 8388608,
        ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE
  SET public             = EXCLUDED.public,
      file_size_limit    = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

-- storage.objects is owned by supabase_storage_admin and the SQL editor is
-- sometimes refused on it, so the DDL is wrapped and a failure reported
-- rather than taking the whole migration down. If it is skipped, create the
-- three policies from Storage -> Policies in the dashboard instead.
DO $storage$
DECLARE
  who CONSTANT TEXT := '(public.can_write_tracklog() OR public.is_field_user())';
BEGIN
  EXECUTE 'DROP POLICY IF EXISTS "item_photos_read" ON storage.objects';
  EXECUTE format('CREATE POLICY "item_photos_read" ON storage.objects FOR SELECT TO authenticated'
              || ' USING (bucket_id = ''item-photos'' AND %s)', who);

  EXECUTE 'DROP POLICY IF EXISTS "item_photos_add" ON storage.objects';
  EXECUTE format('CREATE POLICY "item_photos_add" ON storage.objects FOR INSERT TO authenticated'
              || ' WITH CHECK (bucket_id = ''item-photos'' AND %s)', who);

  -- A re-sent save overwrites its own photo (same path), so the sender may
  -- update what they uploaded; owners may tidy anything.
  EXECUTE 'DROP POLICY IF EXISTS "item_photos_update" ON storage.objects';
  EXECUTE 'CREATE POLICY "item_photos_update" ON storage.objects FOR UPDATE TO authenticated'
       || ' USING (bucket_id = ''item-photos'''
       || '        AND (owner_id = auth.uid()::text OR public.can_write_tracklog()))';

  EXECUTE 'DROP POLICY IF EXISTS "item_photos_delete" ON storage.objects';
  EXECUTE 'CREATE POLICY "item_photos_delete" ON storage.objects FOR DELETE TO authenticated'
       || ' USING (bucket_id = ''item-photos'''
       || '        AND (owner_id = auth.uid()::text OR public.can_write_tracklog()))';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE WARNING 'item-photos policies not created (%). Add them from Storage -> Policies.', SQLERRM;
END
$storage$;

-- ── Check ───────────────────────────────────────────────────────────────────
-- Expect: the table with 0 rows, the bucket private, four photo policies.
SELECT count(*) AS item_rows FROM public.item_register;
SELECT id, public, file_size_limit FROM storage.buckets WHERE id = 'item-photos';
SELECT policyname FROM pg_policies
 WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname LIKE 'item_photos_%'
 ORDER BY policyname;
