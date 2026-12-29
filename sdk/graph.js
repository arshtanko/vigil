// Ready graph for visuals: tree layout, camera, states. Description in AGENTS.md
(() => {
  const lib = () => {
    const TAU = Math.PI * 2;
    const clamp = (x, a = 0, b = 1) => x < a ? a : x > b ? b : x;
    const lerp = (a, b, t) => a + (b - a) * t;
    const smooth = (a, b, x) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
    const mk = (s) => () => { s = s + 0x6D2B79F5 | 0; let t = Math.imul(s ^ s >>> 15, 1 | s); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
    const h2 = (i, j) => { let n = Math.imul(i, 374761393) + Math.imul(j, 668265263) | 0; n = Math.imul(n ^ n >>> 13, 1274126177); return ((n ^ n >>> 16) >>> 0) / 4294967296; };
    const noise = (x, s = 0) => { const i = Math.floor(x), f = x - i; return lerp(h2(i, s), h2(i + 1, s), f * f * (3 - 2 * f)); };
    const noise2 = (x, y, s = 0) => {
      const i = Math.floor(x), j = Math.floor(y); let f = x - i, g = y - j; f = f * f * (3 - 2 * f); g = g * g * (3 - 2 * g);
      const k = s * 1013; return lerp(lerp(h2(i + k, j), h2(i + 1 + k, j), f), lerp(h2(i + k, j + 1), h2(i + 1 + k, j + 1), f), g);
    };
    const hex = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
    const ramp = (stops) => {
      const S = stops.map(([t, c]) => [t, hex(c)]), out = [];
      for (let i = 0; i <= 80; i++) {
        const x = i / 80; let k = 0; while (k < S.length - 2 && x > S[k + 1][0]) k++;
        const u = clamp((x - S[k][0]) / (S[k + 1][0] - S[k][0]));
        out.push(S[k][1].map((v, q) => Math.round(lerp(v, S[k + 1][1][q], u))));
      }
      const css = out.map((c) => `rgb(${c})`), f = (x) => css[Math.round(clamp(x) * 80)];
      f.rgb = (x) => out[Math.round(clamp(x) * 80)]; return f;
    };
    const buf = (w, h) => { const c = document.createElement('canvas'); c.width = Math.max(1, w); c.height = Math.max(1, h); return c; };
    const sprite = (rgb, stops = [[0, 1], [.18, .55], [.45, .16], [1, 0]]) => {
      const c = buf(128, 128), x = c.getContext('2d'), g = x.createRadialGradient(64, 64, 0, 64, 64, 64);
      stops.forEach(([o, a]) => g.addColorStop(o, `rgba(${rgb},${a})`)); x.fillStyle = g; x.fillRect(0, 0, 128, 128); return c;
    };
    /** Points along link from agent a, edge to edge: this is how a fork is drawn (a.fork) */
    const dots = (a, gap) => {
      const p = a.parent, P = []; let s = 0, l = null, next = p.rs * (p.ask > .1 ? 1.9 : 1.25) + gap * .6; const len = Math.hypot(a.sx - p.sx, a.sy - p.sy), n = clamp(Math.ceil(len / 3), 8, 160);
      for (let i = 0; i <= n; i++) { const t = i / n, u = 1 - t, x = u * u * p.sx + 2 * u * t * a.qx + t * t * a.sx, y = u * u * p.sy + 2 * u * t * a.qy + t * t * a.sy; if (l) s += Math.hypot(x - l[0], y - l[1]); l = [x, y]; if (s >= next && Math.hypot(x - a.sx, y - a.sy) > a.rs * (a.ask > .1 ? 1.9 : 1.25) + gap * .4) { P.push(l); next = s + gap; } } return P;
    };
    return { TAU, clamp, lerp, smooth, mk, noise, noise2, hex, ramp, buf, sprite, dots };
  };

  // Small render kit: HDR scene, glow, tone curve
  const glkit = () => {
    const cv = document.createElement('canvas');
    const gl = cv.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'high-performance' });
    if (!gl) return null;
    const hdr = !!(gl.getExtension('EXT_color_buffer_float') || gl.getExtension('EXT_color_buffer_half_float'));
    const HEAD = `#version 300 es
precision highp float; precision highp int;
float h11(float p){p=fract(p*.1031);p*=p+33.33;p*=p+p;return fract(p);}
float h12(vec2 p){vec3 q=fract(vec3(p.xyx)*.1031);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}
vec2 h22(vec2 p){vec3 q=fract(vec3(p.xyx)*vec3(.1031,.1030,.0973));q+=dot(q,q.yzx+33.33);return fract((q.xx+q.yz)*q.zy);}
float h13(vec3 p){p=fract(p*.1031);p+=dot(p,p.zyx+31.32);return fract((p.x+p.y)*p.z);}
vec3 h33(vec3 p){p=fract(p*vec3(.1031,.1030,.0973));p+=dot(p,p.yxz+33.33);return fract((p.xxy+p.yxx)*p.zyx);}
float n2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h12(i),h12(i+vec2(1,0)),f.x),mix(h12(i+vec2(0,1)),h12(i+vec2(1,1)),f.x),f.y);}
float n3(vec3 p){vec3 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(mix(h13(i),h13(i+vec3(1,0,0)),f.x),mix(h13(i+vec3(0,1,0)),h13(i+vec3(1,1,0)),f.x),f.y),mix(mix(h13(i+vec3(0,0,1)),h13(i+vec3(1,0,1)),f.x),mix(h13(i+vec3(0,1,1)),h13(i+vec3(1,1,1)),f.x),f.y),f.z);}
float fbm2(vec2 p){float s=0.,a=.5;for(int i=0;i<5;i++){s+=a*n2(p);p=mat2(1.6,1.2,-1.2,1.6)*p+7.;a*=.5;}return s;}
`;
    const VFULL = 'out vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);uv=p;gl_Position=vec4(p*2.-1.,0.,1.);}';
    const prog = (vs, fs) => {
      const p = gl.createProgram();
      [[gl.VERTEX_SHADER, vs || VFULL], [gl.FRAGMENT_SHADER, fs]].forEach(([t, s]) => { const o = gl.createShader(t); gl.shaderSource(o, HEAD + s); gl.compileShader(o); if (!gl.getShaderParameter(o, gl.COMPILE_STATUS)) console.error(gl.getShaderInfoLog(o)); gl.attachShader(p, o); });
      gl.linkProgram(p); if (!gl.getProgramParameter(p, gl.LINK_STATUS)) console.error(gl.getProgramInfoLog(p));
      const loc = {}, at = (n) => n in loc ? loc[n] : (loc[n] = gl.getUniformLocation(p, n));
      return (u = {}) => {
        gl.useProgram(p); let unit = 0;
        for (const k in u) {
          const v = u[k], l = at(k); if (!l) continue;
          if (v instanceof WebGLTexture) { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, v); gl.uniform1i(l, unit++); }
          else if (v instanceof Float32Array) gl.uniform4fv(l, v);
          else if (Array.isArray(v)) gl['uniform' + v.length + 'f'](l, ...v);
          else if (k[0] === 'i') gl.uniform1i(l, v); else gl.uniform1f(l, v);
        }
      };
    };
    const target = (w, h) => {
      const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
      if (hdr) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null); else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      const f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
      return { t, f, w, h, free() { gl.deleteTexture(t); gl.deleteFramebuffer(f); } };
    };
    const vao0 = gl.createVertexArray();
    const into = (T) => { gl.bindFramebuffer(gl.FRAMEBUFFER, T ? T.f : null); gl.viewport(0, 0, T ? T.w : cv.width, T ? T.h : cv.height); };
    const full = () => { gl.bindVertexArray(vao0); gl.drawArrays(gl.TRIANGLES, 0, 3); };
    // Instances: n vec4 vectors per instance, four vertices as a strip
    const batch = (n, verts = 4) => {
      const vao = gl.createVertexArray(), b = gl.createBuffer(); gl.bindVertexArray(vao); gl.bindBuffer(gl.ARRAY_BUFFER, b);
      for (let i = 0; i < n; i++) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 4, gl.FLOAT, false, n * 16, i * 16); gl.vertexAttribDivisor(i, 1); }
      return (arr) => { if (!arr.length) return; gl.bindVertexArray(vao); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(arr), gl.DYNAMIC_DRAW); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, verts, arr.length / n / 4); };
    };
    const down = prog(null, `in vec2 uv;out vec4 o;uniform sampler2D src;uniform vec2 px;uniform float first;
vec3 s(vec2 d){vec3 c=min(texture(src,uv+d*px).rgb,vec3(40.));return first>.5?c/(1.+max(c.r,max(c.g,c.b))*.12):c;}
void main(){vec3 c=s(vec2(0))*.25+(s(vec2(-1,-1))+s(vec2(1,-1))+s(vec2(-1,1))+s(vec2(1,1)))*.125+(s(vec2(-2,0))+s(vec2(2,0))+s(vec2(0,-2))+s(vec2(0,2)))*.0625;o=vec4(c,1);}`);
    const up = prog(null, `in vec2 uv;out vec4 o;uniform sampler2D src;uniform vec2 px;uniform float k;
void main(){vec3 c=texture(src,uv).rgb*4.;for(int i=0;i<4;i++){vec2 d=vec2(i<2?-1.:1.,(i&1)==0?-1.:1.);c+=texture(src,uv+d*px).rgb;c+=texture(src,uv+(i<2?vec2(d.y,0):vec2(0,d.y))*px).rgb*2.;}o=vec4(c/16.*k,1);}`);
    const comp = prog(null, `in vec2 uv;out vec4 o;uniform sampler2D src,glow;uniform vec2 res;uniform float t,bloom,haze,expo,vig,sat;
vec3 aces(vec3 x){return clamp((x*(2.51*x+.03))/(x*(2.43*x+.59)+.14),0.,1.);}
void main(){vec3 g=texture(glow,uv).rgb;vec2 q=uv*res;
 vec2 w=haze*min(dot(g,vec3(.3)),1.4)*vec2(n2(q*.045+vec2(0,-t*2.6))-.5,n2(q*.045+vec2(9,-t*2.2))-.5)/res;
 vec3 c=texture(src,uv+w).rgb+g*bloom;vec2 v=uv-.5;c*=1.-vig*smoothstep(.12,.62,dot(v,v)*1.5);
 c=max(vec3(0),mix(vec3(dot(c,vec3(.25,.6,.15))),c,sat));c=pow(aces(c*expo),vec3(1./2.2));c+=(h12(gl_FragCoord.xy+fract(t)*91.)-.5)*.018;o=vec4(c,1);}`);
    let S = null, M = [];
    return {
      cv, gl, prog, batch, full, into, target,
      size(w, h) {
        if (cv.width === w && cv.height === h && S) return; cv.width = w; cv.height = h; [S, ...M].forEach((x) => x && x.free()); S = target(w, h); M = [];
        for (let i = 0; i < 7 && w > 8 && h > 8; i++) { w = Math.max(4, w >> 1); h = Math.max(4, h >> 1); M.push(target(w, h)); }
      },
      begin() { into(S); gl.disable(gl.BLEND); gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT); },
      blend() { gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); },
      end(u) {
        gl.disable(gl.BLEND); let p = S;
        M.forEach((m, i) => { into(m); down({ src: p.t, px: [1 / p.w, 1 / p.h], first: i ? 0 : 1 }); full(); p = m; });
        gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
        for (let i = M.length - 2; i >= 0; i--) { into(M[i]); up({ src: M[i + 1].t, px: [1 / M[i + 1].w, 1 / M[i + 1].h], k: u.spread ?? .82 }); full(); }
        gl.disable(gl.BLEND); into(null); comp({ sat: 1, ...u, src: S.t, glow: M[0].t }); full();
      },
      // Ribbon along an edge: one segment per instance. f(t, u) → [heat, pulse, light]
      ribbon(out, G, a, f, extra, r0 = 0, r1 = 0) {
        const len = G.len(a), n = Math.max(5, Math.round(len / (G.cam && G.cam.z < .3 ? 14 : 8))), p0 = a.parent, t0 = Math.min(.45, r0 / (2 * Math.hypot(a.qx - p0.sx, a.qy - p0.sy) + 1)), t1 = Math.max(t0, 1 - r1 / (2 * Math.hypot(a.sx - a.qx, a.sy - a.qy) + 1)); let A = null;
        for (let i = 0; i <= n; i++) {
          const t = t0 + (t1 - t0) * i / n, p = G.pt(a, t), q = G.pt(a, Math.min(1, t + .01)), o = G.pt(a, Math.max(0, t - .01)), dx = q[0] - o[0], dy = q[1] - o[1], d = Math.hypot(dx, dy) || 1, B = [p[0], p[1], -dy / d, dx / d, t * len, ...f(t, t * len, p)];
          if (A) out.push(A[0], A[1], A[2], A[3], B[0], B[1], B[2], B[3], A[4], B[4], A[5], B[5], A[6], B[6], A[7], B[7], ...extra); A = B;
        }
      },
    };
  };

  /** Agent graph: layout, camera, smooth states. The visual is left with drawing only.
   *  vigil.graph(canvas, (kit) => ({ resize(G) {}, draw(ctx, G, scene) {} }), { dpr }) */
  const graph = (el, painter, opt = {}) => {
    const L = lib(), { lerp, clamp, smooth, noise, mk, TAU } = L, ctx = el.getContext('2d'), paint = painter({ L, gl: glkit, settings: vigil.settings });
    const G = { W: 0, H: 0, dpr: 1, t: 0, px: 1, o: { fade: vigil.fadeSeconds, signals: 8, ...vigil.settings }, cam: { x: 0, y: 0, z: 1 }, lamps: [], q: 1 }, cam = G.cam;
    const NAME = { queued: 'queue', thinking: 'think', working: 'tool', waiting: 'wait', asking: 'ask', error: 'err', done: 'done' };
    // What each state shows: brightness, activity inside, emptiness, shape around
    const LOOK = { queue: { heat: .1, queue: 1 }, think: { heat: .72, act: .16 }, tool: { heat: 1, act: 1 }, wait: { heat: .62, hollow: 1 }, ask: { heat: 1, ask: 1 }, err: { heat: .82, err: 1 }, done: { heat: .8, done: 1 }, dark: { heat: .07 }, gone: { heat: .04 } }, KEYS = ['heat', 'act', 'hollow', 'ask', 'err', 'done', 'queue'];
    // A fork is its own chat: the path to the asking agent and the highlight don't go past it
    const above = (a) => a.fork ? null : a.parent;
    const live = (a) => a.st !== 'done' && a.st !== 'dark' && a.st !== 'gone', hash = (s) => { let h = 2166136261; for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619); return h | 0; };
    const slots = new Map(); let A = [], trees = [], pulses = [], bits = [], hover = null, view = null, input = 0, first = true, ready = false;

    // ── Tree ────────────────────────────────────────────────────────────
    const under = (s, l = []) => { l.push(s); for (const k of s.kids) under(k, l); return l; };
    const slot = (id, p, hub) => {
      let s = slots.get(id); if (s && s.p === p) return s;
      if (s) { detach(s); } else { const h = hash(id), r = mk(h); s = { id, kids: [], x: 0, y: 0, j: lerp(.94, 1.06, r()), g: lerp(.8, 1.5, r()), sd: (r() * 977 | 0) * .113, fresh: true, hub, r: 26, sub: 1 }; slots.set(id, s); s.a = born(s); }
      s.p = p; s.fresh = true; if (p) { p.kids.push(s); s.tree = p.tree; for (const o of under(s)) { o.tree = p.tree; o.fresh = true; } } else { s.tree = { root: s, x: 0, y: 0, fresh: true, at: s.a.wx === undefined ? null : [s.a.wx, s.a.wy] }; trees.push(s.tree); for (const o of under(s)) { o.tree = s.tree; o.fresh = true; } }
      s.tree.dirty = true; return s;
    };
    const detach = (s) => { if (s.p) { s.p.kids.splice(s.p.kids.indexOf(s), 1); s.p.tree.sized = true; } else trees = trees.filter((t) => t.root !== s); };
    const born = (s) => { const a = { s, st: 'queue', t: 0, front: 1, base: 0, from: 0, dis: 0, grow: 0, flash: 0, spin: (s.sd * 7) % 60, sd: s.sd, hl: 0, askE: 0, lum: 1, hub: !!s.hub, kids: [], r: 0, name: s.id }; for (const k of KEYS) a[k] = 0; A.push(a); return a; };
    const measure = (t) => { const S = t.S = []; const walk = (s, d) => { s.d = d; S.push(s); s.sub = 1; s.lv = 0; s.low = d; for (const k of s.kids) { walk(k, d + 1); if (!k.fork) s.sub += k.sub; s.lv += k.lv; s.low = Math.max(s.low, k.low); } s.lv = s.lv || 1; }; walk(t.root, 0);
      for (const s of S) { s.r = (17 + 9 * Math.pow(s.sub, .44)) * s.j * (s.d ? 1 : lerp(1, 1.4, smooth(3, 16, s.sub))); s.len = s.p ? s.r + s.p.r + 50 * s.g + (s.sub > 6 ? 26 : 0) + (s.fork ? 54 : 0) : 0; s.a.kids = s.kids.map((k) => k.a); s.a.parent = s.p ? s.p.a : null; s.a.depth = s.d; s.a.root = t.root.a; } };
    // A link leaves the agent in the direction the previous one arrived, so a long branch reads as one line. Returns the curve's control point
    const curve = (px, py, x, y, gx, gy) => { const dx = x - px, dy = y - py, d = Math.hypot(dx, dy) || 1, g = Math.hypot(gx, gy); let ux = dx / d, uy = dy / d; if (g && (gx * dx + gy * dy) / g >= .1 * d) { ux = gx / g; uy = gy / g; } return [px + lerp(dx / d, ux, .8) * d * .5, py + lerp(dy / d, uy, .8) * d * .5]; };
    // A link pushes other agents off its path: otherwise a long one, to a fork above all, runs through a neighbor. O is sorted by x
    const clear = (O, s, k) => {
      const p = s.p, o = p.p, [qx, qy] = curve(p.x, p.y, s.x, s.y, o ? p.x - o.x : 0, o ? p.y - o.y : 0), gap = 20, far = O.big + gap, x0 = Math.min(p.x, s.x, qx) - far, x1 = Math.max(p.x, s.x, qx) + far, y0 = Math.min(p.y, s.y, qy) - far, y1 = Math.max(p.y, s.y, qy) + far;
      let lo = 0, hi = O.length; while (lo < hi) { const m = lo + hi >> 1; if (O[m].x < x0) lo = m + 1; else hi = m; }
      for (; lo < O.length && O[lo].x <= x1; lo++) {
        const b = O[lo]; if (b === s || b === p || b.y < y0 || b.y > y1) continue; let best = 1e9, bx = 0, by = 0, bt = 0;
        for (let i = 1; i < 10; i++) { const t = i / 10, u = 1 - t, dx = b.x - (u * u * p.x + 2 * u * t * qx + t * t * s.x), dy = b.y - (u * u * p.y + 2 * u * t * qy + t * t * s.y), d = dx * dx + dy * dy; if (d < best) { best = d; bx = dx; by = dy; bt = t; } }
        const d = Math.sqrt(best) || 1, m = b.r + gap; if (d >= m) continue; const f = (m - d) / d * k, e = bt * s.w + (1 - bt) * p.w, w = e / (e + b.w);
        b.x += bx * f * w; b.y += by * f * w; s.x -= bx * f * (1 - w) * bt; s.y -= by * f * (1 - w) * bt; p.x -= bx * f * (1 - w) * (1 - bt); p.y -= by * f * (1 - w) * (1 - bt);
      }
    };
    // New tree: radial layout with no crossings, then springs. In the old one, newcomers land in the widest gap, the rest barely shift
    const settle = (t) => {
      measure(t); const S = t.S, all = t.fresh, rnd = mk(hash(t.root.id));
      if (all) {
        const big = t.root.kids.reduce((q, k) => Math.max(q, k.lv), 0) / t.root.lv, R = Math.max(130, t.root.lv * 86 / (big > .55 ? 2.6 : 5) / Math.max(1, t.root.low)), put = (s, a, w) => {
          s.x = Math.cos(a) * R * s.d; s.y = Math.sin(a) * R * s.d; const K = s.kids.slice().sort((p, q) => q.lv - p.lv), l = []; K.forEach((k, i) => (i % 2 ? l.push(k) : l.unshift(k)));
          const W = s.d ? Math.min(w, 2.7) : TAU; let q = a - W / 2; for (const k of l) { const v = W * k.lv / s.lv; put(k, q + v / 2 + (rnd() - .5) * v * .25, v); q += v; } };
        put(t.root, rnd() * TAU, TAU);
      } else for (const s of S) if (s.fresh && s.p) {
        const p = s.p, T = [p.p, ...p.kids].filter((o) => o && o !== s && !o.fresh).map((o) => Math.atan2(o.y - p.y, o.x - p.x)).sort((a, b) => a - b); let an = rnd() * TAU, g = -1; T.forEach((a, i) => { const n = i + 1 < T.length ? T[i + 1] : T[0] + TAU; if (n - a > g) { g = n - a; an = a + (n - a) / 2; } });
        s.x = p.x + Math.cos(an) * s.len; s.y = p.y + Math.sin(an) * s.len; s.fresh = 2;
      }
      for (const s of S) s.w = s.sub * (s.fresh && !all ? .15 : 1);
      const pull = (a, b, want, k, only) => { const dx = b.x - a.x, dy = b.y - a.y, d = Math.hypot(dx, dy) || 1; if (only && d >= want) return; const f = (d - want) / d * k, w = b.w / (a.w + b.w); a.x += dx * f * w; a.y += dy * f * w; b.x -= dx * f * (1 - w); b.y -= dy * f * (1 - w); };
      const big = S.reduce((q, s) => Math.max(q, s.r), 0), T = (all ? 200 : 90) * (S.length > 400 ? .7 : 1); for (let i = 0; i < T; i++) {
        for (const s of S) if (s.p) { pull(s.p, s, s.len, .3); if (s.p.p) pull(s.p.p, s, (s.len + s.p.len) * .93, .34, true); }
        const O = S.slice().sort((a, b) => a.x - b.x); if (S.length < 300 || i > T * .3 && (i & 1 || i > T - 8)) { O.big = big; for (const s of S) if (s.p) clear(O, s, .6); O.sort((a, b) => a.x - b.x); }
        for (let n = 0; n < O.length; n++) { const a = O[n]; for (let j = n + 1; j < O.length; j++) { const b = O[j], dx = b.x - a.x; if (dx > 330) break; const m = a.r + b.r + 40, dy = b.y - a.y; if (dx > m || dy > m || dy < -m || dx * dx + dy * dy >= m * m || b.p === a || a.p === b) continue; pull(a, b, m, .5, true); } }
      }
      for (const s of S) s.fresh = false;
      // The tree's center shifts together with its position, so nothing jumps on screen
      const c = S.reduce((q, s) => [q[0] + s.x / S.length, q[1] + s.y / S.length], [0, 0]); let R = 0; for (const s of S) { s.x -= c[0]; s.y -= c[1]; R = Math.max(R, Math.hypot(s.x, s.y) + s.r); } if (!all) { t.x += c[0]; t.y += c[1]; }
      t.R = R + 40; const g = Math.max(64, R / 9), m = new Map(); for (const s of S) { const X = Math.round(s.x / g), Y = Math.round(s.y / g); m.set(X + '_' + Y, [X * g, Y * g]); if (s.p) for (const t of [.33, .67]) { const X = Math.round(lerp(s.p.x, s.x, t) / g), Y = Math.round(lerp(s.p.y, s.y, t) / g); m.set(X + '_' + Y, [X * g, Y * g]); } } t.C = [...m.values()]; t.g = g * .6 + 34;
    };
    const overlap = (u, v) => {
      const X = v.x - u.x, Y = v.y - u.y, r = u.R + v.R; if (X * X + Y * Y > r * r) return null; const m = u.g + v.g; let best = 0, bx = 0, by = 0;
      for (const p of u.C) { const ox = X - p[0], oy = Y - p[1], far = v.R + m; if (ox * ox + oy * oy > far * far) continue; for (const q of v.C) { const dx = ox + q[0], dy = oy + q[1]; if (dx > m || dx < -m || dy > m || dy < -m) continue; const d = Math.sqrt(dx * dx + dy * dy) || 1; if (m - d > best) { best = m - d; bx += dx / d * best; by += dy / d * best; } } }
      return best ? [best, bx || X || 1, by || Y, X, Y] : null;
    };
    const bounds = (list) => { let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9; for (const s of list || trees.flatMap((t) => t.S)) { const x = s.x + s.tree.x, y = s.y + s.tree.y, e = s.r + 34; x0 = Math.min(x0, x - e); x1 = Math.max(x1, x + e); y0 = Math.min(y0, y - e); y1 = Math.max(y1, y + e); } return x1 < x0 ? [-300, -200, 300, 200] : [x0, y0, x1, y1]; };
    // Trees move apart as whole shapes. On first show, a dense layout that fits the screen; then new ones take up free space
    const pack = () => {
      const fresh = trees.filter((t) => t.fresh), all = fresh.length === trees.length; let asp = 2;
      if (all) { trees.sort((a, b) => b.S.length - a.S.length); let area = 0; trees.forEach((t, i) => { const d = Math.sqrt(area / Math.PI) * 1.1, q = i * 2.39996 + .6; t.x = Math.cos(q) * d * 1.3; t.y = Math.sin(q) * d * .8; area += t.R * t.R * 3; }); }
      else for (const t of fresh) { const others = trees.filter((o) => o !== t && !o.fresh), b = bounds(others.flatMap((o) => o.S)), [cx, cy] = t.at || [(b[0] + b[2]) / 2, (b[1] + b[3]) / 2]; for (let i = 0; i < 4000; i++) { const d = 34 * Math.sqrt(i), q = i * 2.39996; t.x = cx + Math.cos(q) * d * G.W / G.H; t.y = cy + Math.sin(q) * d; if (!others.some((o) => overlap(t, o))) break; } t.fresh = false; }
      for (let i = all ? 0 : 230; i < 520; i++) {
        let hit = 0; const g = i < 230 ? .014 : 0; if (g) for (const t of trees) { t.x -= t.x * g; t.y -= t.y * g * asp; }
        for (let a = 0; a < trees.length; a++) for (let b = a + 1; b < trees.length; b++) { const u = trees[a], v = trees[b], o = overlap(u, v); if (!o) continue; hit++; const w = v.S.length / (u.S.length + v.S.length); let [f, bx, by] = o; if (i > 270) { bx = o[3] || 1; by = o[4]; } const d = Math.hypot(bx, by) || 1; f *= .7 / d; u.x -= bx * f * w; u.y -= by * f * w; v.x += bx * f * (1 - w); v.y += by * f * (1 - w); }
        if (g && i % 12 === 11) { const b = bounds(); asp = clamp(asp * Math.pow(G.W / G.H / ((b[2] - b[0]) / (b[3] - b[1])), .6), .2, 16); } if (!g && !hit) break;
      }
      for (const t of trees) t.fresh = false;
    };
    const goal = () => { const b = bounds(), pad = 1.12; return { x: (b[0] + b[2]) / 2, y: (b[1] + b[3]) / 2, z: clamp(Math.min(G.W / ((b[2] - b[0]) * pad), G.H / ((b[3] - b[1]) * pad)), .03, 1.8) }; };
    const relay = () => {
      for (const t of trees) if (t.dirty) settle(t); else if (t.sized) measure(t); for (const t of trees) t.dirty = t.sized = false; if (!trees.length) { G.aim = goal(); return; }
      pack(); G.aim = goal(); G.lamps = []; const all = trees.flatMap((t) => t.S).sort((p, q) => q.sub - p.sub); for (const s of all) { const X = s.x + s.tree.x, Y = s.y + s.tree.y; if (G.lamps.length < 40 && !G.lamps.some((o) => Math.hypot(o.x + o.tree.x - X, o.y + o.tree.y - Y) < 240)) G.lamps.push(s); }
    };

    // ── Agents ──────────────────────────────────────────────────────────
    const send = (a, dir, kind) => { if (!first && a.parent && !a.fork && a.grow >= 1 && pulses.length < G.o.signals) pulses.push({ a, dir, kind, p: 0 }); };
    const set = (a, st) => {
      if (a.st === st) return; const was = a.st;
      if ((st === 'think' || st === 'tool') && a.heat < .3) { a.base = a.heat; a.front = 0; a.from = a.parent && a.x !== undefined ? Math.atan2(a.parent.y - a.y, a.parent.x - a.x) : -1.57; if (was === 'done' || was === 'dark') { a.flash = 1; send(a, 1, 'wake'); } }
      a.st = st; a.t = 0; if (st === 'ask') send(a, -1, 'ask'); else if (st === 'done') send(a, -1, 'result'); else if (st === 'tool') send(a, -1, 'msg');
    };
    const sync = (list) => {
      const want = new Set(), hubs = new Map(); let shape = false; const had = slots.size, grow = (id, p, hub) => { const n = slots.get(id); if (!n || n.p !== p) shape = true; want.add(id); return slot(id, p, hub); };
      for (const g of list) {
        // Agents of one project grow from a shared root
        const fork = !g.parent && g.fork && slots.get(g.fork); let p = g.parent ? slots.get(g.parent) : fork || null; if (!p && g.project && opt.projects !== false) { const id = 'project:' + g.project; p = grow(id, null, true); p.a.name = g.project; if (!hubs.has(id)) hubs.set(id, []); hubs.get(id).push(g); }
        const s = grow(g.id, p), a = s.a; if (s.fork !== !!fork) { s.fork = a.fork = !!fork; shape = true; } a.agent = g; a.name = g.name; if (a.st === 'gone') { a.dis = 0; a.st = 'dark'; }
        const old = g.state === 'done' && g.endedAt && Date.now() / 1000 - g.endedAt > G.o.fade; set(a, old ? 'dark' : NAME[g.state] || 'think');
      }
      for (const [id] of hubs) { const a = slots.get(id).a, on = list.some((g) => 'project:' + g.project === id && !g.parent && g.state !== 'done'); if (a.st === 'gone') a.dis = 0; set(a, on ? 'wait' : 'dark'); }
      for (const [id, s] of slots) if (!want.has(id) && s.a.st !== 'gone') { s.a.st = 'gone'; s.a.dis = .001; s.a.t = 0; if (hover === s.a) hover = null; }
      if (shape || slots.size !== had) relay(); else if (!G.aim) G.aim = goal();
      if (first && ready && list.length) { first = false; for (const a of A) { const T = LOOK[a.st]; for (const k of KEYS) a[k] = T[k] || 0; a.grow = 1; } Object.assign(cam, G.aim); for (const a of A) home(a, 1); }
    };
    const home = (a, k) => { const s = a.s, X = s.x + s.tree.x, Y = s.y + s.tree.y; if (a.wx === undefined) { a.wx = X; a.wy = Y; a.r = s.r; } a.wx += (X - a.wx) * k; a.wy += (Y - a.wy) * k; a.r += (s.r - a.r) * k; };

    const step = (dt) => {
      G.t += dt; G.o.fade = vigil.fadeSeconds; const calm = smooth(.1, .6, cam.z), rate = Math.min(1, dt * lerp(2.4, 1, smooth(20, 500, A.length))), time = Date.now() / 1000, dead = []; G.flow = (G.flow || 0) + dt * calm;
      for (const a of A) {
        a.t = a.st === 'done' && a.agent && a.agent.endedAt ? Math.max(0, time - a.agent.endedAt) : a.t + dt; if (a.st === 'done' && a.t > G.o.fade) { a.st = 'dark'; a.t = 0; }
        a.grow = Math.min(1, a.grow + dt / 1.8); a.front = Math.min(1, a.front + dt / 1.3); a.flash = Math.max(0, a.flash - dt * 1.3); const T = LOOK[a.st], p = clamp(a.t / G.o.fade);
        for (const k of KEYS) { let v = T[k] || 0; if (a.st === 'done') v = k === 'heat' ? .07 + .75 * Math.pow(1 - p, 1.7) : k === 'done' ? 1 - p * .6 : 0; if (k === 'heat' && a.act > .1 && a.rs > 14) v *= .94 + .06 * noise(G.t * 1.3, a.sd); a[k] += (v - a[k]) * rate; }
        a.spin += dt * (.05 + a.heat * .3 + a.act * .75); if (a.st === 'gone') { a.dis = Math.min(1, a.dis + dt / 4.2); if (a.dis >= 1 && !a.s.kids.length) dead.push(a); }
      }
      if (dead.length) { for (const a of dead) { slots.delete(a.s.id); detach(a.s); } A = A.filter((a) => !dead.includes(a)); pulses = pulses.filter((q) => !dead.includes(q.a)); relay(); }
      for (const q of pulses) {
        const a = q.a, d = Math.hypot(a.x - a.parent.x, a.y - a.parent.y) * cam.z; q.p += dt * lerp(80, 170, smooth(30, 160, d)) / Math.max(7, d); if (q.p < 1) continue;
        if (q.dir > 0) a.flash = 1; else if (q.kind === 'result') a.parent.flash = 1; else if (a.parent.parent && !a.parent.fork) { q.a = a.parent; q.p = 0; } else if (q.kind !== 'ask') a.parent.flash = 1;
      }
      pulses = pulses.filter((q) => q.p < 1); const path = new Set(); for (let h = hover; h; h = above(h)) path.add(h);
      for (const a of A) a.askT = 0; for (const a of A) if (a.ask > .02) for (let h = a; h; h = above(h)) h.askT = Math.max(h.askT, a.ask);
      const k = 1 - Math.exp(-dt * 2.6); for (const a of A.slice().sort((p, q) => p.depth - q.depth)) {
        home(a, k); a.askE = a.askT; a.hl += ((path.has(a) ? 1 : 0) - a.hl) * Math.min(1, dt * 7); const g = 1 - Math.pow(1 - a.grow, 3), up = a.parent, X = a.wx + calm * 7 * Math.sin(G.t * .31 + a.wy * .004), Y = a.wy + calm * 7 * Math.cos(G.t * .27 + a.wx * .004);
        a.x = up && g < 1 ? lerp(up.x, X, g) : X; a.y = up && g < 1 ? lerp(up.y, Y, g) : Y;
      }
      // Zoom held by hand lasts half a minute, then the camera returns to the overall view
      if (view && performance.now() - input > 30000) view = null; const g = view || G.aim, c = 1 - Math.exp(-dt * (view ? 14 : 2.4)); if (g) { cam.x += (g.x - cam.x) * c; cam.y += (g.y - cam.y) * c; cam.z *= Math.pow(g.z / cam.z, c); }
      const hr = hover && hover.root; for (const t of trees) { const r = t.root.a; r.lum += ((hr && hr !== r && A.length > 30 ? .5 : 1) - r.lum) * Math.min(1, dt * 5); }
      for (const b of bits) { b.l += dt / b.d; b.x += b.vx * dt; b.y += b.vy * dt; } bits = bits.filter((b) => b.l < 1);
    };

    const bend = (a) => { const p = a.parent, o = p && p.parent; if (p) [a.qx, a.qy] = curve(p.sx, p.sy, a.sx, a.sy, o ? p.sx - o.sx : 0, o ? p.sy - o.sy : 0); };
    const place = () => {
      const z = cam.z, k = lerp(.66, 1, smooth(.12, .72, z)); G.near = smooth(.34, .56, z);
      for (const a of A) {
        a.sx = (a.x - cam.x) * z + G.W / 2; a.sy = (a.y - cam.y) * z + G.H / 2; let r = Math.max(a.parent || a.s.sub < 12 ? 1.45 : 5.5, a.r * z * k);
        r = Math.max(r, lerp(r, Math.max(r * 1.15, 4.8), a.ask), lerp(r, Math.max(r, 3.4), a.err)); a.rs = r * smooth(0, .7, a.grow);
        if (a.st === 'gone' && a.rs > 13 && a.dis > .05 && a.dis < .85 && bits.length < 160 && Math.random() < .5) { const q = Math.random() * TAU; bits.push({ x: a.sx + Math.cos(q) * a.rs * .9, y: a.sy + Math.sin(q) * a.rs * .9, vx: Math.cos(q) * 14, vy: Math.sin(q) * 14, l: 0, d: 1.2 + Math.random(), w: 1.3 }); }
      }
      for (const a of A) bend(a);
    };
    const draw = () => { place(); ctx.setTransform(G.dpr, 0, 0, G.dpr, 0, 0); ctx.globalAlpha = 1; paint.draw(ctx, G, { A, pulses, bits, sheet: false }); ctx.globalAlpha = 1; };
    const fit = () => { const w = el.clientWidth, h = el.clientHeight; if (!w || !h) return; G.W = w; G.H = h; G.dpr = Math.min(window.devicePixelRatio || 1, opt.dpr || 1.5) * G.q; el.width = Math.round(w * G.dpr); el.height = Math.round(h * G.dpr); paint.resize(G); if (!ready) { ready = true; vigil.start(visual); } else { G.aim = goal(); draw(); } };

    // ── Frames and mouse ────────────────────────────────────────────────
    // Wallpaper hangs for hours, so the normal rate is 30 fps, and 60 only while a person moves the mouse
    let last = 0, lag = 0; const calmly = window.matchMedia('(prefers-reduced-motion: reduce)'), loop = (now) => {
      requestAnimationFrame(loop); if (!ready || now - last < (calmly.matches ? 480 : performance.now() - input < 3000 ? 14 : 30)) return; const gap = now - last, dt = Math.min(calmly.matches ? .5 : .06, gap / 1000), t = performance.now(); last = now; step(dt); draw();
      lag = Math.max(0, lag + (performance.now() - t > 26 ? 1 : -.5)); if (lag > 30 && G.q > .5) { G.q *= .8; lag = 0; fit(); }
    };
    const zoom = (f, x, y) => { const g = view || { x: cam.x, y: cam.y, z: cam.z }, z = clamp(g.z * f, G.aim.z * .8, 2.2), wx = (x - G.W / 2) / g.z + g.x, wy = (y - G.H / 2) / g.z + g.y; view = z <= G.aim.z * 1.02 ? null : { z, x: wx - (x - G.W / 2) / z, y: wy - (y - G.H / 2) / z }; input = performance.now(); };
    let drag = null, pinch = 1; addEventListener('wheel', (e) => { e.preventDefault(); if (e.ctrlKey || Math.abs(e.deltaY) >= Math.abs(e.deltaX)) zoom(Math.exp(-e.deltaY * (e.ctrlKey ? .012 : .004)), e.clientX, e.clientY); }, { passive: false });
    addEventListener('gesturestart', (e) => { e.preventDefault(); pinch = 1; }); addEventListener('gesturechange', (e) => { e.preventDefault(); zoom(e.scale / pinch, e.clientX, e.clientY); pinch = e.scale; });
    addEventListener('pointerdown', (e) => { drag = { x: e.clientX, y: e.clientY }; }); addEventListener('pointerup', () => { drag = null; });
    addEventListener('pointermove', (e) => { input = performance.now(); if (drag && view) { view = { ...view, x: view.x - (e.clientX - drag.x) / view.z, y: view.y - (e.clientY - drag.y) / view.z }; drag = { x: e.clientX, y: e.clientY }; } });
    const visual = {
      agents: sync,
      hit(x, y) {
        let r = null, d = 14; for (const a of A) { if (a.st === 'gone') continue; const q = Math.hypot(a.sx - x, a.sy - y) - a.rs; if (q < d) { d = q; r = a; } }
        if (!r) { hover = null; return null; } hover = r; const at = { x: r.sx, y: r.sy, r: r.rs }; if (!r.hub) return { id: r.agent.id, ...at };
        const all = under(r.s).slice(1), n = all.length, w = all.filter((s) => live(s.a)).length; return { title: r.name, note: vigil.t('Agents: {0} · working: {1}', n, w), ...at };
      },
      hover(id) { if (!id && hover && !hover.hub) hover = null; },
    };
    document.addEventListener('pointerleave', () => { hover = null; });
    new ResizeObserver(fit).observe(el); requestAnimationFrame(loop);
    return { G, step, draw, get scene() { return A; }, get trees() { return trees; }, advance(s) { for (let i = 0; i < s * 30; i++) step(1 / 30); draw(); } };
  };

  vigil.graph = graph; vigil.lib = lib; vigil.gl = glkit;
})();
