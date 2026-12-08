# Kinora

Live video classes for Windows and Android: up to 100 students, 2-hour classes, running on free hosting.

| Folder | What it is |
| --- | --- |
| `app/` | The Flutter app (builds the Android APK and the Windows app) |
| `server/` | Small Node.js server: class codes, join passes, class files |
| `deploy/` | Free-server setup (LiveKit on Oracle Cloud Always Free) |

## Phase 1 features

- Teacher creates a class and gets a fixed 9-digit code to share
- Students join with the code and their name; cameras and mics off by default
- Teacher video capped at about 540p to stay inside the free 10 TB/month
- Screen sharing (Windows: choose screen or window; Android: whole screen)
- Share files (PDF, PowerPoint, Word, Excel, images; up to 25 MB, kept 7 days)
- Share links (for example Google Drive files, folders and recordings)
- Chat, raise hand, "let speak", mute all
- Class materials library: PDFs, slides, Word files, images, voice notes and Google Drive links that students open any time with the class code (kept until the teacher deletes them)
- Record button that shows a "Recording" badge; the teacher records locally (OBS, Game Bar or Android screen recorder)

## Getting the apps

Every push to `main` builds the apps on GitHub Actions. Open **Actions > latest run > Artifacts** to download:

- `Kinora-Android-APK`: install on Android (allow installs from unknown sources)
- `Kinora-Windows`: unzip and run `kinora.exe`

Set the server address in the app's settings (gear icon) to your server's `https://api...` address.

## Server

See `deploy/README.md` to set up the free server. Run the server tests with `cd server && npm test`.
