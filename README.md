# Internet Fixer AI

A free Windows app that finds out why your internet keeps dropping out: your PC, your Wi-Fi, your modem or your internet provider.

**Download:** https://ashley-pettit.github.io/internet-fixer-ai/

## How to use

1. Download **Internet Fixer AI.bat** from the page above.
2. Double-click it. It installs to `%LOCALAPPDATA%\Internet Fixer AI` and adds desktop and Start menu shortcuts.
3. Leave it running while the dropouts usually happen. You can minimise it.
4. Press **I just had a dropout** when you notice one.
5. Read the diagnosis, or save a report to send your internet provider.

If Windows shows "Windows protected your PC", click **More info**, then **Run anyway**.

## What it does

- Checks your router and the internet (8.8.8.8 and 1.1.1.1) once a second, with an HTTPS fallback where pings are blocked.
- Sorts each dropout by where it failed: PC link, Wi-Fi or modem, the line, or the provider.
- **Try to fix my internet for me:** turns off adapter power saving, clears DNS, checks Windows Update for a newer driver and restarts the adapter (needs admin).
- Opens the right driver download page for your network adapter.
- Detects your modem (UPnP), or you can set it.
- Saves a formal, facts-only Word report for your internet provider.
- Tray notices when the internet drops and comes back.

## Privacy

Nothing is sent anywhere. Logs stay in `Documents\Internet Fixer AI`.

## Files

| File | What it is |
| --- | --- |
| `Internet-Fixer-AI.bat` | The single-file installer and app (what the download button gives you) |
| `src/InternetFixerAI.ps1` | The app's PowerShell source, for reading (the same code is inside the .bat) |
| `index.html` | The download page (GitHub Pages) |

Needs Windows 10 or 11 with Windows PowerShell 5.1 (built in).
