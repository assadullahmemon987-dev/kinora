# Kinora

Live video classes for Windows and Android: up to 100 students, 2-hour classes, running on free hosting.

| Folder | What it is |
| --- | --- |
| `app/` | The Flutter app (builds the Android APK and the Windows app) |
| `server/` | Small Node.js server: class codes, join passes, class files |
| `deploy/` | Free-server setup (LiveKit on Oracle Cloud Always Free) |

## Phase 1 features

- Works as an Android app, a Windows app, and in any web browser (Chrome, Edge, Firefox, Opera) at the server's address
- Student accounts: the teacher adds students; each gets a student ID and 6-digit password. Only listed students can join, a login works on one device at a time, and the teacher can reset or block it
- Attendance per day, recorded automatically when students join
- Mic and camera buttons for everyone; teacher can mute or let speak each student, turn a student's camera off or ask them to turn it on, mute all, and allow or stop students unmuting themselves

- Teacher creates a class and gets a fixed 9-digit code
- Students join with the code, their student ID and password; cameras and mics off by default
- Teacher video capped at about 540p to stay inside the free 10 TB/month
- Screen sharing (Windows: choose screen or window; Android: whole screen)
- Share files (PDF, PowerPoint, Word, Excel, images; up to 25 MB, kept 7 days)
- Share links (for example Google Drive files, folders and recordings)
- Chat, raise hand, "let speak", mute all
- Class materials library: PDFs, slides, Word files, images, voice notes and Google Drive links that students open any time with the class code (kept until the teacher deletes them)
- Record button that shows a "Recording" badge; the teacher records locally (OBS, Game Bar or Android screen recorder)

## Class tools

- Waiting room, lock the class, remove a student, end the class for everyone
- Co-teachers: a student account that gets the class controls during the class
- Breakout rooms (up to 20): mix students or choose, move them, visit, message all rooms, "Help" button for students
- Polls and quizzes with live counts, shared results and "who answered what"
- Reactions, and lasting answers next to a name (Yes, No, Slower, Faster, Break)
- Gallery and speaker view, pin (own screen), spotlight (everyone), focus mode (students see only the teacher)
- Whiteboard with pens, shapes (arrow, circle, triangle, graph axes...), typed text with physics symbols, up to 30 pages, and saving a page as a picture
- Private chat, chat rules (everyone, only the teacher, nobody), copy the chat
- Class timer, choice of microphone, speaker and camera, "Save data" (no camera videos)
- Shortcuts: Alt+A microphone, Alt+V camera, Alt+Y raise hand

Waiting room, lock, co-teachers, breakout rooms and "end for everyone" need the matching server version.

## Getting the apps

Every push to `main` builds the apps on GitHub Actions. Open **Actions > latest run > Artifacts** to download:

- `Kinora-Android-APK`: install on Android (allow installs from unknown sources)
- `Kinora-Windows`: unzip and run `kinora.exe`

The web version needs no install: open the server's address (for example `https://api.your-school.duckdns.org`) in a browser. Browser limits: screen sharing works in desktop browsers only (not on phones), and recording uses the teacher's own recorder as in the apps.

Set the server address in the app's settings (gear icon) to your server's `https://api...` address.

## Server

See `deploy/README.md` to set up the free server. Run the server tests with `cd server && npm test`.

## Android signing key

Released APKs are signed with one permanent key, so phones can update the app without uninstalling it.
The key is the repository secret `KINORA_ANDROID_KEY` (Settings > Secrets and variables > Actions), one line:
the password, a colon, and the PKCS#12 key file in base64 (alias `kinora`). It is never in the code.
Keep a second copy somewhere safe: without this key, every phone must uninstall Kinora once more.

## Translations

The app is in English and Urdu. Write texts as `tr('English text')` and add the Urdu to
`app/lib/services/ur.dart`; a test fails when one is missing.
