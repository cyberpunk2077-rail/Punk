# Rail Mate Live Delay Feed (Supabase Storage + Render)

Uploads a compact `delays.json` feed to a **public Supabase Storage bucket** so both the
**Android APK** and **Vercel Website** fetch live delays & cancellations instantly over CDN:

```json
{
  "updatedAt": 1797870000,
  "source": "live-feed",
  "trains": {
    "12951": { "d": 18 },
    "12009": { "c": 1 }
  }
}
```

## 1. Create Supabase Storage Bucket
1. Go to https://supabase.com → create a free project.
2. Open **Storage** → **New bucket** → name it **`live`**, check **Public bucket**.
3. Copy from **Settings → API**:
   - **Project URL** (`SUPABASE_URL`)
   - **`service_role` key** (`SUPABASE_SERVICE_KEY` — keep SECRET, never put in Flutter/APK!)

Your public read URL will be:
```text
https://<your-project>.supabase.co/storage/v1/object/public/live/delays.json
```

## 2. Test Upload Locally (PowerShell)
```powershell
$env:SUPABASE_URL = "https://<your-project>.supabase.co"
$env:SUPABASE_SERVICE_KEY = "<your-service-role-key>"
python backend/upload_delays.py
```

## 3. Deploy on Render (24/7 Cron Job)
1. Push this repo to GitHub (keep `.env` / keys OUT of git!).
2. On https://render.com → **New → Cron Job** (or **Blueprint** using `backend/render.yaml`).
3. Add environment variables: `SUPABASE_URL`, `SUPABASE_SERVICE_KEY`, `SUPABASE_BUCKET=live`, `SUPABASE_OBJECT=delays.json`.
4. Schedule: `*/5 * * * *` (every 5 minutes).
5. Plug in your **authorized Indian Railways API** step before `python backend/upload_delays.py`.

## 4. Connect **Rail Mate** APK & Website
Pass your public Supabase URL at build/run time:
```powershell
# Localhost
flutter run --dart-define=DELAYS_URL=https://<your-project>.supabase.co/storage/v1/object/public/live/delays.json

# Android APK
flutter build apk --release --dart-define=DELAYS_URL=https://<your-project>.supabase.co/storage/v1/object/public/live/delays.json

# Vercel Web
flutter build web --release --dart-define=DELAYS_URL=https://<your-project>.supabase.co/storage/v1/object/public/live/delays.json
```
