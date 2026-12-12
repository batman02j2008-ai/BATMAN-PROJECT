-- ============================================================================
-- DARK KNIGHT — GOTHAM NUTRITION COMMAND CENTER (Dual-Mode Cloud SQL Schema)
-- ============================================================================
-- Run this complete file once in your Supabase Dashboard -> SQL Editor.
-- Safe to re-run (idempotent) AND safely migrates existing v3 single-mode
-- tables in-place (existing rows are preserved under mode = 'bat').
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- 0. SAFE IN-PLACE MIGRATION FROM PREVIOUS SINGLE-MODE SCHEMA (IF PRESENT)
-- ----------------------------------------------------------------------------

DO $$
BEGIN
  -- 0A. profiles: migrate theme_mode -> active_mode and add timezone
  IF to_regclass('public.profiles') IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'theme_mode'
    ) AND NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'active_mode'
    ) THEN
      ALTER TABLE public.profiles RENAME COLUMN theme_mode TO active_mode;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'active_mode'
    ) THEN
      ALTER TABLE public.profiles ADD COLUMN active_mode text NOT NULL DEFAULT 'man';
    END IF;

    UPDATE public.profiles SET active_mode = 'man' WHERE active_mode NOT IN ('bat', 'man') OR active_mode IS NULL;

    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'profiles' AND column_name = 'timezone'
    ) THEN
      ALTER TABLE public.profiles ADD COLUMN timezone text NOT NULL DEFAULT 'UTC';
    END IF;
  END IF;

  -- 0B. user_settings: migrate (user_id) with targets_bat/targets_man -> (user_id, mode)
  IF to_regclass('public.user_settings') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_settings' AND column_name = 'mode'
  ) THEN
    ALTER TABLE public.user_settings ADD COLUMN mode text;
    ALTER TABLE public.user_settings ADD COLUMN targets jsonb;
    ALTER TABLE public.user_settings ADD COLUMN quick_add_presets jsonb;

    UPDATE public.user_settings
    SET
      mode = 'bat',
      targets = COALESCE(targets_bat, '{"calories":3300,"protein":200,"carbs":380,"fats":95,"fiber":38,"water":4000}'::jsonb),
      quick_add_presets = COALESCE(belt_presets, '[{"id":"b1","metric":"calories","amount":100},{"id":"b2","metric":"calories","amount":250},{"id":"b3","metric":"calories","amount":500},{"id":"b4","metric":"protein","amount":10},{"id":"b5","metric":"carbs","amount":25},{"id":"b6","metric":"fats","amount":10},{"id":"b7","metric":"fiber","amount":5}]'::jsonb)
    WHERE mode IS NULL;

    ALTER TABLE public.user_settings DROP CONSTRAINT IF EXISTS user_settings_pkey;
    ALTER TABLE public.user_settings ALTER COLUMN mode SET NOT NULL;
    ALTER TABLE public.user_settings ALTER COLUMN targets SET NOT NULL;
    ALTER TABLE public.user_settings ALTER COLUMN quick_add_presets SET NOT NULL;
    ALTER TABLE public.user_settings ADD CONSTRAINT user_settings_mode_check CHECK (mode IN ('bat', 'man'));
    ALTER TABLE public.user_settings ADD CONSTRAINT user_settings_pkey PRIMARY KEY (user_id, mode);

    -- Create separate MAN MODE settings row from targets_man if targets_man existed
    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'user_settings' AND column_name = 'targets_man'
    ) THEN
      INSERT INTO public.user_settings (
        user_id, mode, targets, quick_add_presets, count_hydration_in_streak, sound, vibration, updated_at
      )
      SELECT
        user_id,
        'man',
        COALESCE(targets_man, '{"calories":3300,"protein":200,"carbs":380,"fats":95,"fiber":38,"water":4000}'::jsonb),
        quick_add_presets,
        count_hydration_in_streak,
        sound,
        vibration,
        updated_at
      FROM public.user_settings
      WHERE mode = 'bat'
      ON CONFLICT (user_id, mode) DO NOTHING;

      ALTER TABLE public.user_settings DROP COLUMN IF EXISTS targets_bat;
      ALTER TABLE public.user_settings DROP COLUMN IF EXISTS targets_man;
      ALTER TABLE public.user_settings DROP COLUMN IF EXISTS belt_presets;
    END IF;
  END IF;

  -- 0C. entries: add mode (backfill 'bat'), rename slot -> category & logged_at -> created_at, widen amount
  IF to_regclass('public.entries') IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'entries' AND column_name = 'mode'
    ) THEN
      ALTER TABLE public.entries ADD COLUMN mode text NOT NULL DEFAULT 'bat';
      UPDATE public.entries SET mode = 'bat' WHERE mode IS NULL;
      ALTER TABLE public.entries ADD CONSTRAINT entries_mode_check CHECK (mode IN ('bat', 'man'));
    END IF;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'entries' AND column_name = 'slot'
    ) AND NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'entries' AND column_name = 'category'
    ) THEN
      ALTER TABLE public.entries RENAME COLUMN slot TO category;
    END IF;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'entries' AND column_name = 'logged_at'
    ) AND NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'entries' AND column_name = 'created_at'
    ) THEN
      ALTER TABLE public.entries RENAME COLUMN logged_at TO created_at;
    END IF;

    BEGIN
      ALTER TABLE public.entries ALTER COLUMN amount TYPE numeric(10,2);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END IF;

  -- 0D. daily_summaries: switch unique/PK to (user_id, mode, summary_date)
  IF to_regclass('public.daily_summaries') IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'daily_summaries' AND column_name = 'mode'
    ) THEN
      ALTER TABLE public.daily_summaries ADD COLUMN mode text NOT NULL DEFAULT 'bat';
    END IF;
    UPDATE public.daily_summaries SET mode = 'bat' WHERE mode NOT IN ('bat', 'man') OR mode IS NULL;

    IF EXISTS (
      SELECT 1 FROM information_schema.table_constraints
      WHERE table_schema = 'public' AND table_name = 'daily_summaries' AND constraint_name = 'daily_summaries_user_date_unique'
    ) THEN
      ALTER TABLE public.daily_summaries DROP CONSTRAINT daily_summaries_user_date_unique;
      ALTER TABLE public.daily_summaries DROP CONSTRAINT IF EXISTS daily_summaries_pkey;
      ALTER TABLE public.daily_summaries ADD CONSTRAINT daily_summaries_pkey PRIMARY KEY (user_id, mode, summary_date);
    END IF;
  END IF;

  -- 0E. achievements: migrate to PK (user_id, mode, achieve_date, achieve_type)
  IF to_regclass('public.achievements') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'achievements' AND column_name = 'mode'
  ) THEN
    ALTER TABLE public.achievements ADD COLUMN mode text NOT NULL DEFAULT 'bat';
    UPDATE public.achievements SET mode = 'bat' WHERE mode IS NULL;
    ALTER TABLE public.achievements ADD CONSTRAINT achievements_mode_check CHECK (mode IN ('bat', 'man'));

    -- Deduplicate before enforcing (user_id, mode, achieve_date, achieve_type)
    DELETE FROM public.achievements a
    USING public.achievements b
    WHERE a.ctid < b.ctid
      AND a.user_id = b.user_id
      AND a.mode = b.mode
      AND a.achieve_date = b.achieve_date
      AND a.achieve_type = b.achieve_type;

    ALTER TABLE public.achievements DROP CONSTRAINT IF EXISTS achievements_user_key_unique;
    ALTER TABLE public.achievements DROP CONSTRAINT IF EXISTS achievements_pkey;
    ALTER TABLE public.achievements DROP COLUMN IF EXISTS id;
    ALTER TABLE public.achievements DROP COLUMN IF EXISTS achievement_key;
    ALTER TABLE public.achievements ADD CONSTRAINT achievements_pkey PRIMARY KEY (user_id, mode, achieve_date, achieve_type);
  END IF;

  -- 0F. streak_stats: migrate (user_id) -> (user_id, mode)
  IF to_regclass('public.streak_stats') IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'streak_stats' AND column_name = 'mode'
  ) THEN
    ALTER TABLE public.streak_stats ADD COLUMN mode text;
    UPDATE public.streak_stats SET mode = 'bat' WHERE mode IS NULL;
    ALTER TABLE public.streak_stats DROP CONSTRAINT IF EXISTS streak_stats_pkey;
    ALTER TABLE public.streak_stats ALTER COLUMN mode SET NOT NULL;
    ALTER TABLE public.streak_stats ADD CONSTRAINT streak_stats_mode_check CHECK (mode IN ('bat', 'man'));
    ALTER TABLE public.streak_stats ADD CONSTRAINT streak_stats_pkey PRIMARY KEY (user_id, mode);

    INSERT INTO public.streak_stats (user_id, mode)
    SELECT DISTINCT user_id, 'man'
    FROM public.streak_stats
    ON CONFLICT (user_id, mode) DO NOTHING;
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 1. TABLES (FRESH INSTALL & VERIFICATION)
-- ----------------------------------------------------------------------------

