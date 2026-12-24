import Foundation

public enum WebDashboardHTML {
    public static let manifestJSON = """
    {
      "name": "WhatWeUpTo!",
      "short_name": "WhatWeUpTo!",
      "start_url": "/",
      "display": "standalone",
      "background_color": "#111214",
      "theme_color": "#111214",
      "description": "Calm checklist for Official and Unofficial WhatsApp class groups."
    }
    """

    public static let indexHTML = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0, viewport-fit=cover" />
      <meta name="apple-mobile-web-app-capable" content="yes" />
      <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />
      <link rel="manifest" href="/manifest.json" />
      <title>WhatWeUpTo!</title>
      <style>
        :root {
          --bg: #111214;
          --sidebar: #16171a;
          --surface: #1b1c20;
          --border: rgba(255, 255, 255, 0.08);
          --text: #eceef2;
          --muted: #9aa0ad;
          --subtle: #6b7280;
          --accent: #4c8bf5;
          --orange: #e6953b;
          --blue: #5b9cf6;
          --teal: #38b2ac;
          --radius: 10px;
        }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Inter", system-ui, sans-serif;
          color: var(--text);
          background: var(--bg);
          min-height: 100vh;
          display: flex;
        }
        .sidebar {
          width: 224px;
          background: var(--sidebar);
          border-right: 1px solid var(--border);
          padding: 16px 10px;
          display: flex;
          flex-direction: column;
          gap: 4px;
          flex-shrink: 0;
          transition: transform 0.2s ease, margin-left 0.2s ease;
        }
        .sidebar.collapsed { margin-left: -224px; }
        @media (max-width: 720px) {
          .sidebar {
            position: fixed;
            top: 0; bottom: 0; left: 0;
            z-index: 40;
            margin-left: 0 !important;
            transform: translateX(0);
          }
          .sidebar.collapsed { transform: translateX(-100%); }
          .backdrop {
            position: fixed; inset: 0; background: rgba(0,0,0,0.45);
            z-index: 30; display: none;
          }
          .backdrop.show { display: block; }
        }
        .brand {
          font-size: 0.9rem; font-weight: 600; padding: 6px 10px 14px;
        }
        .nav-item {
          display: flex; align-items: center; justify-content: space-between;
          width: 100%; border: 0; background: transparent; color: var(--text);
          padding: 8px 10px; border-radius: 7px; font-size: 0.86rem; cursor: pointer;
          text-align: left;
        }
        .nav-item:hover { background: rgba(255,255,255,0.05); }
        .nav-item.active { background: rgba(255,255,255,0.09); font-weight: 500; }
        .nav-count { font-size: 0.78rem; color: var(--muted); }
        .sep { height: 1px; background: var(--border); margin: 10px 6px; }
        .sidebar-footer {
          margin-top: auto; padding: 10px; font-size: 0.72rem; color: var(--subtle);
        }
        .main {
          flex: 1; min-width: 0; display: flex; flex-direction: column;
        }
        header {
          display: flex; align-items: center; justify-content: space-between; gap: 12px;
          padding: 12px 20px; border-bottom: 1px solid var(--border);
        }
        .head-left { display: flex; align-items: center; gap: 12px; }
        .hamburger {
          width: 30px; height: 30px; border: 0; background: transparent; color: var(--muted);
          cursor: pointer; border-radius: 6px; font-size: 1.1rem; display: grid; place-items: center;
        }
        .hamburger:hover { background: rgba(255,255,255,0.06); color: var(--text); }
        h1 { font-size: 1.15rem; font-weight: 600; margin: 0; }
        .count-subtle { color: var(--subtle); font-size: 0.9rem; margin-left: 4px; }
        .kind-tabs { display: flex; gap: 4px; flex-wrap: wrap; }
        .kind-tab {
          border: 1px solid transparent; background: transparent; color: var(--muted);
          padding: 4px 10px; border-radius: 6px; font-size: 0.8rem; cursor: pointer;
        }
        .kind-tab.active {
          background: rgba(255,255,255,0.08); color: var(--text); border-color: var(--border);
        }
        main {
          padding: 20px 24px; max-width: 860px; width: 100%; margin: 0 auto;
        }
        .list {
          background: var(--surface); border: 1px solid var(--border);
          border-radius: var(--radius); overflow: hidden;
        }
        .row {
          display: flex; align-items: flex-start; gap: 12px; padding: 13px 14px;
          border-bottom: 1px solid var(--border); transition: background 0.12s, opacity 0.2s;
        }
        .row:last-child { border-bottom: 0; }
        .row:hover { background: rgba(255,255,255,0.025); }
        .row.vanishing { opacity: 0; }
        .check-btn {
          width: 20px; height: 20px; border-radius: 50%; margin-top: 2px;
          border: 1.5px solid rgba(255,255,255,0.28); background: transparent;
          color: transparent; cursor: pointer; flex-shrink: 0; font-size: 0.7rem;
          display: grid; place-items: center; padding: 0;
        }
        .check-btn:hover { border-color: var(--accent); color: var(--accent); }
        .check-btn.seen { border-color: var(--subtle); color: var(--muted); }
        .row-body { flex: 1; min-width: 0; cursor: pointer; }
        .row-title { font-size: 0.92rem; font-weight: 500; line-height: 1.35; }
        .row-preview { font-size: 0.82rem; color: var(--muted); margin-top: 3px; line-height: 1.4; }
        .row-meta {
          display: flex; align-items: center; gap: 7px; margin-top: 6px;
          font-size: 0.74rem; color: var(--subtle);
        }
        .dot { width: 6px; height: 6px; border-radius: 50%; display: inline-block; }
        .dot.deadline { background: var(--orange); }
        .dot.todo { background: var(--blue); }
        .dot.update { background: var(--muted); }
        .dot.material { background: var(--teal); }
        .row-due {
          font-size: 0.78rem; font-weight: 500; color: var(--orange);
          white-space: nowrap; flex-shrink: 0; margin-top: 2px;
        }
        .empty {
          text-align: center; padding: 64px 20px; color: var(--subtle); font-size: 0.88rem;
        }
        .panel { display: grid; gap: 14px; }
        .card {
          background: var(--surface); border: 1px solid var(--border);
          border-radius: var(--radius); padding: 16px;
        }
        .btn {
          border: 1px solid var(--border); background: rgba(255,255,255,0.06);
          color: var(--text); padding: 7px 13px; border-radius: 7px;
          font-size: 0.82rem; cursor: pointer;
        }
        .btn.primary { background: var(--accent); border-color: transparent; color: #fff; }
        input, select, textarea {
          width: 100%; background: var(--bg); color: var(--text);
          border: 1px solid var(--border); border-radius: 7px; padding: 9px 11px;
          font-family: inherit; font-size: 0.86rem;
        }
        textarea { min-height: 100px; resize: vertical; }
        .modal-bg {
          position: fixed; inset: 0; background: rgba(0,0,0,0.58);
          display: none; align-items: center; justify-content: center; padding: 20px; z-index: 50;
        }
        .modal-bg.open { display: flex; }
        .modal {
          background: var(--surface); border: 1px solid var(--border); border-radius: 12px;
          max-width: 560px; width: 100%; max-height: 82vh; overflow: auto;
        }
        .modal-head, .modal-foot {
          padding: 16px 18px; border-bottom: 1px solid var(--border);
          display: flex; justify-content: space-between; align-items: flex-start; gap: 12px;
        }
        .modal-foot { border-bottom: 0; border-top: 1px solid var(--border); justify-content: flex-end; }
        .modal-body { padding: 18px; }
        .full-msg {
          background: var(--bg); border: 1px solid var(--border); border-radius: 8px;
          padding: 12px; white-space: pre-wrap; line-height: 1.5; font-size: 0.86rem;
        }
      </style>
    </head>
    <body>
      <div class="backdrop" id="backdrop" onclick="toggleSidebar()"></div>
      <aside class="sidebar" id="sidebar">
        <div class="brand">WhatWeUpTo!</div>
        <button class="nav-item active" data-sec="official" onclick="switchSection('official')">
          <span>Official</span><span class="nav-count" id="offCount">0</span>
        </button>
        <button class="nav-item" data-sec="unofficial" onclick="switchSection('unofficial')">
          <span>Unofficial</span><span class="nav-count" id="unoffCount">0</span>
        </button>
        <button class="nav-item" data-sec="seen" onclick="switchSection('seen')">
          <span>Seen</span><span class="nav-count" id="seenCount">0</span>
        </button>
        <div class="sep"></div>
        <button class="nav-item" onclick="syncNow()"><span>Sync</span></button>
        <button class="nav-item" onclick="clearAndResync()"><span>Clear All & Re-sync</span></button>
        <button class="nav-item" data-sec="settings" onclick="switchSection('settings')"><span>Settings</span></button>
        <div class="sidebar-footer" id="baselineLabel">Tracking from now</div>
      </aside>

      <div class="main">
        <header>
          <div class="head-left">
            <button class="hamburger" onclick="toggleSidebar()" title="Menu">☰</button>
            <h1 id="pageTitle">Official</h1>
            <span class="count-subtle" id="pageCount">0</span>
          </div>
          <div class="kind-tabs" id="kindTabs">
            <button class="kind-tab active" data-kind="all" onclick="switchKind('all')">All</button>
            <button class="kind-tab" data-kind="tasks" onclick="switchKind('tasks')">Tasks</button>
            <button class="kind-tab" data-kind="update" onclick="switchKind('update')">Updates</button>
            <button class="kind-tab" data-kind="material" onclick="switchKind('material')">Materials</button>
          </div>
        </header>

        <main id="content"></main>
      </div>

      <div class="modal-bg" id="detailModal" onclick="if(event.target===this) closeModal()">
        <div class="modal">
          <div class="modal-head">
            <div>
              <div id="modalMeta" style="font-size:0.75rem;color:var(--muted);margin-bottom:4px"></div>
              <div id="modalTitle" style="font-size:1.05rem;font-weight:600"></div>
            </div>
            <button class="btn" onclick="closeModal()">Close</button>
          </div>
          <div class="modal-body">
            <div id="modalSub" style="font-size:0.78rem;color:var(--muted);margin-bottom:12px"></div>
            <div class="full-msg" id="modalFullMsg"></div>
            <div id="modalAttachment" style="margin-top:12px;font-size:0.82rem"></div>
          </div>
          <div class="modal-foot">
            <button class="btn primary" id="modalActionBtn"></button>
          </div>
        </div>
      </div>

      <script>
        let state = { report: null, config: null, section: 'official', kind: 'all' };

        function toggleSidebar() {
          const sb = document.getElementById('sidebar');
          const bd = document.getElementById('backdrop');
          sb.classList.toggle('collapsed');
          bd.classList.toggle('show', !sb.classList.contains('collapsed') && window.innerWidth <= 720);
        }

        async function fetchDashboard() {
          const res = await fetch('/api/dashboard');
          const data = await res.json();
          state.report = data.report;
          state.config = data.config;
          render();
        }

        function switchSection(sec) {
          state.section = sec;
          state.kind = 'all';
          document.querySelectorAll('.nav-item[data-sec]').forEach(el => el.classList.toggle('active', el.dataset.sec === sec));
          document.querySelectorAll('.kind-tab').forEach(el => el.classList.toggle('active', el.dataset.kind === 'all'));
          if (window.innerWidth <= 720) toggleSidebar();
          render();
        }

        function switchKind(kind) {
          state.kind = kind;
          document.querySelectorAll('.kind-tab').forEach(el => el.classList.toggle('active', el.dataset.kind === kind));
          render();
        }

        async function syncNow() {
          await fetch('/api/sync', { method: 'POST' });
          await fetchDashboard();
        }

        async function clearAndResync() {
          if (!confirm('Clear all items (including Seen) and re-sync from your current baseline date?')) return;
          await fetch('/api/clear-resync', { method: 'POST' });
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
          const row = el ? el.closest('.row') : null;
          if (row) row.classList.add('vanishing');
          setTimeout(async () => {
            await fetch('/api/items/' + encodeURIComponent(id) + '/read', { method: 'POST' });
            closeModal();
            await fetchDashboard();
          }, row ? 180 : 0);
        }

        async function markUnread(id) {
          await fetch('/api/items/' + encodeURIComponent(id) + '/unread', { method: 'POST' });
          closeModal();
          await fetchDashboard();
        }

        function openDetail(id) {
          const feed = (state.report && state.report.feedItems) || [];
          const item = feed.find(i => i.id === id);
          if (!item) return;
          const label = (item.kind === 'deadline' || item.kind === 'todo') ? 'TASK' : item.kind.toUpperCase();
          const isImp = item.tone ? item.tone === 'strict' : (item.priority === 'critical' || item.priority === 'high');
          document.getElementById('modalMeta').textContent = label + ' · ' + (isImp ? 'IMPORTANT' : 'GENERAL') + (item.dueText ? ' · Due ' + item.dueText : '');
          document.getElementById('modalTitle').textContent = item.title;
          const basis = item.dueBasis ? ' · ' + item.dueBasis : '';
          document.getElementById('modalSub').textContent = `${item.sender || 'Class'} · ${item.groupName || ''} · Sent ${new Date(item.timestamp).toLocaleString()}${basis}`;
          document.getElementById('modalFullMsg').textContent = item.fullMessage || item.details || item.title;
          const att = document.getElementById('modalAttachment');
          let extra = '';
          if (item.dateHistory && item.dateHistory.length) {
            extra += '<div style="margin-top:12px;font-size:0.78rem;color:var(--muted)"><strong style="color:var(--orange)">Date Changes:</strong><br/>' +
              item.dateHistory.map(c => `${esc(c.reason)}: ${esc(c.previousDueText)} → ${esc(c.newDueText)}`).join('<br/>') + '</div>';
          }
          if (item.relatedMessages && item.relatedMessages.length) {
            extra += `<div style="margin-top:12px;font-size:0.78rem;color:var(--muted)"><strong>Earlier Messages (${item.relatedMessages.length}):</strong>` +
              item.relatedMessages.map(m => `<div style="margin-top:6px;padding:8px;border:1px solid var(--border);border-radius:6px;background:var(--bg)"><div>${esc(m.sender)} · ${new Date(m.timestamp).toLocaleString()}</div><div style="margin-top:3px;white-space:pre-wrap">${esc(m.text)}</div></div>`).join('') + '</div>';
          }
          if (item.urlOrAttachment) {
            const linkHTML = item.urlOrAttachment.startsWith('http')
              ? `<a href="${esc(item.urlOrAttachment)}" target="_blank" style="color:var(--accent)">${esc(item.urlOrAttachment)}</a>`
              : esc(item.urlOrAttachment);
            extra = `<div style="margin-bottom:8px">${linkHTML}</div>` + extra;
          }
          att.innerHTML = extra;
          const btn = document.getElementById('modalActionBtn');
          if (item.isRead) {
            btn.textContent = 'Restore to Unread';
            btn.onclick = () => markUnread(item.id);
          } else {
            btn.textContent = 'Mark as Read';
            btn.onclick = () => markRead(item.id);
          }
          document.getElementById('detailModal').classList.add('open');
        }

        function closeModal() {
          document.getElementById('detailModal').classList.remove('open');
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
          switchSection('official');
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
          alert('Saved');
        }

        function esc(s) {
          return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
        }

        function render() {
          const r = state.report;
          if (!r) return;
          const feed = r.feedItems || [];
          const unreadOff = feed.filter(i => !i.isRead && i.groupKind === 'official');
          const unreadUnoff = feed.filter(i => !i.isRead && i.groupKind !== 'official');
          const seen = feed.filter(i => i.isRead);

          document.getElementById('offCount').textContent = unreadOff.length || '';
          document.getElementById('unoffCount').textContent = unreadUnoff.length || '';
          document.getElementById('seenCount').textContent = seen.length || '';
          if (r.trackingStartedAt) {
            document.getElementById('baselineLabel').textContent = 'Since ' + new Date(r.trackingStartedAt).toLocaleString();
          }

          const titleMap = { official: 'Official', unofficial: 'Unofficial', seen: 'Seen', settings: 'Settings' };
          document.getElementById('pageTitle').textContent = titleMap[state.section];
          document.getElementById('kindTabs').style.display = (state.section === 'official' || state.section === 'unofficial') ? 'flex' : 'none';

          const root = document.getElementById('content');
          if (state.section === 'settings') {
            document.getElementById('pageCount').textContent = '';
            const cfg = state.config || { provider: 'apple', apiKey: '', model: '' };
            root.innerHTML = `
              <div class="panel">
                <div class="card">
                  <h3 style="margin:0 0 6px;font-size:0.95rem">Baseline Date</h3>
                  <p style="margin:0 0 10px;font-size:0.82rem;color:var(--muted)">Move the baseline back to test with earlier messages, or reset it to right now.</p>
                  <div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:10px">
                    <input id="baselineDateInput" type="datetime-local" value="${toLocalInputValue(r.trackingStartedAt)}" style="flex:1;min-width:200px" />
                    <button class="btn primary" onclick="applyCustomBaseline()">Apply Baseline Date</button>
                  </div>
                  <button class="btn" onclick="resetBaseline()">Set Baseline to Now</button>
                </div>

                <form class="card" onsubmit="saveConfig(event)">
                  <h3 style="margin:0 0 10px;font-size:0.95rem">AI Engine</h3>
                  <select id="cfgProvider" style="margin-bottom:10px">
                    <option value="apple" ${cfg.provider === 'apple' ? 'selected' : ''}>Apple Local AI (On-Device Mac)</option>
                    <option value="local" ${cfg.provider === 'local' ? 'selected' : ''}>Offline Rule Engine (Instant)</option>
                    <option value="gemini" ${cfg.provider === 'gemini' ? 'selected' : ''}>Google Gemini (API Key)</option>
                    <option value="openai" ${cfg.provider === 'openai' ? 'selected' : ''}>OpenAI (GPT / Codex)</option>
                    <option value="claude" ${cfg.provider === 'claude' ? 'selected' : ''}>Anthropic (Claude)</option>
                  </select>
                  <input id="cfgKey" type="password" value="${esc(cfg.apiKey)}" placeholder="API Key (not needed for Apple Local AI)" style="margin-bottom:10px" />
                  <input id="cfgModel" value="${esc(cfg.model)}" placeholder="Model override (optional)" style="margin-bottom:12px" />
                  <button class="btn primary" type="submit">Save Settings</button>
                </form>

                <form class="card" onsubmit="submitChats(event)">
                  <h3 style="margin:0 0 10px;font-size:0.95rem">Manual Import (.txt)</h3>
                  <textarea id="officialInput" placeholder="Paste Official group export..." style="margin-bottom:10px"></textarea>
                  <textarea id="unofficialInput" placeholder="Paste Unofficial group export..." style="margin-bottom:12px"></textarea>
                  <button class="btn primary" type="submit">Analyze & Add</button>
                </form>
              </div>
            `;
            return;
          }

          let items = state.section === 'seen' ? seen : (state.section === 'official' ? unreadOff : unreadUnoff);
          if (state.section !== 'seen' && state.kind !== 'all') {
            items = state.kind === 'tasks'
              ? items.filter(i => i.kind === 'deadline' || i.kind === 'todo')
              : items.filter(i => i.kind === state.kind);
          }
          document.getElementById('pageCount').textContent = items.length;

          if (!items.length) {
            root.innerHTML = `<div class="empty">${state.section === 'seen' ? 'Nothing marked as read yet.' : 'All caught up in ' + titleMap[state.section] + '.'}</div>`;
            return;
          }

          const isImp = i => i.tone ? i.tone === 'strict' : (i.priority === 'critical' || i.priority === 'high');
          const renderRows = list => '<div class="list">' + list.map(item => {
            const showSub = item.subject && item.subject.toLowerCase() !== 'general' && item.subject.length <= 24;
            const dText = (item.details || '').trim();
            const isDupDue = item.dueText && (dText.toLowerCase() === 'deadline: ' + item.dueText.toLowerCase() || dText.toLowerCase() === item.dueText.toLowerCase());
            const preview = dText && !isDupDue && dText.toLowerCase() !== item.title.toLowerCase() ? dText : '';
            const isSeen = state.section === 'seen';
            const kindLabel = (item.kind === 'deadline' || item.kind === 'todo') ? 'Task' : item.kind;
            const remCount = item.reminderCount || (item.relatedMessages ? item.relatedMessages.length : 0);
            const prevDue = item.dateHistory && item.dateHistory.length ? item.dateHistory[0].previousDueText : '';
            return `
              <div class="row" style="${isSeen ? 'opacity:0.65' : ''}">
                <button class="check-btn ${isSeen ? 'seen' : ''}" onclick="${isSeen ? `markUnread('${esc(item.id)}')` : `markRead('${esc(item.id)}', this)`}" title="${isSeen ? 'Restore' : 'Mark as read'}">✓</button>
                <div class="row-body" onclick="openDetail('${esc(item.id)}')">
                  <div class="row-title" style="${isSeen ? 'text-decoration:line-through' : ''}">${esc(item.title)}</div>
                  ${preview ? `<div class="row-preview">${esc(preview)}</div>` : ''}
                  <div class="row-meta">
                    <span class="dot ${isImp(item) ? 'deadline' : esc(item.kind)}"></span>
                    <span>${esc(kindLabel)}</span>
                    ${remCount > 0 ? `<span>·</span><span>${remCount === 1 ? 'Reminder' : 'Reminder · ' + (remCount + 1) + ' msgs'}</span>` : ''}
                    ${showSub ? `<span>·</span><span>${esc(item.subject)}</span>` : ''}
                  </div>
                </div>
                ${item.dueText ? `<div style="text-align:right;flex-shrink:0"><div class="row-due">${esc(item.dueText)}</div>${prevDue ? `<div style="font-size:0.68rem;color:var(--subtle);text-decoration:line-through">was ${esc(prevDue)}</div>` : ''}</div>` : ''}
              </div>`;
          }).join('') + '</div>';

          if (state.section === 'seen') {
            root.innerHTML = renderRows(items);
          } else {
            const imp = items.filter(isImp);
            const gen = items.filter(i => !isImp(i));
            let html = '';
            if (imp.length) html += `<div style="font-size:0.72rem;font-weight:600;color:var(--muted);text-transform:uppercase;margin:0 0 8px 4px">Important · ${imp.length}</div>` + renderRows(imp);
            if (gen.length) html += `<div style="font-size:0.72rem;font-weight:600;color:var(--muted);text-transform:uppercase;margin:${imp.length ? '18px' : '0'} 0 8px 4px">General · ${gen.length}</div>` + renderRows(gen);
            root.innerHTML = html;
          }
        }

        if (window.innerWidth <= 720) {
          document.getElementById('sidebar').classList.add('collapsed');
        }
        fetchDashboard();
      </script>
    </body>
    </html>
    """
}
