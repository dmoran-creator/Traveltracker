# WHOOP Dashboard

Your own WHOOP data (recovery, HRV, resting heart rate, sleep stages, strain and workouts), read straight from
WHOOP's official developer API. There are two apps, and both use the same WHOOP developer app:

- **Web dashboard** (this folder): a small Node.js server that runs on your computer at `http://localhost:3000`.
- **iPhone app** (`../WhoopDashboard`): SwiftUI and Swift Charts, built from the same XcodeGen project as Travel Tracker.

Nothing goes through a third party. Your sign-in tokens stay on your computer (`whoop-app/data/tokens.json`) or in
the iPhone's Keychain.

## 1. Create a WHOOP developer app (once)

1. Sign in to the WHOOP Developer Dashboard (`developer-dashboard.whoop.com`, linked from `developer.whoop.com`)
   with your WHOOP account, and create an app.
2. Choose the scopes `read:recovery`, `read:sleep`, `read:cycles`, `read:workout`, `read:profile` and
   `read:body_measurement`.
3. Add both redirect URLs:
   - `http://localhost:3000/callback` for the web dashboard
   - `whoopdash://callback` for the iPhone app
4. Copy the **client ID** and **client secret**.

## 2. Web dashboard

Needs Node.js 18 or newer. There's nothing to install.

```bash
cd whoop-app
cp .env.example .env      # then paste your client ID and secret into .env
npm start                 # open http://localhost:3000 and press Connect WHOOP
```

To try it without a WHOOP developer app, run `npm run demo`. It shows clearly labelled simulated data.

What you get:

- Tiles for the latest recovery (with its zone), HRV, resting HR, sleep and day strain, compared with the period average
- Charts for recovery by zone, HRV, resting HR, sleep by stage (deep, REM, light) and day strain, with hover details
- A workouts table, a day-by-day table view and **Download CSV**
- Ranges of 7, 30, 90 or 180 days. **Disconnect** deletes the saved tokens and revokes access on WHOOP.

The server only listens on `127.0.0.1` and refuses requests addressed to any other host name. `npm test` runs the
sign-in, token refresh, paging and CSV export against a mock WHOOP API.

## 3. iPhone app

```bash
brew install xcodegen
xcodegen generate
open TravelTracker.xcodeproj
```

Pick the **WhoopDashboard** scheme, select your iPhone and press Run. You'll need to choose your Apple ID team under
Signing & Capabilities. In the app, paste the client ID and secret, tap **Connect WHOOP**, and sign in on WHOOP's page.
Demo mode works without any of that.

Features: the same tiles and charts (press and drag on a chart to read any day), workouts, a daily values list,
pull to refresh and CSV export through the share sheet.

**Personal use only.** The WHOOP token exchange needs the client secret, so the iPhone app keeps it in the Keychain
on the phone. That's fine on your own device, but an app sent to other people or the App Store should do the token
exchange on a server instead.

## How days are counted

Each day is the local date you woke up. A night's sleep and its recovery land on the morning it ends, and strain
lands on the day its cycle starts. Naps are counted separately (`nap_hours` in the CSV) and aren't added to the
night's sleep.