-- Retention rules per workspace mode (single source of truth for auto cleanup)
CREATE TABLE IF NOT EXISTS public.retention_config (
  mode text PRIMARY KEY CHECK (mode IN ('bat', 'man')),
  keep_months integer NOT NULL CHECK (keep_months > 0),
  max_days integer CHECK (max_days IS NULL OR max_days > 0)
);

INSERT INTO public.retention_config (mode, keep_months, max_days)
VALUES
  ('bat', 6, NULL),
  ('man', 12, 60)
ON CONFLICT (mode) DO UPDATE SET
  keep_months = EXCLUDED.keep_months,
  max_days = EXCLUDED.max_days;

-- Account profile & shared UI metadata (preserved indefinitely)
CREATE TABLE IF NOT EXISTS public.profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name text CHECK (display_name IS NULL OR char_length(display_name) <= 80),
  active_mode text NOT NULL DEFAULT 'man' CHECK (active_mode IN ('bat', 'man')),
  timezone text NOT NULL DEFAULT 'UTC',
  play_intro_every_open boolean NOT NULL DEFAULT false,
  last_monthly_prompt_ym text CHECK (last_monthly_prompt_ym IS NULL OR last_monthly_prompt_ym ~ '^\d{4}-\d{2}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Separate targets, quick-add presets, & preferences per mode ('bat' / 'man')
CREATE TABLE IF NOT EXISTS public.user_settings (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL CHECK (mode IN ('bat', 'man')),
  targets jsonb NOT NULL DEFAULT '{"calories":3300,"protein":200,"carbs":380,"fats":95,"fiber":38,"water":4000}'::jsonb
    CHECK (jsonb_typeof(targets) = 'object'),
  quick_add_presets jsonb NOT NULL DEFAULT '[{"id":"b1","metric":"calories","amount":100},{"id":"b2","metric":"calories","amount":250},{"id":"b3","metric":"calories","amount":500},{"id":"b4","metric":"protein","amount":10},{"id":"b5","metric":"carbs","amount":25},{"id":"b6","metric":"fats","amount":10},{"id":"b7","metric":"fiber","amount":5}]'::jsonb
    CHECK (jsonb_typeof(quick_add_presets) = 'array'),
  count_hydration_in_streak boolean NOT NULL DEFAULT true,
  sound boolean NOT NULL DEFAULT false,
  vibration boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, mode)
);

