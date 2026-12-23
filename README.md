# Internet Fixer AI

A free Windows app that finds out why your internet keeps dropping out: your PC, your Wi-Fi, your modem or your internet provider.

## Get started

You need a Windows 10 or 11 PC. Pick whichever is easier.

**Do it yourself (about a minute)**

1. [Open the download page](https://ashley-pettit.github.io/internet-fixer-ai/) and download **Internet Fixer AI.bat**.
2. Double-click the file. It sets itself up and puts a shortcut on your desktop.

**Or ask Claude to do it**

Open the [Claude desktop app](https://claude.ai/download), go to the **Code** tab (any paid Claude plan has it), then paste this in and send it:

```
Install Internet Fixer AI for me from https://github.com/Ashley-Pettit/internet-fixer-ai
Read the README and follow the "Notes for Claude" section.
```

If Windows shows "Windows protected your PC", click **More info**, then **Run anyway**.

## How to use it

1. Leave it running while the dropouts usually happen. You can minimise it.
2. Press **I just had a dropout** when you notice one.
3. Read what it thinks is wrong.
4. Want it to have a go at fixing things? Press **Try to fix my internet for me**.
5. If it's your provider's fault, save the report and send it to them.

## Let Claude explain it

Save a report, attach it to a chat with Claude (or another AI) and ask:

- "What's wrong with my internet, in plain English?"
- "Write a short, polite email to my internet provider asking them to fix this."

## Privacy

The app doesn't send anything anywhere. Its logs stay on your PC, in `Documents\Internet Fixer AI`. If you attach a report to an AI chat, that report goes to the AI.

---

# The nerdy bit

Everything below is for people who want to do it by hand or know how it works.

## Notes for Claude

If someone asked you to install this for them, do it in this order:

1. Check they're on Windows 10 or 11.
2. Download `https://ashley-pettit.github.io/internet-fixer-ai/Internet-Fixer-AI.bat` to their Downloads folder.
3. Start it. It opens its own window. If Windows shows a warning or asks for admin, let them decide. Don't turn off or work around Windows security.
4. On a work PC it may say it can't run, because the workplace blocks PowerShell scripts. Tell them that and stop there.

It installs to `%LOCALAPPDATA%\Internet Fixer AI` and adds desktop and Start menu shortcuts.

## What it does under the hood

- Checks your router and the internet (8.8.8.8 and 1.1.1.1) once a second, with an HTTPS fallback where pings are blocked.
- Sorts each dropout by where it failed: PC link, Wi-Fi or modem, the line, or the provider.
- **Try to fix my internet for me:** turns off adapter power saving, clears DNS, checks Windows Update for a newer driver and restarts the adapter (needs admin).
- Opens the right driver download page for your network adapter.
- Detects your modem (UPnP), or you can set it.
- Saves a formal, facts-only Word report for your internet provider.
- Tray notices when the internet drops and comes back.

## Files

| File | What it is |
| --- | --- |
| `Internet-Fixer-AI.bat` | The single-file installer and app (what the download button gives you) |
| `src/InternetFixerAI.ps1` | The app's PowerShell source, for reading (the same code is inside the .bat) |
| `index.html` | The download page (GitHub Pages) |

Needs Windows 10 or 11 with Windows PowerShell 5.1 (built in).
