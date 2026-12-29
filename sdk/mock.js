// Fake agents: trees grow deep and wide, agents think, work, ask, err, fade and wake up.
// ?agents=150 how many, ?speed=4 how many times faster, ?seed=1 a different set
(() => {
  const q = new URLSearchParams(location.search), N = Math.max(0, +(q.get('agents') ?? 150)), speed = +(q.get('speed') || 1); let s = +(q.get('seed') || 3);
  const rnd = () => { s = s + 0x6D2B79F5 | 0; let t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }, any = (l) => l[rnd() * l.length | 0], now = () => Date.now() / 1000;
  const JOBS = ['Database migration', 'New search', 'Autotests', 'Profile redesign', 'Log analysis', 'Payments', 'Documentation', 'UI translation', 'Speed up build', 'Onboarding', 'Analytics', 'Access rights'], SUBS = ['Find the cause', 'Read the docs', 'Review edits', 'Build project', 'Write tests', 'Compare options', 'Analyze module', 'Update dependencies'];
  const TOOLS = ['Bash: run tests', 'Read: index.ts', 'Edit: schema.sql', 'WebFetch', 'Grep: useSession', 'Write: README.md'], REPOS = ['atlas', 'bridge', 'comet', 'delta', 'ember', 'fjord', 'grove', 'harbor'];
  const all = new Map(); let id = 0; const kids = (a) => [...all.values()].filter((k) => k.parent === a.id);
  const born = (p, from) => { const a = { id: 'mock:' + ++id, parent: p ? p.id : null, fork: from ? from.id : undefined, source: 'mock', name: vigil.t(p ? any(SUBS) : any(JOBS)), state: 'queued', project: p ? undefined : rnd() < .8 ? any(REPOS.slice(0, Math.max(1, Math.ceil(Math.sqrt(N) / 2)))) : undefined, startedAt: now(), canOpen: true, alive: true, d: p ? p.d + 1 : 0, next: now() + rnd() * 2 / speed }; all.set(a.id, a); return a; };
  const set = (a, state, hold) => { a.state = state; a.detail = state === 'working' ? vigil.t(any(TOOLS)) : undefined; a.next = now() + hold * (.5 + rnd()) / speed; if (state === 'done') a.endedAt = now(); else delete a.endedAt; };
  const start = Math.min(N, Math.ceil(N * .85)), roots = Math.max(1, Math.round(.9 * Math.pow(N, .5))); let front = [];
  for (let i = 0; i < start; i++) { const p = i < roots ? null : front[Math.floor(Math.pow(rnd(), .6) * front.length)], a = born(p, i < roots && i % 5 === 4 ? front[i - 3] : null); front.push(a); if (front.length > 60) front.splice(rnd() * 30 | 0, 1); }
  const has = new Set([...all.values()].map((a) => a.parent)); let asks = Math.min(5, Math.ceil(N / 200)), errs = Math.min(4, Math.floor(N / 40));
  for (const a of [...all.values()].reverse()) { const r = rnd(); if (has.has(a.id)) set(a, r < .7 ? 'waiting' : 'thinking', 30); else if (asks && a.d > 1) { asks--; set(a, 'asking', 60); } else if (errs && r < .3) { errs--; set(a, 'error', 40); } else if (r < .72) set(a, r < .35 ? 'thinking' : 'working', 8); else { set(a, 'done', 60); a.endedAt -= Math.pow(rnd(), 2) * vigil.fadeSeconds * 1.3; } }
  const clean = ({ next, d, ...a }) => a, sent = new Map(), flush = (hello) => { const set = []; for (const a of all.values()) { const c = clean(a), k = JSON.stringify(c); if (sent.get(a.id) !== k) { sent.set(a.id, k); set.push(c); } } const gone = [...sent.keys()].filter((k) => !all.has(k)); gone.forEach((k) => sent.delete(k)); if (hello || set.length || gone.length) vigil.receive({ hello, settings: {}, set, gone }); };
  flush(true);
  setInterval(() => {
    const t = now(), busy = new Set([...all.values()].filter((a) => a.state !== 'done').map((a) => a.parent)); let ask = 0; for (const a of all.values()) if (a.state === 'asking') ask++;
    for (const a of [...all.values()]) {
      if (t < a.next) continue; const r = rnd(), leaf = !busy.has(a.id);
      if (a.state === 'done') { if (r < .25 && (!a.parent || (all.get(a.parent) || {}).state !== 'done')) set(a, 'thinking', 6); else if (all.size > N * .9 && !kids(a).length) all.delete(a.id); else a.next = t + 20 / speed; }
      else if (!leaf) set(a, r < .6 ? 'waiting' : r < .8 ? 'thinking' : 'working', 14);
      else if (r < .12 && all.size < N && a.state !== 'queued') { for (let i = 1 + rnd() * 3 | 0; i--;) born(a); set(a, 'waiting', 20); }
      else if (r < .24 && a.parent && all.size > N * .7) set(a, 'done', 40); else if (r < .26 && ask < 1 + N / 300 && a.d) { ask++; set(a, 'asking', 25); } else if (r < .27 && a.d) set(a, 'error', 20); else set(a, a.state === 'thinking' ? 'working' : 'thinking', 6);
    }
    if (all.size < N * .8) born(null); flush();
  }, 500 / Math.min(4, speed));
})();
