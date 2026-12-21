# Dewbar

Hover over Wi-Fi, battery or music in your Mac's menu bar and it melts into a small live strip.

## Install

Paste this into Terminal (macOS 13 or later):

```bash
curl -fsSL https://raw.githubusercontent.com/Bharathshiva24/dewbar/main/install.sh | bash
```

It builds the app on your Mac from `main.swift`, puts it in `~/Applications` and starts it. No password needed. If Apple's free command line tools are missing, it opens their installer first.

## What it shows

- **Wi-Fi:** network name, live download and upload speed, signal strength
- **Battery:** time left, and the app using the most CPU
- **Music:** what's playing in Spotify, Apple Music, or a music or video tab in Chrome, Safari, Edge or Brave, with controls

## Permissions

| Permission | Why | Without it |
|---|---|---|
| Accessibility | Finds Apple's Wi-Fi and battery icons, presses the media keys for browsers | Dewbar adds its own two icons |
| Location | macOS only shares the Wi-Fi name with apps that have it | Speed and signal still work |
| Automation | Reads and controls your music app; finds music and video tabs in your browser | No music strip |

No account and no tracking. The only thing it downloads is the cover of the Spotify song or YouTube video you're playing. Notes for troubleshooting are in `~/Library/Logs/Dewbar.log`.

After an update, macOS may ask for these permissions again.

## Remove

```bash
curl -fsSL https://raw.githubusercontent.com/Bharathshiva24/dewbar/main/uninstall.sh | bash
```

## Files

- `main.swift`: the whole app
- `install.sh`, `uninstall.sh`: build, start and remove it
- `index.html`, `assets/`: the website, plain files with no build step

MIT licensed.
