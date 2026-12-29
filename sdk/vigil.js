// Vigil SDK: agents come in here, the visual draws them. Description in AGENTS.md
(() => {
  const host = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.vigil, q = new URLSearchParams(location.search), base = document.currentScript.src.replace(/[^/]*$/, '');
  const mocked = !host || q.has('agents'), post = (m) => { if (host) host.postMessage(m); };
  const SAY = { queued: 'queued', thinking: 'thinking', working: 'working', waiting: 'waiting for subagents', asking: 'waiting for you', error: 'error', done: 'finished' };
  // System language. The translation key is the source string itself; files are shared with the app: strings/<language>.json
  const LANGS = ['de', 'es', 'fr', 'it', 'ja', 'ko', 'pl', 'pt', 'ru', 'tr', 'uk', 'zh'], want = (q.get('lang') ? [q.get('lang')] : navigator.languages || ['en']).map((l) => l.slice(0, 2)), lang = want.find((l) => l === 'en' || LANGS.includes(l)) || 'en'; let words = {};
  const t = (s, ...a) => (words[s] || s).replace(/\{(\d)\}/g, (_, i) => a[i]), read = (l) => fetch(base + 'strings/' + l + '.json').then((r) => r.json()).catch(() => ({}));
  const spoken = lang === 'en' ? Promise.resolve() : read(lang).then((w) => { words = w; });
  // An invisible window (shot, check) gets no frames from the system and its timers are throttled. Frames go through the message channel,
  // and duration is measured together with the GPU: reading one pixel waits for the end of drawing
  const cost = []; let total = 0;
  if (q.has('shot')) {
    let queue = new Map(), n = 0, next = 0; const ch = new MessageChannel(), probe = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
    window.requestAnimationFrame = (f) => { queue.set(++n, f); return n; }; window.cancelAnimationFrame = (i) => queue.delete(i);
    ch.port1.onmessage = () => { const t = performance.now(); if (t >= next && queue.size) { next = t + 16; const run = queue; queue = new Map(); for (const f of run.values()) f(t); const c = document.querySelector('canvas'); if (c && c.width) { probe.drawImage(c, 0, 0, 1, 1); probe.getImageData(0, 0, 1, 1); } total++; cost.push(performance.now() - t); } ch.port2.postMessage(0); }; ch.port2.postMessage(0);
  }

  const map = new Map(), errors = []; let visual = null, list = [], got = false, over = null, mouse = null, shown = 0;
  addEventListener('error', (e) => errors.push(e.message || 'didn\'t load ' + (e.target && (e.target.src || e.target.href))), true);
  addEventListener('unhandledrejection', (e) => errors.push(String(e.reason)));

  // Children and depth are computed here, so each visual doesn't redo it
  const relink = () => {
    for (const a of map.values()) a.children = [];
    for (const a of map.values()) if (a.parent && map.has(a.parent)) map.get(a.parent).children.push(a.id); else a.parent = null;
    // A forked chat is independent, so it is not in children. In the list it comes right after the chat it forked from
    const forks = new Map(); for (const a of map.values()) { if (a.parent || !map.has(a.fork) || a.fork === a.id) a.fork = null; if (a.fork) forks.set(a.fork, [...(forks.get(a.fork) || []), a]); }
    list = []; const seen = new Set(), walk = (a, d) => { if (seen.has(a)) return; seen.add(a); a.depth = d; list.push(a); for (const k of a.children) walk(map.get(k), d + 1); for (const f of forks.get(a.id) || []) walk(f, 0); };
    for (const a of [...map.values()]) if (!a.parent && !a.fork) walk(a, 0); for (const a of [...map.values()]) if (!seen.has(a)) { a.fork = null; walk(a, 0); }
  };
  const receive = (m) => {
    const change = { added: [], changed: [], removed: [] };
    if (m.hello) { for (const id of map.keys()) if (!m.set.some((a) => a.id === id)) change.removed.push(id); Object.assign(vigil.settings, m.settings); vigil.fadeSeconds = m.fadeSeconds || vigil.fadeSeconds; got = true; }
    for (const id of m.gone || []) if (map.has(id)) change.removed.push(id);
    for (const id of change.removed) map.delete(id);
    for (const a of m.set || []) { const old = map.get(a.id); (old ? change.changed : change.added).push(a.id); map.set(a.id, { ...a }); }
    relink(); if (over && over.id && !map.has(over.id)) point(null); if (visual && got) { visual.agents(list, change); if (over) point(over); }
  };

  // Cursor label: one for all visuals
  const box = document.createElement('div'), root = box.attachShadow({ mode: 'closed' }); box.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
  root.innerHTML = `<style>
    :host { font: 500 14px/20px -apple-system, system-ui, sans-serif; -webkit-font-smoothing: antialiased }
    div { position: absolute; box-sizing: border-box; color: var(--vigil-ink, #eef3f7); background: var(--vigil-paper, rgba(10,14,20,.88)); border-radius: 8px; opacity: 0; transition: opacity .14s }
    #tag { left: 0; top: 0; max-width: 380px; padding: 9px 13px 10px } #tag b { display: block; font-size: 15px; font-weight: 600; text-wrap: balance } #tag span { display: block; opacity: .74; overflow: hidden; text-overflow: ellipsis; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical }
    #hint { left: 50%; bottom: 28px; transform: translateX(-50%); padding: 7px 14px; font-weight: 400; white-space: nowrap } .on { opacity: 1 }</style><div id="tag"><b></b><span></span></div><div id="hint"></div>`;
  const tag = root.getElementById('tag'), hint = root.getElementById('hint'); let hintT = 0;
  const say = (s, ms = 2600) => { hint.textContent = s; hint.className = 'on'; clearTimeout(hintT); hintT = setTimeout(() => { hint.className = ''; }, ms); };
  const point = (h) => {
    const was = over && over.id; over = h; const a = h && h.id ? map.get(h.id) : null, id = a ? a.id : null;
    if (was !== id && visual && visual.hover) visual.hover(id); tag.className = h && (a || h.title) ? 'on' : ''; if (!h || !(a || h.title)) return;
    tag.children[0].textContent = a ? a.name : h.title; tag.children[1].textContent = a ? [t(a.state === 'waiting' && !a.children.some((k) => map.get(k).state !== 'done') && (a.detail || a.children.length) ? 'waiting for a background process' : SAY[a.state]), a.detail, a.project, a.fork && t('forked from “{0}”', map.get(a.fork).name)].filter(Boolean).join(' · ') : h.note || '';
    const x = h.x ?? mouse.x, y = h.y ?? mouse.y, r = h.r ?? 12, b = tag.getBoundingClientRect(), gap = r + 12, up = y + gap + b.height > innerHeight - 12;
    tag.style.transform = `translate(${Math.round(Math.max(12, Math.min(innerWidth - b.width - 12, x - b.width / 2)))}px, ${Math.round(up ? Math.max(12, y - gap - b.height) : y + gap)}px)`;
  };
  // hit() returns the agent id or { id, x, y, r }: where it is drawn. For a label not tied to an agent — { title, note, x, y, r }
  const ask = (x, y) => { const h = visual && visual.hit ? visual.hit(x, y) : null; return !h ? null : typeof h === 'string' ? { id: h } : h; };
  const look = () => { if (mouse) { const h = ask(mouse.x, mouse.y); if (h || over) point(h); cursor(); } };
  const cursor = () => { document.documentElement.style.cursor = performance.now() - shown > 3000 ? 'none' : over && over.id && (map.get(over.id) || {}).canOpen ? 'pointer' : 'default'; };
  const open = (id) => { const a = map.get(id); if (!a || !a.canOpen) return false; if (mocked) say(t('Would open: {0}', a.name)); else post({ type: 'open', id }); return true; };

  const vigil = window.vigil = {
    settings: {}, fadeSeconds: 1200, language: lang, t, receive, open, say,
    get agents() { return list; }, get: (id) => map.get(id),
    close: () => post({ type: 'close' }),
    /** agents(list, change) — draw these agents; hit(x, y) — who is under the cursor; hover(id) — highlight it */
    start(v) {
      visual = v; document.body.append(box); let down = null;
      addEventListener('pointermove', (e) => { if (!mouse && !q.has('shot')) say(t('Esc to close')); mouse = { x: e.clientX, y: e.clientY }; shown = performance.now(); look(); });
      document.addEventListener('pointerleave', () => { mouse = null; point(null); });
      addEventListener('pointerdown', (e) => { down = { x: e.clientX, y: e.clientY }; });
      addEventListener('click', (e) => { if (down && Math.hypot(e.clientX - down.x, e.clientY - down.y) > 5) return; const h = ask(e.clientX, e.clientY); if (h && h.id) open(h.id); });
      addEventListener('keydown', (e) => { if (e.key === 'Escape') vigil.close(); });
      setInterval(look, 200);
      if (got) visual.agents(list, { added: list.map((a) => a.id), changed: [], removed: [] });
      if (mocked) { const s = document.createElement('script'); s.src = base + 'mock.js'; spoken.then(() => document.head.append(s)); fetch('visual.json').then((r) => r.json()).then((m) => Object.assign(vigil.settings, { ...m.settings, ...vigil.settings })).catch(() => {}); } else post({ type: 'ready' });
    },
    /** Where the agent is drawn: { x, y, r }, or null if hit() can't find it */
    find(id) {
      if (!visual || !visual.hit) return null;
      for (const step of [12, 5]) for (let y = 2; y < innerHeight; y += step) for (let x = 2; x < innerWidth; x += step) { const h = ask(x, y); if (h && h.id === id) return { x: h.x ?? x, y: h.y ?? y, r: h.r ?? 12 }; }
      return null;
    },
    /** For vigil check: whether all agents can be found with the cursor and how long a frame takes */
    report() {
      const seen = new Set(), gone = visual ? list : [], step = gone.length > 300 ? 4 : 6; if (visual && visual.hit) for (let y = 2; y < innerHeight; y += step) for (let x = 2; x < innerWidth; x += step) { const h = ask(x, y); if (h && h.id) seen.add(h.id); }
      // The graph skips every other frame, so we take the top quarter, not the average
      const f = cost.slice(-60).sort((a, b) => a - b), ms = f.length ? f[Math.floor(f.length * .8)] : 0; return { started: !!visual, agents: list.length, reachable: seen.size, frames: total, frame: ms, errors: errors.slice(0, 5) };
    },
  };
})();
