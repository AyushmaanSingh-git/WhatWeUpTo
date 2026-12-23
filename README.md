# WhatWeUpTo!

**Stop scrolling through 500 "gm bhai" and sticker messages just to find one postponed quiz or Google Drive link.**

**WhatWeUpTo!** is a minimal macOS Liquid Glass app (with a companion Glass Web PWA for Android & iPhone) that automatically turns your **Official** and **Unofficial** WhatsApp class groups into a clean, actionable checklist.

## Why WhatWeUpTo!?
- **Start From Now:** Tracks messages from your chosen baseline timestamp forward — no flood of old chat history.
- **Read-to-Disappear Checklist:** Click any item to mark it as read and watch it animate out of your list into the `Seen` tab. Unseen items are **never** auto-deleted.
- **2-Stage BS Filter:**
  1. **Local Rule Filter:** Instantly drops memes, `<Media omitted>`, emoji reactions, birthday spam, and off-topic banter while rescuing buried academic gold (rescheduled labs, Drive notes, exam tips).
  2. **Hybrid AI Extraction:** Uses **Apple Local AI (`FoundationModels`)** on Apple Silicon Macs by default (free, private, offline), with optional **Google Gemini**, **OpenAI**, or **Claude** API support.
- **Automated Mac Sync (Folder-Only Permission):** Sandboxed read-only access to **only** the specific WhatsApp folder you select via macOS Security-Scoped Bookmarks (no Full Disk Access required), or local `.txt` export inbox folders (`~/.whatweupto/inbox/`).
- **Liquid Glass Everywhere:** Native SwiftUI Liquid Glass UI for macOS 27 / Xcode 27, plus a built-in Glass UI web server you can open on your phone or share on your network.

---

## Run the Mac App in Xcode 27
```bash
open WhatWeUpTo.xcodeproj
```
Press **Cmd + R** in Xcode to launch **WhatWeUpTo!.app**.

## Run the Phone / Web Glass UI Server
```bash
swift run --disable-sandbox whatweupto serve --port 8080 --demo
```
Open `http://localhost:8080` on Mac, or the printed `http://<your-mac-ip>:8080` URL on your Android phone (Chrome → **Add to Home Screen**).
