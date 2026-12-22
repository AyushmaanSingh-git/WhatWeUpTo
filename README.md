# WhatWeUpTo! — Minimal Liquid Glass Class WhatsApp Analyser

**WhatWeUpTo!** turns noisy student WhatsApp groups (**Official** + **Unofficial**) into a minimal, smoothly animated checklist — starting **from now** (no old history flood). Unseen items stay safely in your checklist until you click / mark them as read, at which point they animate away.

## Features
- **Start From Now Baseline**: Tracks only new messages after your baseline timestamp.
- **Read-to-Clear Checklist**: Click any item's circle to mark it as read and make it disappear smoothly (with a `Seen` drawer to restore if needed). Unseen items are never auto-deleted.
- **2-Stage BS Filter + Hybrid AI**:
  - **Stage 1 (Local Free Filter)**: Strips 50–90% of memes, stickers, greetings, and chatter before AI runs.
  - **Stage 2**: Defaults to **Apple Local AI (`FoundationModels` on Apple Silicon Mac)**, with optional **Google Gemini**, **OpenAI (GPT / Codex)**, **Anthropic Claude**, or **Offline Rule Engine**.
- **Automated Mac WhatsApp Desktop Reader**: Reads your chosen WhatsApp groups read-only once Full Disk Access is granted, plus automatic Inbox folder watching (`~/.whatweupto/inbox/`).
- **Liquid Glass UI (Mac + Phone Web/PWA)**: Native SwiftUI Liquid Glass app in Xcode (`WhatWeUpTo.xcodeproj`) + matching Glass UI web app for your Android phone / iPhone / friends.

---

## Run the Mac App in Xcode 27
```bash
open /Users/rudra-ka-khazana/.gemini/antigravity/scratch/WhatWeUpto/WhatWeUpTo.xcodeproj
```
Press **Cmd+R** in Xcode to launch **WhatWeUpTo!.app**.

## Run the Phone / Web Glass UI Server
```bash
swift run --disable-sandbox --package-path /Users/rudra-ka-khazana/.gemini/antigravity/scratch/WhatWeUpto whatweupto serve --port 8080 --demo
```
Open `http://localhost:8080` on Mac, or the printed `http://<your-mac-ip>:8080` URL on your Android phone (Chrome → **Add to Home Screen**).
