# DARK KNIGHT — Cloud Sync Setup Guide

Follow these steps once to connect your personal **Supabase** database and enable email accounts, multi-device sync, separate BAT MODE / MAN MODE workspaces, and automatic retention cleanup. Total setup time is about 5 minutes on Supabase's free tier.

---

## Step 1: Create a Free Supabase Project

1. Go to [https://supabase.com](https://supabase.com) and sign in (or create a free account).
2. Click **New project**.
3. Pick your Organization, name the project (for example, `dark-knight-nutrition`), set a strong database password, and choose the region closest to you.
4. Click **Create new project** and wait ~1–2 minutes for provisioning to finish.

---

## Step 2: Enable `pg_cron` & Run `schema.sql`

1. In your Supabase project dashboard, open **Database → Extensions** in the left sidebar.
2. Search for `pg_cron` and toggle it **ON** (this runs nightly retention cleanup automatically).
3. Open **SQL Editor** in the left sidebar and click **New query**.
4. Open the `schema.sql` file from this project, copy **all** of its contents, paste them into the SQL Editor, and click **Run**.
5. You should see `Success. No rows returned` (or a query completion notice).
   - **Upgrading from an earlier single-mode schema?** `schema.sql` includes a safe in-place migration block that preserves your existing records under **BAT MODE** and initializes a clean separate **MAN MODE** workspace automatically.

> **Retention Rules (`retention_config` table):**  
> - **BAT MODE:** keeps the last **6 months** of daily records.  
> - **MAN MODE:** keeps up to **12 months** (capped at the newest **60 recorded days**).  
> Profiles, settings, and lifetime streak stats are preserved indefinitely. You can adjust `retention_config` rows in SQL later if you want different windows.

---

## Step 3: Enable Email Login & Configure Redirect URLs

1. In the left sidebar, go to **Authentication → Providers → Email**.
2. Make sure **Enable Email provider** is toggled **ON**.
3. Make sure **Confirm email** is toggled **ON** (so new users verify their email address before signing in). Click **Save**.
4. Go to **Authentication → URL Configuration**:
   - Set **Site URL** to the live URL where you host `index.html` (for example `https://your-site.netlify.app` or `https://your-name.github.io/dark-knight`).
   - Under **Redirect URLs**, click **Add URL** and add your live site URL (and `http://localhost:3000` if testing locally), e.g.:
     - `https://your-site.netlify.app/**`
     - `http://localhost:3000/**`
   - Click **Save changes**.
   - *(This keeps email verification links and Forgot Password reset links opening cleanly back into your app.)*

---

## Step 4: Copy Your URL & Anon Key into `index.html`

1. In Supabase, go to **Project Settings → API** (or click **Connect** at the top of the dashboard).
2. Copy:
   - **Project URL** (looks like `https://abcdefghijklmno.supabase.co`)
   - **anon / public key** (starts with `eyJ...` or `sb_publishable_...`)
   > ⚠️ **Never** paste your `service_role` secret key into frontend code! Only the public `anon` key belongs in `index.html`.
3. Open `index.html` in any code editor, search near the top of the `<script>` tag for:
   ```js
   const SUPABASE_URL = 'YOUR_SUPABASE_URL';
   const SUPABASE_ANON_KEY = 'YOUR_SUPABASE_ANON_KEY';
   ```
4. Replace `'YOUR_SUPABASE_URL'` and `'YOUR_SUPABASE_ANON_KEY'` with your actual values and save `index.html`.

---

## Step 5: Host Anywhere (Static Hosting)

`index.html` is completely self-contained with zero build steps required:

- **Netlify Drop:** Drag and drop the folder containing `index.html` at [app.netlify.com/drop](https://app.netlify.com/drop).
- **Vercel / Cloudflare Pages / GitHub Pages:** Push `index.html` to a repository and deploy as a static site.
- Make sure the deployed URL matches what you added in **Step 3 (Redirect URLs)**.

---

## Using Dual Modes & Sync Across Devices

- **Two Independent Workspaces:** **BAT MODE** (crimson) and **MAN MODE** (gold) keep completely separate logs, targets, quick-add presets, Hydration records, Case Files, charts, streaks, achievements, and PDF reports inside the same account.
- **Live Cloud Sync:** Logging entries on your phone updates your desktop session in real time inside the active mode.
- **Offline Queue:** Entries logged offline save immediately to this device and sync to the correct mode as soon as you reconnect.
- **Importing Legacy Data:** On your first login on a device with older local records, you can choose whether to import them into **BAT MODE** or **MAN MODE** (and export older records as a PDF first).