-- Individual nutrition & hydration log entries strictly scoped by mode
CREATE TABLE IF NOT EXISTS public.entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL CHECK (mode IN ('bat', 'man')),
  entry_date date NOT NULL,
  metric text NOT NULL CHECK (metric IN ('calories', 'protein', 'carbs', 'fats', 'fiber', 'water')),
  amount numeric(10,2) NOT NULL CHECK (amount > 0),
  category text CHECK (category IS NULL OR category IN ('Meal 1', 'Meal 2', 'Meal 3', 'Meal 4', 'Meal 5', 'Snacks', 'Custom')),
  entry_time text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz,
  CONSTRAINT entries_amount_max_check CHECK (
    amount <= CASE metric
      WHEN 'calories' THEN 15000
      WHEN 'protein' THEN 2000
      WHEN 'carbs' THEN 3000
      WHEN 'fats' THEN 1500
      WHEN 'fiber' THEN 500
      WHEN 'water' THEN 10000
      ELSE 15000
    END
  )
);

-- Daily summary cache per (user_id, mode, summary_date)
CREATE TABLE IF NOT EXISTS public.daily_summaries (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL CHECK (mode IN ('bat', 'man')),
  summary_date date NOT NULL,
  targets jsonb NOT NULL DEFAULT '{"calories":3300,"protein":200,"carbs":380,"fats":95,"fiber":38,"water":4000}'::jsonb
    CHECK (jsonb_typeof(targets) = 'object'),
  totals jsonb NOT NULL DEFAULT '{"calories":0,"protein":0,"carbs":0,"fats":0,"fiber":0,"water":0}'::jsonb
    CHECK (jsonb_typeof(totals) = 'object'),
  pcts jsonb NOT NULL DEFAULT '{"calories":0,"protein":0,"carbs":0,"fats":0,"fiber":0,"water":0}'::jsonb
    CHECK (jsonb_typeof(pcts) = 'object'),
  nutrition_secured integer NOT NULL DEFAULT 0 CHECK (nutrition_secured BETWEEN 0 AND 5),
  secured_count integer NOT NULL DEFAULT 0 CHECK (secured_count BETWEEN 0 AND 6),
  completed boolean NOT NULL DEFAULT false,
  completed_at timestamptz,
  celebrated_water boolean NOT NULL DEFAULT false,
  celebrated_full boolean NOT NULL DEFAULT false,
  entry_count integer NOT NULL DEFAULT 0 CHECK (entry_count >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, mode, summary_date)
);

-- Daily achievements (fire at most once per day per mode)
CREATE TABLE IF NOT EXISTS public.achievements (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL CHECK (mode IN ('bat', 'man')),
  achieve_date date NOT NULL,
  achieve_type text NOT NULL,
  unlocked_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, mode, achieve_date, achieve_type)
);

