import Foundation

enum WebDashboardHTML {
    static let manifestJSON = """
    {
      "name": "WhatWeUpTo! — Class WhatsApp Analyser",
      "short_name": "WhatWeUpTo!",
      "start_url": "/",
      "display": "standalone",
      "background_color": "#090d16",
      "theme_color": "#4f46e5",
      "icons": []
    }
    """

    static let indexHTML = """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover" />
      <meta name="theme-color" content="#090d16" />
      <link rel="manifest" href="/manifest.json" />
      <title>WhatWeUpTo! — Minimal Class Checklist</title>
      <style>
        :root {
          --bg: #070b14;
          --glass: rgba(255, 255, 255, 0.065);
          --glass-hover: rgba(255, 255, 255, 0.105);
          --glass-border: rgba(255, 255, 255, 0.14);
          --text: #f3f6ff;
          --muted: #9aa7c7;
          --accent: #7c7fff;
          --cyan: #38bdf8;
          --green: #34d399;
          --amber: #fbbf24;
          --red: #fb7185;
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        body {
          margin: 0;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Segoe UI", Roboto, sans-serif;
          background:
            radial-gradient(620px circle at 12% 8%, rgba(99, 102, 241, 0.28), transparent 60%),
            radial-gradient(520px circle at 88% 18%, rgba(56, 189, 248, 0.20), transparent 62%),
            radial-gradient(600px circle at 50% 95%, rgba(16, 185, 129, 0.14), transparent 60%),
            var(--bg);
          background-attachment: fixed;
          color: var(--text);
          min-height: 100vh;
          padding-bottom: 72px;
        }
        .wrap { max-width: 780px; margin: 0 auto; padding: 0 16px; }
        header {
          position: sticky; top: 0; z-index: 30;
          backdrop-filter: blur(22px) saturate(170%);
          -webkit-backdrop-filter: blur(22px) saturate(170%);
          background: rgba(7, 11, 20, 0.65);
          border-bottom: 1px solid var(--glass-border);
          padding: 14px 0;
        }
        .top-row { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; }
        .brand { font-size: 1.25rem; font-weight: 800; letter-spacing: -0.02em; display: flex; align-items: center; gap: 10px; }
        .subpill {
          font-size: 0.72rem; font-weight: 600; padding: 4px 10px; border-radius: 999px;
          background: var(--glass); border: 1px solid var(--glass-border); color: var(--muted);
        }
        .actions { display: flex; gap: 8px; align-items: center; }
        .btn {
          background: var(--glass); border: 1px solid var(--glass-border); color: var(--text);
          padding: 8px 13px; border-radius: 999px; font-weight: 600; font-size: 0.82rem;
          cursor: pointer; backdrop-filter: blur(12px);
          transition: transform 0.18s ease, background 0.18s ease;
        }
        .btn:hover { background: var(--glass-hover); transform: translateY(-1px); }
        .btn:active { transform: scale(0.97); }
        .btn.primary {
          background: linear-gradient(135deg, rgba(124, 127, 255, 0.85), rgba(56, 189, 248, 0.7));
          border-color: rgba(255, 255, 255, 0.25);
        }
        .meta-bar {
          display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 8px;
          margin: 18px 0 12px; font-size: 0.8rem; color: var(--muted);
        }
        .tabs { display: flex; gap: 8px; overflow-x: auto; padding: 4px 0 14px; scrollbar-width: none; }
        .tabs::-webkit-scrollbar { display: none; }
        .tab {
          white-space: nowrap; padding: 8px 14px; border-radius: 999px;
          background: var(--glass); border: 1px solid var(--glass-border); color: var(--muted);
          font-size: 0.82rem; font-weight: 600; cursor: pointer;
          transition: all 0.2s cubic-bezier(.22,1,.36,1);
        }
        .tab.active { background: rgba(255,255,255,0.18); color: #fff; border-color: rgba(255,255,255,0.34); }
        .list { display: grid; gap: 11px; }
        .section-block { margin-bottom: 20px; }
        .section-header {
          display: flex; align-items: center; gap: 8px;
          margin: 4px 2px 10px; font-size: 0.9rem; font-weight: 700; letter-spacing: 0.01em;
        }
        .section-count {
          font-size: 0.72rem; padding: 2px 8px; border-radius: 999px;
          background: var(--glass); border: 1px solid var(--glass-border); color: var(--muted);
        }
        .glass-card {
          background: var(--glass);
          border: 1px solid var(--glass-border);
          border-radius: 20px;
          padding: 15px 16px;
          backdrop-filter: blur(22px) saturate(165%);
          -webkit-backdrop-filter: blur(22px) saturate(165%);
          box-shadow: 0 8px 30px rgba(0, 0, 0, 0.26), inset 0 1px 0 rgba(255,255,255,0.12);
          display: flex; gap: 14px; align-items: flex-start;
          transition: transform 0.34s cubic-bezier(.22,1,.36,1), opacity 0.28s ease, background 0.2s ease;
        }
        .glass-card:hover { background: var(--glass-hover); }
        .glass-card.vanishing {
          opacity: 0;
          transform: translateX(26px) scale(0.95);
          pointer-events: none;
        }
        .check-btn {
          width: 24px; height: 24px; min-width: 24px; border-radius: 50%; margin-top: 2px;
          border: 2px solid rgba(255,255,255,0.38); background: rgba(255,255,255,0.04);
          cursor: pointer; display: grid; place-items: center; color: transparent;
          transition: all 0.2s ease;
        }
        .check-btn:hover { border-color: var(--green); background: rgba(52,211,153,0.18); color: var(--green); }
        .check-btn.seen { border-color: var(--green); background: rgba(52,211,153,0.22); color: var(--green); }
        .card-body { flex: 1; min-width: 0; }
        .card-top { display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap; }
        .badges { display: flex; gap: 6px; flex-wrap: wrap; align-items: center; }
        .pill {
          font-size: 0.68rem; font-weight: 700; padding: 3px 8px; border-radius: 999px;
          text-transform: uppercase; letter-spacing: 0.04em;
          background: rgba(255,255,255,0.09); color: #dbeafe;
        }
        .pill.critical { background: rgba(251,113,133,0.2); color: var(--red); }
        .pill.high { background: rgba(251,191,36,0.2); color: var(--amber); }
        .pill.official { background: rgba(56,189,248,0.18); color: var(--cyan); }
        .pill.unofficial { background: rgba(167,139,250,0.2); color: #ddd6fe; }
        .title { font-size: 0.98rem; font-weight: 700; margin: 7px 0 4px; line-height: 1.35; }
        .details { font-size: 0.84rem; color: var(--muted); line-height: 1.45; }
        .due { font-size: 0.78rem; font-weight: 700; color: var(--amber); }
        a { color: var(--cyan); word-break: break-all; }
        .empty {
          text-align: center; padding: 48px 20px; border-radius: 22px;
          background: var(--glass); border: 1px dashed var(--glass-border); color: var(--muted);
        }
        textarea, input, select {
          width: 100%; background: rgba(0,0,0,0.28); color: var(--text);
          border: 1px solid var(--glass-border); border-radius: 12px; padding: 10px 12px;
          font-family: inherit; font-size: 0.88rem;
        }
        textarea { min-height: 110px; resize: vertical; }
        .panel { display: grid; gap: 14px; }
      </style>
    </head>
    <body>
      <header>
        <div class="wrap top-row">
          <div class="brand">
            <span>WhatWeUpTo!</span>
            <span class="subpill" id="unreadBadge">0 unread</span>
          </div>
          <div class="actions">
            <button class="btn" onclick="syncNow()">Sync</button>
            <button class="btn" onclick="loadDemo()">Demo</button>
            <button class="btn primary" onclick="switchTab('settings')">Setup</button>
          </div>
        </div>
      </header>

      <main class="wrap">
        <div class="meta-bar">
          <span id="baselineLabel">Tracking from now</span>
          <span id="noiseBadge">0% BS filtered</span>
        </div>

        <nav class="tabs">
          <button class="tab active" data-tab="all" onclick="switchTab('all')">Unread Checklist</button>
          <button class="tab" data-tab="deadline" onclick="switchTab('deadline')">Deadlines</button>
          <button class="tab" data-tab="todo" onclick="switchTab('todo')">To-Dos</button>
          <button class="tab" data-tab="update" onclick="switchTab('update')">Updates</button>
          <button class="tab" data-tab="material" onclick="switchTab('material')">Materials</button>
          <button class="tab" data-tab="seen" onclick="switchTab('seen')">Seen</button>
          <button class="tab" data-tab="settings" onclick="switchTab('settings')">Groups & AI</button>
        </nav>

        <section id="content"></section>
      </main>

      <script>
        let state = { report: null, config: null, tab: 'all' };

        async function fetchDashboard() {
          const res = await fetch('/api/dashboard');
          const data = await res.json();
          state.report = data.report;
          state.config = data.config;
          render();
        }

        function switchTab(tab) {
          state.tab = tab;
          document.querySelectorAll('.tab').forEach(el => el.classList.toggle('active', el.dataset.tab === tab));
          render();
        }

        async function syncNow() {
          await fetch('/api/sync', { method: 'POST' });
          await fetchDashboard();
        }

        async function loadDemo() {
          await fetch('/api/demo', { method: 'POST' });
          switchTab('all');
          await fetchDashboard();
        }

        async function resetBaseline() {
          await fetch('/api/baseline/now', { method: 'POST' });
          await fetchDashboard();
        }

        async function applyCustomBaseline() {
          const input = document.getElementById('baselineDateInput');
          if (!input || !input.value) return;
          const parsed = new Date(input.value);
          if (isNaN(parsed.getTime())) return;
          await fetch('/api/baseline', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ date: parsed.toISOString(), sync: true })
          });
          await fetchDashboard();
        }

        function toLocalInputValue(iso) {
          const d = iso ? new Date(iso) : new Date();
          const pad = n => String(n).padStart(2, '0');
          return `${d.getFullYear()}-${pad(d.getMonth()+1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
        }

        async function markRead(id, el) {
          const card = el.closest('.glass-card');
          if (card) card.classList.add('vanishing');
          setTimeout(async () => {
            await fetch('/api/items/' + encodeURIComponent(id) + '/read', { method: 'POST' });
            await fetchDashboard();
          }, 240);
        }

        async function markUnread(id) {
          await fetch('/api/items/' + encodeURIComponent(id) + '/unread', { method: 'POST' });
          await fetchDashboard();
        }

        async function submitChats(e) {
          e.preventDefault();
          const officialText = document.getElementById('officialInput').value;
          const unofficialText = document.getElementById('unofficialInput').value;
          await fetch('/api/analyze', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ officialText, unofficialText, replaceExisting: false })
          });
          switchTab('all');
          await fetchDashboard();
        }

        async function saveConfig(e) {
          e.preventDefault();
          const provider = document.getElementById('cfgProvider').value;
          const apiKey = document.getElementById('cfgKey').value;
          const model = document.getElementById('cfgModel').value;
          await fetch('/api/config', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ provider, apiKey, model })
          });
          await fetchDashboard();
          alert('Saved!');
        }

        function esc(s) {
          return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
        }

        function render() {
          const r = state.report;
          if (!r) return;
          const feed = r.feedItems || [];
          const unread = feed.filter(i => !i.isRead);
          const seen = feed.filter(i => i.isRead);

          document.getElementById('unreadBadge').textContent = unread.length + ' unread';
          const s = r.stats || {};
          const total = s.totalMessages || 0;
          const dropped = s.noiseDropped || 0;
          const pct = total > 0 ? Math.round((dropped / total) * 100) : 0;
          document.getElementById('noiseBadge').textContent = pct + '% BS filtered (' + (s.providerUsed || 'Local') + ')';
          if (r.trackingStartedAt) {
            document.getElementById('baselineLabel').textContent = 'From ' + new Date(r.trackingStartedAt).toLocaleString();
          }

          const root = document.getElementById('content');
          if (state.tab === 'settings') {
            const cfg = state.config || { provider: 'apple', apiKey: '', model: '' };
            root.innerHTML = `
              <div class="panel">
                <div class="glass-card" style="display:block">
                  <h3 style="margin:0 0 6px">Baseline Date (Start From Now or Backdate to Test)</h3>
                  <p class="details" style="margin:0 0 10px">Unseen items are never auto-deleted. Move the baseline back to test with earlier messages, or reset it to right now.</p>
                  <div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:10px">
                    <input id="baselineDateInput" type="datetime-local" value="${toLocalInputValue(r.trackingStartedAt)}" style="flex:1;min-width:200px" />
                    <button class="btn primary" onclick="applyCustomBaseline()">Set Baseline Date</button>
                  </div>
                  <button class="btn" onclick="resetBaseline()">Set Baseline to Now</button>
                </div>

                <form class="glass-card" style="display:block" onsubmit="saveConfig(event)">
                  <h3 style="margin:0 0 10px">AI Engine</h3>
                  <select id="cfgProvider" style="margin-bottom:10px">
                    <option value="apple" ${cfg.provider === 'apple' ? 'selected' : ''}>Apple Local AI (On-Device Mac)</option>
                    <option value="local" ${cfg.provider === 'local' ? 'selected' : ''}>Offline Rule Engine (Instant)</option>
                    <option value="gemini" ${cfg.provider === 'gemini' ? 'selected' : ''}>Google Gemini (API Key)</option>
                    <option value="openai" ${cfg.provider === 'openai' ? 'selected' : ''}>OpenAI (GPT / Codex)</option>
                    <option value="claude" ${cfg.provider === 'claude' ? 'selected' : ''}>Anthropic (Claude)</option>
                  </select>
                  <input id="cfgKey" type="password" value="${esc(cfg.apiKey)}" placeholder="API Key (not needed for Apple Local AI)" style="margin-bottom:10px" />
                  <input id="cfgModel" value="${esc(cfg.model)}" placeholder="Model override (optional)" style="margin-bottom:12px" />
                  <button class="btn primary" type="submit">Save AI Settings</button>
                </form>

                <form class="glass-card" style="display:block" onsubmit="submitChats(event)">
                  <h3 style="margin:0 0 10px">Manual Import (.txt export)</h3>
                  <textarea id="officialInput" placeholder="Paste Official group export..." style="margin-bottom:10px"></textarea>
                  <textarea id="unofficialInput" placeholder="Paste Unofficial group export..." style="margin-bottom:12px"></textarea>
                  <button class="btn primary" type="submit">Analyze & Add to Checklist</button>
                </form>
              </div>
            `;
            return;
          }

          if (state.tab === 'seen') {
            root.innerHTML = seen.length ? '<div class="list">' + seen.map(item => `
              <div class="glass-card" style="opacity:0.72">
                <button class="check-btn seen" title="Mark unread" onclick="markUnread('${esc(item.id)}')">✓</button>
                <div class="card-body">
                  <div class="badges">
                    <span class="pill">${esc(item.kind)}</span>
                    <span class="pill">${esc(item.subject)}</span>
                  </div>
                  <div class="title" style="text-decoration:line-through">${esc(item.title)}</div>
                  <div class="details">Click ✓ to restore to unread checklist</div>
                </div>
              </div>`).join('') + '</div>' : '<div class="empty">Nothing marked as read yet.</div>';
            return;
          }

          const items = state.tab === 'all' ? unread : unread.filter(i => i.kind === state.tab);
          if (!items.length) {
            root.innerHTML = '<div class="empty">All caught up! Nothing unread here. Unseen messages stay until you check them off.</div>';
            return;
          }

          const official = items.filter(i => i.groupKind === 'official');
          const unofficial = items.filter(i => i.groupKind !== 'official');

          function renderSection(title, color, list) {
            if (!list.length) return '';
            return `
              <div class="section-block">
                <div class="section-header" style="color:${color}">
                  <span>${title}</span>
                  <span class="section-count">${list.length}</span>
                </div>
                <div class="list">
                  ${list.map(item => `
                    <div class="glass-card">
                      <button class="check-btn" title="Mark as read & hide" onclick="markRead('${esc(item.id)}', this)">✓</button>
                      <div class="card-body">
                        <div class="card-top">
                          <div class="badges">
                            <span class="pill ${esc(item.priority)}">${esc(item.kind)}</span>
                            <span class="pill ${esc(item.groupKind)}">${esc(item.groupName)}</span>
                            <span class="pill">${esc(item.subject)}</span>
                          </div>
                          ${item.dueText ? `<span class="due">Due: ${esc(item.dueText)}</span>` : ''}
                        </div>
                        <div class="title">${esc(item.title)}</div>
                        <div class="details">${esc(item.details)}</div>
                        ${item.urlOrAttachment && item.urlOrAttachment.startsWith('http') ? `<div style="margin-top:6px"><a href="${esc(item.urlOrAttachment)}" target="_blank" rel="noopener">${esc(item.urlOrAttachment)}</a></div>` : ''}
                      </div>
                    </div>`).join('')}
                </div>
              </div>`;
          }

          root.innerHTML = renderSection('Official', 'var(--cyan)', official) + renderSection('Unofficial', '#ddd6fe', unofficial);
        }

        fetchDashboard();
        setInterval(fetchDashboard, 10000);
      </script>
    </body>
    </html>
    """
}
