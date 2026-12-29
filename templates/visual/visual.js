// The layout, camera, hover and opening of the chat are done by vigil.graph. Only the look is here.
// Need something other than a graph? See "A visual from scratch" in AGENTS.md
const COLOR = { queue: '#5b616e', think: '#7aa2c9', tool: '#e6edf3', wait: '#5f7c94', err: '#d9534f', done: '#8d94a1', dark: '#33373f', gone: '#33373f' };

vigil.graph(document.querySelector('canvas'), ({ settings }) => ({
  resize(G) {},
  draw(ctx, G, scene) {
    ctx.fillStyle = '#14161a'; ctx.fillRect(0, 0, G.W, G.H);
    for (const a of scene.A) {
      if (!a.parent) continue;
      const waits = Math.min(a.askE, a.parent.askE); // path from the root to the agent waiting for the person
      ctx.globalAlpha = (1 - a.dis) * a.grow; ctx.strokeStyle = waits > .1 ? settings.accent : '#3a404a'; ctx.lineWidth = .6 + .3 * Math.sqrt(a.s.sub) + a.hl * 1.5; ctx.setLineDash(a.fork ? [2, 6] : []); // dashes = forked chat, not a subagent
      ctx.beginPath(); ctx.moveTo(a.parent.sx, a.parent.sy); ctx.quadraticCurveTo(a.qx, a.qy, a.sx, a.sy); ctx.stroke();
    }
    for (const a of scene.A) {
      ctx.globalAlpha = (1 - a.dis) * (.35 + .65 * a.heat); ctx.fillStyle = a.hub ? '#b48ead' : a.st === 'ask' ? settings.accent : COLOR[a.st]; // hub = project root, not an agent: a color no state uses
      ctx.beginPath(); ctx.arc(a.sx, a.sy, a.rs * (1 + .15 * a.flash), 0, 7); ctx.fill();
      if (a.ask > .05) { ctx.globalAlpha = a.ask; ctx.strokeStyle = settings.accent; ctx.lineWidth = 1.5; ctx.beginPath(); ctx.arc(a.sx, a.sy, a.rs * 1.8 + 2, 0, 7); ctx.stroke(); }
    }
  },
}), { dpr: 2 });