-- Permanent lifetime streak counters per mode (never pruned by retention cleanup)
CREATE TABLE IF NOT EXISTS public.streak_stats (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL CHECK (mode IN ('bat', 'man')),
  current_streak integer NOT NULL DEFAULT 0 CHECK (current_streak >= 0),
  best_streak integer NOT NULL DEFAULT 0 CHECK (best_streak >= 0),
  total_completed_days integer NOT NULL DEFAULT 0 CHECK (total_completed_days >= 0),
  last_completed_date date,
  milestones_shown jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(milestones_shown) = 'array'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, mode)
);

-- ----------------------------------------------------------------------------
-- 2. INDEXES (MODE-SCOPED & INCREMENTAL SYNC)
-- ----------------------------------------------------------------------------

DROP INDEX IF EXISTS idx_entries_user_date;
DROP INDEX IF EXISTS idx_entries_user_date_metric;
DROP INDEX IF EXISTS idx_entries_user_updated;
DROP INDEX IF EXISTS idx_daily_summaries_user_date;
DROP INDEX IF EXISTS idx_daily_summaries_user_updated;
DROP INDEX IF EXISTS idx_achievements_user_date;

CREATE INDEX IF NOT EXISTS idx_entries_user_mode_date
  ON public.entries (user_id, mode, entry_date DESC);

