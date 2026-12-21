# Dewbar

Hover over Wi-Fi, battery or music in your Mac's menu bar and it melts into a small live strip.

## Install

Paste this into Terminal (macOS 13 or later):

```bash
curl -fsSL https://raw.githubusercontent.com/Bharathshiva24/dewbar/main/install.sh | bash
```

It builds the app on your Mac from `main.swift`, puts it in `~/Applications` and starts it. No password needed. If Apple's free command line tools are missing, it opens their installer first.

## What it shows

It works from the icons macOS already has:

- **Wi-Fi:** network name, live download and upload speed, signal strength
- **Battery:** time left, and the app using the most CPU
- **Now Playing:** what's playing in Spotify, Apple Music, or a music or video tab in Chrome, Safari, Edge or Brave, with controls
- **Date and time:** local weather, this week, and your next event

Open Dewbar like any other app to change its colours, width, speed and strips, to open it at login, or to quit.

If the Now Playing icon is missing, set it to always show in System Settings, under Control Center.

## Permissions

| Permission | Why |
|---|---|
| Accessibility | Finds Apple's icons, presses the media keys for browsers. Needed, unless you let Dewbar add its own icons |
| Location | Wi-Fi name and local weather |
| Calendars | Your next event. Never leaves your Mac |
| Automation | Reads and controls your music app; finds music and video tabs in your browser |

No account and no tracking. Dewbar goes online only for the weather (your position rounded to about 10 km goes to [Open-Meteo](https://open-meteo.com/)) and for the cover of the Spotify song or YouTube video you're playing. Notes for troubleshooting are in `~/Library/Logs/Dewbar.log`.

After an update, switch Dewbar off and on again under Accessibility if hovering stops working.

## Remove

```bash
curl -fsSL https://raw.githubusercontent.com/Bharathshiva24/dewbar/main/uninstall.sh | bash
```

## Files

- `main.swift`: the whole app
- `install.sh`, `uninstall.sh`: build, start and remove it
- `index.html`, `assets/`: the website, plain files with no build step

MIT licensed.
