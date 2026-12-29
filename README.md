# EMPIRE

**Build. Control. Scale.**

A project command center hosted on GitHub Pages, using Supabase Auth and per-user project storage.

## Deploy
1. Open repository **Settings → Pages**.
2. Set the deployment source to **GitHub Actions**.
3. Pushes to `main` deploy automatically.
4. Expected URL: https://hades491.github.io/empire/

## Google OAuth setup
1. Create a Google OAuth client of type **Web application** in Google Cloud Console.
2. Add authorized JavaScript origin: `https://hades491.github.io`.
3. Add authorized redirect URI: `https://mvriklubjerxykzpgcyn.supabase.co/auth/v1/callback`.
4. In Supabase → Authentication → Sign In / Providers → Google, enable Google and enter the OAuth client ID and client secret.
5. In Supabase → Authentication → URL Configuration, set Site URL to `https://hades491.github.io/empire/` and add that URL to the redirect allowlist.
6. If Google's consent screen is in Testing mode, add permitted accounts as test users.

Never commit OAuth client secrets or Supabase service-role keys. The browser uses only the publishable key; database access is protected by row-level security.

## Database
The existing `public.projects` table is used. RLS must restrict select, insert, update and delete to rows where `auth.uid() = user_id`.

## Current scope
Add and remove projects, view project counts, and open saved project URLs. Uptime monitoring, analytics integrations, billing and team collaboration are not implemented.