CREATE INDEX IF NOT EXISTS idx_entries_user_mode_date_metric
  ON public.entries (user_id, mode, entry_date DESC, metric)
  WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_entries_user_mode_updated
  ON public.entries (user_id, mode, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_daily_summaries_user_mode_date
  ON public.daily_summaries (user_id, mode, summary_date DESC);

CREATE INDEX IF NOT EXISTS idx_daily_summaries_user_mode_updated
  ON public.daily_summaries (user_id, mode, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_achievements_user_mode_date
  ON public.achievements (user_id, mode, achieve_date DESC);

-- ----------------------------------------------------------------------------
-- 3. UPDATED_AT TRIGGERS & NEW USER BOOTSTRAP (CREATES BOTH BAT & MAN ROWS)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_updated_at ON public.profiles;
CREATE TRIGGER trg_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_user_settings_updated_at ON public.user_settings;
CREATE TRIGGER trg_user_settings_updated_at
  BEFORE UPDATE ON public.user_settings
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_entries_updated_at ON public.entries;
CREATE TRIGGER trg_entries_updated_at
  BEFORE UPDATE ON public.entries
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_daily_summaries_updated_at ON public.daily_summaries;
CREATE TRIGGER trg_daily_summaries_updated_at
  BEFORE UPDATE ON public.daily_summaries
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_achievements_updated_at ON public.achievements;
CREATE TRIGGER trg_achievements_updated_at
  BEFORE UPDATE ON public.achievements
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_streak_stats_updated_at ON public.streak_stats;
CREATE TRIGGER trg_streak_stats_updated_at
  BEFORE UPDATE ON public.streak_stats
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Auto-create profile plus separate BAT and MAN settings & streak_stats on signup
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_display_name text;
BEGIN
  v_display_name := NULLIF(btrim(COALESCE(NEW.raw_user_meta_data->>'display_name', '')), '');
  IF v_display_name IS NOT NULL AND char_length(v_display_name) > 80 THEN
    v_display_name := left(v_display_name, 80);
  END IF;

  INSERT INTO public.profiles (user_id, display_name)
  VALUES (NEW.id, v_display_name)
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.user_settings (user_id, mode)
  VALUES (NEW.id, 'bat'), (NEW.id, 'man')
  ON CONFLICT (user_id, mode) DO NOTHING;

  INSERT INTO public.streak_stats (user_id, mode)
  VALUES (NEW.id, 'bat'), (NEW.id, 'man')
  ON CONFLICT (user_id, mode) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- ----------------------------------------------------------------------------
-- 4. AUTOMATIC DAILY SUMMARY RECALCULATION TRIGGER (STRICTLY PER MODE)
-- ----------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.recompute_daily_summary(uuid, date);

CREATE OR REPLACE FUNCTION public.recompute_daily_summary(p_user_id uuid, p_mode text, p_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_targets jsonb;
  v_cal numeric;
  v_pro numeric;
  v_carb numeric;
  v_fat numeric;
  v_fib numeric;
  v_wat numeric;
  v_count integer;
  v_t_cal numeric;
  v_t_pro numeric;
  v_t_carb numeric;
  v_t_fat numeric;
  v_t_fib numeric;
  v_t_wat numeric;
  v_nut_sec integer := 0;
  v_all_sec integer := 0;
  v_count_hyd boolean := true;
  v_completed boolean := false;
  v_prev_completed_at timestamptz;
  v_totals jsonb;
  v_pcts jsonb;
BEGIN
  IF p_mode NOT IN ('bat', 'man') THEN
    RAISE EXCEPTION 'Invalid mode: %', p_mode;
  END IF;

  SELECT targets, completed_at
  INTO v_targets, v_prev_completed_at
  FROM public.daily_summaries
  WHERE user_id = p_user_id AND mode = p_mode AND summary_date = p_date;

  SELECT targets, count_hydration_in_streak
  INTO v_targets, v_count_hyd
  FROM (
    SELECT
      COALESCE(v_targets, us.targets) AS targets,
      COALESCE(us.count_hydration_in_streak, true) AS count_hydration_in_streak
    FROM public.user_settings us
    WHERE us.user_id = p_user_id AND us.mode = p_mode
    UNION ALL
    SELECT v_targets, true
    LIMIT 1
  ) sub;

  IF v_targets IS NULL THEN
    v_targets := '{"calories":3300,"protein":200,"carbs":380,"fats":95,"fiber":38,"water":4000}'::jsonb;
  END IF;

  SELECT
    COALESCE(SUM(amount) FILTER (WHERE metric = 'calories'), 0),
    COALESCE(SUM(amount) FILTER (WHERE metric = 'protein'), 0),
    COALESCE(SUM(amount) FILTER (WHERE metric = 'carbs'), 0),
    COALESCE(SUM(amount) FILTER (WHERE metric = 'fats'), 0),
    COALESCE(SUM(amount) FILTER (WHERE metric = 'fiber'), 0),
    COALESCE(SUM(amount) FILTER (WHERE metric = 'water'), 0),
    COUNT(*)
  INTO v_cal, v_pro, v_carb, v_fat, v_fib, v_wat, v_count
  FROM public.entries
  WHERE user_id = p_user_id
    AND mode = p_mode
    AND entry_date = p_date
    AND deleted_at IS NULL;

  v_t_cal := GREATEST(1, COALESCE((v_targets->>'calories')::numeric, 3300));
  v_t_pro := GREATEST(1, COALESCE((v_targets->>'protein')::numeric, 200));
  v_t_carb := GREATEST(1, COALESCE((v_targets->>'carbs')::numeric, 380));
  v_t_fat := GREATEST(1, COALESCE((v_targets->>'fats')::numeric, 95));
  v_t_fib := GREATEST(1, COALESCE((v_targets->>'fiber')::numeric, 38));
  v_t_wat := GREATEST(1, COALESCE((v_targets->>'water')::numeric, 4000));

  IF v_cal >= v_t_cal THEN v_nut_sec := v_nut_sec + 1; END IF;
  IF v_pro >= v_t_pro THEN v_nut_sec := v_nut_sec + 1; END IF;
  IF v_carb >= v_t_carb THEN v_nut_sec := v_nut_sec + 1; END IF;
  IF v_fat >= v_t_fat THEN v_nut_sec := v_nut_sec + 1; END IF;
  IF v_fib >= v_t_fib THEN v_nut_sec := v_nut_sec + 1; END IF;

  v_all_sec := v_nut_sec + (CASE WHEN v_wat >= v_t_wat THEN 1 ELSE 0 END);
  v_completed := CASE WHEN COALESCE(v_count_hyd, true) THEN (v_all_sec = 6) ELSE (v_nut_sec = 5) END;

  v_totals := jsonb_build_object(
    'calories', ROUND(v_cal),
    'protein', ROUND(v_pro),
    'carbs', ROUND(v_carb),
    'fats', ROUND(v_fat),
    'fiber', ROUND(v_fib),
    'water', ROUND(v_wat)
  );

  v_pcts := jsonb_build_object(
    'calories', ROUND((v_cal / v_t_cal) * 100)::integer,
    'protein', ROUND((v_pro / v_t_pro) * 100)::integer,
    'carbs', ROUND((v_carb / v_t_carb) * 100)::integer,
    'fats', ROUND((v_fat / v_t_fat) * 100)::integer,
    'fiber', ROUND((v_fib / v_t_fib) * 100)::integer,
    'water', ROUND((v_wat / v_t_wat) * 100)::integer
  );

  INSERT INTO public.daily_summaries (
    user_id, mode, summary_date, targets, totals, pcts,
    nutrition_secured, secured_count, completed, completed_at, entry_count
  )
  VALUES (
    p_user_id, p_mode, p_date, v_targets, v_totals, v_pcts,
    v_nut_sec, v_all_sec, v_completed,
    CASE WHEN v_completed THEN COALESCE(v_prev_completed_at, now()) ELSE NULL END,
    v_count
  )
  ON CONFLICT (user_id, mode, summary_date) DO UPDATE SET
    totals = EXCLUDED.totals,
    pcts = EXCLUDED.pcts,
    nutrition_secured = EXCLUDED.nutrition_secured,
    secured_count = EXCLUDED.secured_count,
    completed = EXCLUDED.completed,
    completed_at = CASE
      WHEN EXCLUDED.completed THEN COALESCE(public.daily_summaries.completed_at, now())
      ELSE NULL
    END,
    entry_count = EXCLUDED.entry_count,
    updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.trg_daily_summary_recalc_on_targets()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cal numeric := COALESCE((NEW.totals->>'calories')::numeric, 0);
  v_pro numeric := COALESCE((NEW.totals->>'protein')::numeric, 0);
  v_carb numeric := COALESCE((NEW.totals->>'carbs')::numeric, 0);
  v_fat numeric := COALESCE((NEW.totals->>'fats')::numeric, 0);
  v_fib numeric := COALESCE((NEW.totals->>'fiber')::numeric, 0);
  v_wat numeric := COALESCE((NEW.totals->>'water')::numeric, 0);
  v_t_cal numeric := GREATEST(1, COALESCE((NEW.targets->>'calories')::numeric, 3300));
  v_t_pro numeric := GREATEST(1, COALESCE((NEW.targets->>'protein')::numeric, 200));
  v_t_carb numeric := GREATEST(1, COALESCE((NEW.targets->>'carbs')::numeric, 380));
  v_t_fat numeric := GREATEST(1, COALESCE((NEW.targets->>'fats')::numeric, 95));
  v_t_fib numeric := GREATEST(1, COALESCE((NEW.targets->>'fiber')::numeric, 38));
  v_t_wat numeric := GREATEST(1, COALESCE((NEW.targets->>'water')::numeric, 4000));
  v_nut_sec integer := 0;
  v_all_sec integer := 0;
  v_count_hyd boolean := true;
BEGIN
  IF NEW.targets IS DISTINCT FROM OLD.targets THEN
    SELECT COALESCE(count_hydration_in_streak, true)
    INTO v_count_hyd
    FROM public.user_settings
    WHERE user_id = NEW.user_id AND mode = NEW.mode;

    IF v_cal >= v_t_cal THEN v_nut_sec := v_nut_sec + 1; END IF;
    IF v_pro >= v_t_pro THEN v_nut_sec := v_nut_sec + 1; END IF;
    IF v_carb >= v_t_carb THEN v_nut_sec := v_nut_sec + 1; END IF;
    IF v_fat >= v_t_fat THEN v_nut_sec := v_nut_sec + 1; END IF;
    IF v_fib >= v_t_fib THEN v_nut_sec := v_nut_sec + 1; END IF;
    v_all_sec := v_nut_sec + (CASE WHEN v_wat >= v_t_wat THEN 1 ELSE 0 END);

    NEW.pcts := jsonb_build_object(
      'calories', ROUND((v_cal / v_t_cal) * 100)::integer,
      'protein', ROUND((v_pro / v_t_pro) * 100)::integer,
      'carbs', ROUND((v_carb / v_t_carb) * 100)::integer,
      'fats', ROUND((v_fat / v_t_fat) * 100)::integer,
      'fiber', ROUND((v_fib / v_t_fib) * 100)::integer,
      'water', ROUND((v_wat / v_t_wat) * 100)::integer
    );
    NEW.nutrition_secured := v_nut_sec;
    NEW.secured_count := v_all_sec;
    NEW.completed := CASE WHEN COALESCE(v_count_hyd, true) THEN (v_all_sec = 6) ELSE (v_nut_sec = 5) END;
    IF NEW.completed THEN
      NEW.completed_at := COALESCE(OLD.completed_at, now());
    ELSE
      NEW.completed_at := NULL;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS daily_summaries_recalc_targets ON public.daily_summaries;
CREATE TRIGGER daily_summaries_recalc_targets
  BEFORE UPDATE OF targets ON public.daily_summaries
  FOR EACH ROW EXECUTE FUNCTION public.trg_daily_summary_recalc_on_targets();

CREATE OR REPLACE FUNCTION public.trg_entries_sync_summary()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.recompute_daily_summary(OLD.user_id, OLD.mode, OLD.entry_date);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.user_id IS DISTINCT FROM NEW.user_id
       OR OLD.mode IS DISTINCT FROM NEW.mode
       OR OLD.entry_date IS DISTINCT FROM NEW.entry_date THEN
      PERFORM public.recompute_daily_summary(OLD.user_id, OLD.mode, OLD.entry_date);
    END IF;
    PERFORM public.recompute_daily_summary(NEW.user_id, NEW.mode, NEW.entry_date);
    RETURN NEW;
  ELSE
    PERFORM public.recompute_daily_summary(NEW.user_id, NEW.mode, NEW.entry_date);
    RETURN NEW;
  END IF;
END;
$$;

DROP TRIGGER IF EXISTS entries_sync_daily_summary ON public.entries;
CREATE TRIGGER entries_sync_daily_summary
  AFTER INSERT OR UPDATE OR DELETE ON public.entries
  FOR EACH ROW EXECUTE FUNCTION public.trg_entries_sync_summary();

-- ----------------------------------------------------------------------------
-- 5. ROW LEVEL SECURITY (STRICT PER-USER ISOLATION ON EVERY TABLE)
-- ----------------------------------------------------------------------------

ALTER TABLE public.retention_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.daily_summaries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.streak_stats ENABLE ROW LEVEL SECURITY;

-- retention_config (read-only for authenticated users)
DROP POLICY IF EXISTS retention_config_select_auth ON public.retention_config;
CREATE POLICY retention_config_select_auth ON public.retention_config
  FOR SELECT USING (auth.uid() IS NOT NULL);

-- profiles
DROP POLICY IF EXISTS profiles_select_own ON public.profiles;
CREATE POLICY profiles_select_own ON public.profiles
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS profiles_insert_own ON public.profiles;
CREATE POLICY profiles_insert_own ON public.profiles
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS profiles_update_own ON public.profiles;
CREATE POLICY profiles_update_own ON public.profiles
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS profiles_delete_own ON public.profiles;
CREATE POLICY profiles_delete_own ON public.profiles
  FOR DELETE USING (auth.uid() = user_id);

-- user_settings
DROP POLICY IF EXISTS user_settings_select_own ON public.user_settings;
CREATE POLICY user_settings_select_own ON public.user_settings
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS user_settings_insert_own ON public.user_settings;
CREATE POLICY user_settings_insert_own ON public.user_settings
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS user_settings_update_own ON public.user_settings;
CREATE POLICY user_settings_update_own ON public.user_settings
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS user_settings_delete_own ON public.user_settings;
CREATE POLICY user_settings_delete_own ON public.user_settings
  FOR DELETE USING (auth.uid() = user_id);

-- entries
DROP POLICY IF EXISTS entries_select_own ON public.entries;
CREATE POLICY entries_select_own ON public.entries
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS entries_insert_own ON public.entries;
CREATE POLICY entries_insert_own ON public.entries
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS entries_update_own ON public.entries;
CREATE POLICY entries_update_own ON public.entries
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS entries_delete_own ON public.entries;
CREATE POLICY entries_delete_own ON public.entries
  FOR DELETE USING (auth.uid() = user_id);

-- daily_summaries
DROP POLICY IF EXISTS daily_summaries_select_own ON public.daily_summaries;
CREATE POLICY daily_summaries_select_own ON public.daily_summaries
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS daily_summaries_insert_own ON public.daily_summaries;
CREATE POLICY daily_summaries_insert_own ON public.daily_summaries
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS daily_summaries_update_own ON public.daily_summaries;
CREATE POLICY daily_summaries_update_own ON public.daily_summaries
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS daily_summaries_delete_own ON public.daily_summaries;
CREATE POLICY daily_summaries_delete_own ON public.daily_summaries
  FOR DELETE USING (auth.uid() = user_id);

-- achievements
DROP POLICY IF EXISTS achievements_select_own ON public.achievements;
CREATE POLICY achievements_select_own ON public.achievements
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS achievements_insert_own ON public.achievements;
CREATE POLICY achievements_insert_own ON public.achievements
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS achievements_update_own ON public.achievements;
CREATE POLICY achievements_update_own ON public.achievements
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS achievements_delete_own ON public.achievements;
CREATE POLICY achievements_delete_own ON public.achievements
  FOR DELETE USING (auth.uid() = user_id);

-- streak_stats
DROP POLICY IF EXISTS streak_stats_select_own ON public.streak_stats;
CREATE POLICY streak_stats_select_own ON public.streak_stats
  FOR SELECT USING (auth.uid() = user_id);
DROP POLICY IF EXISTS streak_stats_insert_own ON public.streak_stats;
CREATE POLICY streak_stats_insert_own ON public.streak_stats
  FOR INSERT WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS streak_stats_update_own ON public.streak_stats;
CREATE POLICY streak_stats_update_own ON public.streak_stats
  FOR UPDATE USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS streak_stats_delete_own ON public.streak_stats;
CREATE POLICY streak_stats_delete_own ON public.streak_stats
  FOR DELETE USING (auth.uid() = user_id);

-- ----------------------------------------------------------------------------
-- 6. REALTIME PUBLICATION (LIVE MULTI-DEVICE SYNC)
-- ----------------------------------------------------------------------------

DO $$
BEGIN
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.entries; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.daily_summaries; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.user_settings; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.profiles; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.streak_stats; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
  BEGIN ALTER PUBLICATION supabase_realtime ADD TABLE public.achievements; EXCEPTION WHEN duplicate_object OR undefined_object THEN NULL; END;
END;
$$;

-- ----------------------------------------------------------------------------
-- 7. MODE-SPECIFIC RETENTION CLEANUP (BAT: 6 MONTHS | MAN: 12 MONTHS / 60 DAYS)
-- ----------------------------------------------------------------------------
-- Driven dynamically by public.retention_config.
-- Profiles, user_settings, and streak_stats are NEVER deleted by retention cleanup.

DROP FUNCTION IF EXISTS public.purge_old_data(integer);

CREATE OR REPLACE FUNCTION public.purge_old_data()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_cfg record;
  v_user record;
  v_cutoff_date date;
  v_min_kept_date date;
  v_deleted_entries integer := 0;
  v_deleted_tombstones integer := 0;
  v_deleted_summaries integer := 0;
  v_deleted_achievements integer := 0;
  v_rc integer := 0;
BEGIN
  FOR v_cfg IN SELECT mode, keep_months, max_days FROM public.retention_config LOOP
    v_cutoff_date := (current_date - make_interval(months => GREATEST(1, v_cfg.keep_months)))::date;

    -- 1) Time-window cleanup (BAT = 6 months, MAN = 12 months)
    DELETE FROM public.entries
    WHERE mode = v_cfg.mode AND entry_date < v_cutoff_date;
    GET DIAGNOSTICS v_rc = ROW_COUNT;
    v_deleted_entries := v_deleted_entries + v_rc;

    DELETE FROM public.daily_summaries
    WHERE mode = v_cfg.mode AND summary_date < v_cutoff_date;
    GET DIAGNOSTICS v_rc = ROW_COUNT;
    v_deleted_summaries := v_deleted_summaries + v_rc;

    DELETE FROM public.achievements
    WHERE mode = v_cfg.mode AND achieve_date < v_cutoff_date;
    GET DIAGNOSTICS v_rc = ROW_COUNT;
    v_deleted_achievements := v_deleted_achievements + v_rc;

    -- 2) Per-user recorded-day cap (e.g. MAN MODE max_days = 60 newest days)
    IF v_cfg.max_days IS NOT NULL THEN
      FOR v_user IN
        SELECT DISTINCT user_id FROM public.daily_summaries WHERE mode = v_cfg.mode
        UNION
        SELECT DISTINCT user_id FROM public.entries WHERE mode = v_cfg.mode
      LOOP
        SELECT d.dt INTO v_min_kept_date
        FROM (
          SELECT summary_date AS dt FROM public.daily_summaries
          WHERE user_id = v_user.user_id AND mode = v_cfg.mode AND entry_count > 0
          UNION
          SELECT entry_date AS dt FROM public.entries
          WHERE user_id = v_user.user_id AND mode = v_cfg.mode AND deleted_at IS NULL
        ) d
        ORDER BY d.dt DESC
        OFFSET (v_cfg.max_days - 1)
        LIMIT 1;

        IF v_min_kept_date IS NOT NULL THEN
          DELETE FROM public.entries
          WHERE user_id = v_user.user_id AND mode = v_cfg.mode AND entry_date < v_min_kept_date;
          GET DIAGNOSTICS v_rc = ROW_COUNT;
          v_deleted_entries := v_deleted_entries + v_rc;

          DELETE FROM public.daily_summaries
          WHERE user_id = v_user.user_id AND mode = v_cfg.mode AND summary_date < v_min_kept_date;
          GET DIAGNOSTICS v_rc = ROW_COUNT;
          v_deleted_summaries := v_deleted_summaries + v_rc;

          DELETE FROM public.achievements
          WHERE user_id = v_user.user_id AND mode = v_cfg.mode AND achieve_date < v_min_kept_date;
          GET DIAGNOSTICS v_rc = ROW_COUNT;
          v_deleted_achievements := v_deleted_achievements + v_rc;
        END IF;
      END LOOP;
    END IF;
  END LOOP;

  -- 3) Permanently remove soft-deleted tombstones older than 30 days
  DELETE FROM public.entries
  WHERE deleted_at IS NOT NULL
    AND deleted_at < (now() - interval '30 days');
  GET DIAGNOSTICS v_deleted_tombstones = ROW_COUNT;

  RETURN jsonb_build_object(
    'deleted_entries', v_deleted_entries,
    'deleted_tombstones', v_deleted_tombstones,
    'deleted_summaries', v_deleted_summaries,
    'deleted_achievements', v_deleted_achievements,
    'ran_at', now()
  );
END;
$$;

-- Enable pg_cron (if allowed) and schedule daily cleanup at 03:00 UTC
DO $$
DECLARE
  v_job_id bigint;
BEGIN
  BEGIN
    CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA extensions;
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'pg_cron not enabled yet; enable pg_cron under Database -> Extensions if needed.';
  END;

  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    SELECT jobid INTO v_job_id
    FROM cron.job
    WHERE jobname = 'dark-knight-purge-old-data'
    LIMIT 1;

    IF v_job_id IS NOT NULL THEN
      PERFORM cron.unschedule(v_job_id);
    END IF;

    PERFORM cron.schedule(
      'dark-knight-purge-old-data',
      '0 3 * * *',
      $cron$SELECT public.purge_old_data();$cron$
    );
  END IF;
END;
$$;
