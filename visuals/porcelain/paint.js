(() => {
  // 'Porcelain': daylight, plaster, glaze. Nothing glows: an agent's life is material, height and shadow
  const painter = ({ L, gl: glkit }) => {
    const { lerp, clamp, smooth } = L, lerp3 = (a, b, t) => a.map((v, i) => lerp(v, b[i], t)), K = glkit(); if (!K) return { resize() {}, draw(c, G) { c.fillStyle = '#d9dbd7'; c.fillRect(0, 0, G.W, G.H); } };
    const { gl } = K, SUN = 'const vec3 S=vec3(-.46,-.56,.69);const vec2 D=vec2(.63,.77);vec3 g(vec3 c){return pow(max(c,0.),vec3(1./2.2));}\n';
    const VS = (n, body) => Array.from({ length: n }, (_, i) => `layout(location=${i}) in vec4 a${i};`).join('') + 'uniform vec2 res;vec4 at(vec2 p){return vec4(p.x/res.x*2.-1.,1.-p.y/res.y*2.,0.,1.);}\n' + body, CORNER = 'vec2 s=vec2(gl_VertexID&1,gl_VertexID>>1)*2.-1.;';
    const pGround = K.prog(null, SUN + `in vec2 uv;out vec4 o;uniform vec2 res;float H(vec2 p){return fbm2(p*.012)*5.+fbm2(p*.11+9.)*.55+n2(p*.9)*.10;}
void main(){vec2 p=vec2(uv.x,1.-uv.y)*res;float h=H(p);vec3 n=normalize(vec3(h-H(p+vec2(1,0)),h-H(p+vec2(0,1)),1.6));vec2 q=p/res;float l=dot(n,S)/S.z;vec3 c=vec3(.70,.715,.685)*mix(.62,1.,clamp(l,0.,1.5));c*=1.13-.30*dot(q,vec2(.45,.55));c*=mix(vec3(1.02,1.,.97),vec3(.95,.985,1.02),q.x*.4+q.y*.6);o=vec4(g(c)+(h12(gl_FragCoord.xy)-.5)*.012,1);}`);
    const pWall = K.prog(null, 'in vec2 uv;out vec4 o;uniform sampler2D src;void main(){o=vec4(texture(src,uv).rgb,1);}'); let wall = null;
    const TUBE = `out float v;flat out float W;out vec2 nn;out vec4 C;uniform float px,sh;void main(){float e=float(gl_VertexID>>1)/12.,s=float(gl_VertexID&1)*2.-1.,u=1.-e;vec2 p=u*u*a0.xy+2.*u*e*a1.xy+e*e*a0.zw,d=mix(a1.xy-a0.xy,a0.zw-a1.xy,e);vec2 n=vec2(-d.y,d.x)/max(length(d),.001);float w=mix(a1.z,a1.w,e),h=w+(sh>.5?w*1.4+2.:px*1.5);v=s*h;W=w;nn=n;C=a2;gl_Position=at(p+n*s*h+(sh>.5?vec2(.63,.77)*w*1.5:vec2(0)));}`;
    const pTubeSh = K.prog(VS(3, TUBE), SUN + `in float v;flat in float W;in vec2 nn;in vec4 C;out vec4 o;void main(){float s=1.-smoothstep(W*.2,W*2.1+1.6,abs(v));o=vec4(mix(vec3(1),vec3(.60,.65,.70),s*.75*C.a),1);}`);
    const pTube = K.prog(VS(3, TUBE), SUN + `in float v;flat in float W;in vec2 nn;in vec4 C;uniform float px;out vec4 o;void main(){float q=clamp(v/W,-1.,1.),a=(1.-smoothstep(W-px*.7,W+px*.7,abs(v)));vec3 N=vec3(nn*q,sqrt(1.-q*q));float d=max(0.,dot(N,S)*.8+.2);vec3 c=C.rgb*(.34+.3*N.z+.75*d)+pow(max(0.,dot(N,normalize(S+vec3(0,0,1)))),40.)*.22;o=vec4(g(c),1.)*a*C.a;}`);
    // Relief in the plaster itself: groove, dent, imprint. Multiplier around the neutral half
    const pGroove = K.prog(VS(3, TUBE), SUN + `in float v;flat in float W;in vec2 nn;in vec4 C;out vec4 o;void main(){float q=v/(W*1.3+.6),k=dot(nn,S.xy)*q*exp(-q*q*1.6);o=vec4(vec3(.5*(1.+k*.75*C.a-.07*C.a*exp(-q*q))),1);}`);
    const pRelief = K.prog(VS(2, `out vec2 u;flat out vec4 A,B;void main(){${CORNER}u=s*1.9;A=a0;B=a1;gl_Position=at(a0.xy+u*a0.z);}`), SUN + `in vec2 u;flat in vec4 A,B;uniform float px;out vec4 o;void main(){float r=length(u),e=px*1.5/A.z;float k=dot(u,S.xy);float dome=(1.-smoothstep(1.-e,1.+e,r));float f=1.;
 if(A.w>0.){f+=dome*(k*.36*smoothstep(0.,.9,r)+.035);float sh=(1.-smoothstep(.7,1.35,length(u-D*.24)))*(1.-dome);f-=sh*.20;f-=.10*exp(-pow((r-1.)/.09,2.));}
 else{float q=r/.92;float in_=1.-smoothstep(1.-e,1.+e,q);f+=in_*(-k*.62*smoothstep(.1,1.,q)-.13);f-=in_*.24*smoothstep(.45,1.1,length(u/.92+D*-.0-S.xy*-.62));f+=.10*exp(-pow((r-1.03)/.07,2.))*smoothstep(-.4,.8,-k);}
 o=vec4(vec3(1.,.995,.985)*.5*mix(1.,f,B.x),1);}`);
    // A flat imprint doesn't hide what's underneath, so first we put clean plaster in its place
    const pPatch = K.prog(VS(2, `out vec2 u;flat out vec4 A,B;void main(){${CORNER}u=s*1.1;A=a0;B=a1;gl_Position=at(a0.xy+u*a0.z);}`), 'in vec2 u;flat in vec4 A,B;uniform float px;uniform sampler2D src;out vec4 o;void main(){float e=px*1.2/A.z,a=(1.-smoothstep(1.-e,1.+e,length(u)))*B.x;o=vec4(texelFetch(src,ivec2(gl_FragCoord.xy),0).rgb,1.)*a;}');
    const pShade = K.prog(VS(2, `out vec2 u;flat out vec4 A,B;void main(){${CORNER}u=s*3.1;A=a0;B=a1;gl_Position=at(a0.xy+u*a0.z);}`), SUN + `in vec2 u;flat in vec4 A,B;out vec4 o;void main(){float h=B.x;vec2 p=u-D*.95*h;float al=dot(p,D),pe=dot(p,vec2(-D.y,D.x));float r=length(vec2(al/(1.+.42*h),pe));float far=smoothstep(-.4,1.6,dot(u,D));float s=(1.-smoothstep(.98-.34*mix(.35,1.,far),1.02+.46*mix(.25,1.,far),r))*.74;
 s=max(s,exp(-pow(max(length(u)-.92,0.)/.26,1.3))*.52);if(B.y>.0){float q=length(u-D*.16);s=max(s,min(1.,B.y)*.55*(1.-smoothstep(.10,.30,abs(q-B.w))));}o=vec4(mix(vec3(1),vec3(.50,.565,.63),s*B.z),1);}`);
    // Sphere. A: position, radius, how far it has come out of the plaster. B and C: old and new glaze. D: pattern of old and new, how far it has flowed, how it flows.
    // E: opening into a bowl, crack, ring, gold seam. F: grain, visibility, settling
    const pBall = K.prog(VS(6, `out vec2 u;flat out vec4 A,B,C,D,E,F;void main(){${CORNER}u=s*2.05;A=a0;B=a1;C=a2;D=a3;E=a4;F=a5;gl_Position=at(a0.xy+u*a0.z);}`), SUN.replace('const vec2 D=', 'const vec2 SH=') + `in vec2 u;flat in vec4 A,B,C,D,E,F;uniform float px;out vec4 o;
vec3 lit(vec3 N,vec3 b,float gz,float sd){float d=max(0.,(dot(N,S)+.18)/1.18);vec3 c=b*(vec3(.30,.325,.35)*(.45+.55*N.z)+vec3(.86,.84,.79)*d*d*(1.6-.6*d)+vec3(.20,.195,.18)*pow(1.-N.z,2.)*max(0.,.6-dot(N,S)));
 vec3 R=2.*N.z*N-vec3(0,0,1);vec2 w=(R.xy/(R.z+1.35)-vec2(-.36,-.44));w=mat2(.92,-.39,.39,.92)*w;float q=dot(w*vec2(5.6,7.4),w*vec2(5.6,7.4)),win=exp(-q*.75)*.40+exp(-q*3.6)*.75;float fr=pow(1.-N.z,4.);
 c+=gz*(win*vec3(.88,.89,.88)*.62+fr*vec3(.62,.66,.68)*.42+pow(max(0.,dot(N,normalize(S+vec3(0,0,1)))),22.)*.10);c+=(1.-gz)*pow(max(0.,dot(N,normalize(S+vec3(0,0,1)))),7.)*.045;return c;}
vec3 skin(float ty,vec3 b,float gz,vec3 N,vec3 M,float sd){vec3 p=M*2.4+sd;
 if(ty>.5&&ty<1.5){b*=.93+.14*n3(p*9.);N=normalize(N+(vec3(n3(p*22.),n3(p*22.+5.),n3(p*22.+9.))-.5)*.10);}
 else if(ty>1.5){float f=n3(p*1.3+n3(p*3.)*1.6);b=mix(b*.62,b*1.55+vec3(.015,.03,.03),smoothstep(.25,.85,f*.65+M.z*.35));b=mix(b,vec3(.60,.62,.55),smoothstep(.80,.88,n3(p*11.))*.35);}
 return lit(N,b,gz,sd);}
void main(){float R=A.z,cap=A.w,sd=F.x,fl=F.z,e=px*.9/R,bw=E.x,cr=E.y,rg=E.z,au=E.w,r0=length(u);vec3 c=vec3(0);
 // Crack: first a hairline runs, then the halves part
 float gap=9.,sg=1.,sp=0.,run=0.,py=0.;vec2 v=u,cd=vec2(0);
 if(cr>0.||au>0.){float an=sd*5.+.5;mat2 M=mat2(cos(an),-sin(an),sin(an),cos(an));vec2 p=M*u;float z=.17*(abs(fract(p.y*1.35+sd)-.5)*4.-1.)*.7+.05*(n2(vec2(p.y*9.,sd))-.5);sg=sign(p.x-z);gap=abs(p.x-z);py=p.y;sp=smoothstep(.36,1.,cr);sp=1.-(1.-sp)*(1.-sp);run=smoothstep(0.,.36,cr);v=(p-vec2(sg*.17,sg*.05)*sp)*M;cd=vec2(sg,0)*M;}
 float r=length(v),a=1.-smoothstep(cap-e,cap+e,r);if(sp>0.)a*=smoothstep(.15*sp-e,.15*sp+e,gap);
 float rr=mix(.78,1.62,rg),wd=.125*smoothstep(0.,.55,rg),ra=rg>.02?1.-smoothstep(wd-e,wd+e,abs(r0-rr)):0.;if(a+ra<.003)discard;
 if(a>0.){vec2 q=v*min(1.,.999/max(r,1e-3));vec3 M=vec3(q,sqrt(max(0.,1.-dot(q,q)))),N=M;float t=.80*bw;
  if(bw>.003&&r>t){float k=(r-(1.+t)*.5)/((1.-t)*.5);N=normalize(mix(N,vec3(v/max(r,.01)*k*.96,sqrt(max(0.,1.-k*k*.92))),smoothstep(0.,.5,bw)));}
  N=normalize(mix(N,vec3(0,0,1),fl*.92));float even=fl*.75;
  // Glaze rolls on as a bead: top to bottom, as a drop from a highlight or out of a crack
  float m=D.z,s=9.;if(m<1.){float co,am=sin(m*3.14159);
   if(D.w<.5){float d=n2(vec2(v.x*3.1+sd*7.,sd));co=v.y-am*(.62*d*d+.10*n2(vec2(v.x*9.,sd+3.)))+.20;}
   else if(D.w<1.5)co=distance(M,normalize(vec3(-.38,-.46,.80)))*1.12-1.+.12*n2(v*4.+sd);
   else co=gap*1.55-1.+.25*n2(v*5.+sd);
   s=mix(-1.22,1.42,m)-co;vec2 gd=vec2(dFdx(s),-dFdy(s));gd/=max(length(gd),1e-5);float lip=smoothstep(.20,.04,s)*smoothstep(-e,.03,s);N=normalize(N-vec3(gd,0)*lip*.75*step(0.,s));}
  float w=e*1.6;if(s>-w)c=skin(D.y,C.rgb,C.a,N,M,sd);
  if(s<w){vec3 k=skin(D.x,B.rgb,B.a,N,M,sd)*(1.-.42*exp(-s*s/.012));c=mix(k,c,smoothstep(-w,w,s));}
  if(bw>.003&&r<t+e){vec2 w2=v/t;float d=length(w2);vec3 Q=normalize(vec3(-w2*.95,sqrt(max(.05,1.05-d*d))));float hid=smoothstep(.55,1.12,length(w2-SH*.62));vec3 ci=lit(Q,vec3(.16,.27,.28)*(.85+.3*n2(w2*5.+sd)),.55,sd)*mix(1.,.40,hid)*mix(.62,1.,smoothstep(1.02,.55,d)*.35+.65);c=mix(ci,c,smoothstep(t-e,t+e,r));}
  if(cr>0.||au>0.){if(sp>0.){float cut=1.-smoothstep(.15*sp,.27*sp,gap);c=mix(c,sg>0.?vec3(.62,.42,.34):vec3(.20,.07,.06),cut*.85*smoothstep(0.,.3,sp));}
   float hw=max(.022,px*.55/R),go=min(1.,au),ln=(1.-smoothstep(hw,hw+e*1.5,gap))*(1.-sp)*(au>0.?go:1.-smoothstep(-1.15+2.4*run-.12,-1.15+2.4*run,py));
   if(au>0.){float gw=max(.040,px*.8/R);ln=(1.-smoothstep(gw,gw+e*1.5,gap))*(1.-sp)*go;c=mix(c,lit(normalize(N+vec3(cd*gap/gw*.7,0)),vec3(.62,.40,.10),1.,sd),ln);}else c=mix(c,vec3(.055,.012,.010),ln);}
  c=mix(c,vec3(.74,.75,.72),even);c*=1.-.34*(1.-cap)*smoothstep(cap-.30,cap,r);}
 // The ask ring comes off the sphere itself and spreads around it
 float al=a+ra*(1.-a);if(ra>0.&&a<1.){float k=clamp((r0-rr)/max(wd,.001),-1.,1.);vec3 M=vec3(u/max(r0,.01)*k,sqrt(max(0.,1.-k*k)));c=(c*a+lit(M,vec3(.72,.125,.028),.7,sd)*ra*(1.-a))/al;}
 o=vec4(g(c),1.)*al*F.y;}`);
    const bTube = K.batch(3, 26), bRelief = K.batch(2), bShade = K.batch(2), bBall = K.batch(6), SLATE = [.075, .115, .125], ASK = [.72, .125, .028];

    // ── Transformations ───────────────────────────────────────────────────
    // Each state's glaze: color, gloss, pattern (1 biscuit, 2 stone); time — seconds to cover the sphere, way — how it flows
    // hub — the project root: not an agent, so its blue is not used by any state; rest — the same root when everyone has finished
    const MAT = {
      clay: { c: [.62, .635, .61], g: .25, k: 0 }, think: { c: [.43, .53, .60], g: 0, k: 1, time: .85, way: 0 }, tool: { c: [.035, .125, .135], g: 1, k: 2, time: .95, way: 0 }, wait: { c: [.80, .80, .775], g: .8, k: 0, time: .8, way: 0 },
      ask: { c: ASK, g: 1, k: 0, time: .6, way: 1 }, hub: { c: [.022, .085, .40], g: 1, k: 0, time: 1, way: 0 }, rest: { c: [.27, .345, .49], g: .45, k: 0, time: 1.3, way: 0 }, err: { c: [.27, .028, .022], g: .7, k: 0, time: .8, way: 2 }, done: { c: [.82, .82, .79], g: .9, k: 0, time: 1.3, way: 0 },
    };
    const ease = (x) => x * x * (3 - 2 * x), flat = (st) => st === 'dark' || st === 'gone', near = (v, to, d) => v < to ? Math.min(to, v + d) : Math.max(to, v - d);
    // Spring with frequency w and damping z: the bowl opens without bounce, the ring and hop bounce
    const spring = (k, n, to, w, z, dt) => { let x = k[n], v = k['v' + n]; if (Math.abs(x - to) < 5e-4 && Math.abs(v) < 5e-3) { k[n] = to; k['v' + n] = 0; return; } for (let i = Math.ceil(dt / .012), h = dt / i; i--;) { v += ((to - x) * w * w - 2 * z * w * v) * h; x += v * h; } k[n] = x; k['v' + n] = v; };
    // What the sphere is covered with now. A finished one gradually loses color and blends into the plaster
    const coat = (m, sink) => sink ? { ...m, c: m.c.map((q, i) => lerp(q, MAT.clay.c[i], sink)), g: lerp(m.g, MAT.clay.g, sink) } : m;
    const morph = (a, fade, dt) => {
      let k = a.clay; const old = a.grow >= 1, wait = a.st === 'wait' && !a.hub, flat = (st) => st === 'gone' || st === 'dark' && !a.hub, of = (st) => !a.hub ? MAT[st] : st === 'dark' ? MAT.rest : st === 'gone' ? null : MAT.hub;
      if (!k) { const st = a.st, m = flat(st) || st === 'queue' ? MAT.clay : of(st); k = a.clay = { st: old ? st : 'queue', from: old ? m : MAT.clay, to: old ? m : MAT.clay, m: 1, way: 0, time: 1, rise: old && st !== 'queue' ? 1 : 0, flat: flat(st) ? 1 : 0, crack: st === 'err' && old ? 1 : 0, gold: 0, jolt: 0, sink: 0, bowl: old && wait ? 1 : 0, vbowl: 0, ring: old && st === 'ask' ? 1 : 0, vring: 0, pop: 1, vpop: 0, h: wait ? .62 : st === 'ask' ? 1.15 : 1 }; }
      if (k.st !== a.st && (k.m >= 1 || flat(a.st))) {
        const was = k.st, st = a.st, m = of(st); k.st = st;
        if (m) { k.from = flat(was) ? MAT.clay : coat(k.to, k.sink); k.to = m; k.sink = 0; k.m = k.from.c === m.c ? 1 : 0; k.way = m.way; k.time = m.time; }
        if (st === 'ask') k.vpop += 3.4; else if (flat(was) && m) k.vpop += 1.7; else if (st === 'done') k.vpop -= 1.1; else if (st === 'err') k.jolt = 1;
        if (was === 'err' && m) k.gold = 1.0001;
      }
      const st = k.st; k.m = Math.min(1, k.m + dt / k.time * (a.st !== st ? 2.6 : 1)); k.sink = st === 'done' ? .7 * clamp(a.t / fade) : flat(st) ? near(k.sink, 1, dt / 1.2) : 0;
      k.rise = near(k.rise, st === 'queue' ? 0 : 1, dt / .9); k.flat = near(k.flat, flat(st) ? 1 : 0, dt / (flat(st) ? 1.6 : .7)); k.crack = near(k.crack, st === 'err' ? 1 : 0, dt / (st === 'err' ? .95 : .6)); if (k.gold && !k.crack) k.gold = Math.max(0, k.gold - dt / 2.4); k.jolt = Math.max(0, k.jolt - dt / .5);
      spring(k, 'bowl', st === 'wait' && !a.hub ? 1 : 0, 6.5, 1, dt); spring(k, 'ring', st === 'ask' ? 1 : 0, st === 'ask' ? 9 : 13, st === 'ask' ? .42 : 1, dt); spring(k, 'pop', 1, 13, .34, dt);
      k.h += ((st === 'wait' && !a.hub ? .62 : st === 'done' ? lerp(1, .3, k.sink / .7) : st === 'dark' && a.hub ? .5 : flat(st) ? .1 : st === 'ask' ? 1.15 : 1) - k.h) * (1 - Math.exp(-dt * 5)); return k;
    };
    let last = 0;
    return {
      // The plaster is still, so it is computed once per screen size
      resize(G) { K.size(Math.round(G.W * G.dpr), Math.round(G.H * G.dpr)); G.px = 1 / G.dpr; if (wall) wall.free(); wall = K.target(K.cv.width, K.cv.height); K.into(wall); gl.disable(gl.BLEND); pGround({ res: [G.W, G.H] }); K.full(); },
      draw(c, G, S) {
        const z = G.cam.z, dt = Math.min(.5, Math.max(0, G.t - last)), tube = [], groove = [], rel = [], shade = [], ball = [], u = { res: [G.W, G.H], px: G.px }; last = G.t;
        for (const a of S.A) morph(a, G.o.fade, dt);
        for (const a of S.A) if (a.parent) {
          const p = a.parent, e = Math.min(p.askE || 0, a.askE || 0), w = (.5 + .34 * Math.pow(a.s.sub, .44)) * lerp(.95, 3.1, smooth(.12, 1, z)) + e * .5, v = (1 - (a.dis || 0)) * smooth(0, .5, a.grow), fade = a.st === 'done' ? 1 - .5 * clamp(a.t / G.o.fade) : 1;
          // Fork — a scatter of beads: the chat is on its own, so there's no solid link
          if (a.fork) { const w = clamp(Math.pow(z, .6) * 4.6, 1.5, 5); for (const [x, y] of L.dots(a, w * 3)) { shade.push(x, y, w, 0, .3 * v, 0, 1, 0); ball.push(x, y, w, 1, .17, .25, .27, .3, .17, .25, .27, .3, 0, 0, 1, 0, 0, 0, 0, 0, 0, v * fade, 0, 0); } continue; }
          // The link ends at the agent's edge: for an ask, at the ring; for a cracked one, up to the crack. Under a whole ball it is simply hidden
          const edge = (o) => { const k = o.clay; return k.ring > .15 ? lerp(.78, 1.62, k.ring) + .10 : k.crack > .3 || k.rise < .97 || k.flat > .4 ? 1 : 0; };
          const cut = (o) => { const r = o.rs * edge(o); if (!r) return [o.sx, o.sy]; const x = a.qx - o.sx, y = a.qy - o.sy, d = Math.hypot(x, y) || 1, k = Math.min(.9, r / d); return [o.sx + x * k, o.sy + y * k]; };
          // A newborn ball is smaller than the link, so the link tapers to it
          const thin = (o, k) => Math.min(w * k, o.rs * .55), body = [...cut(p), ...cut(a), a.qx, a.qy, thin(p, 1.12), thin(a, .86), ...lerp3(SLATE, ASK, smooth(.05, .6, e))], out = ease(a.clay.flat);
          if (out < 1) tube.push(...body, v * fade * (1 - out)); if (out > 0) groove.push(...body, v * out);
        }
        for (const a of S.A.slice().sort((p, q) => q.depth - p.depth)) {
          const k = a.clay, v = 1 - (a.dis || 0), R0 = a.rs * 1.12, R = a.rs * lerp(1.12, 1.05, clamp(k.ring)) * k.pop, x = a.sx + (k.jolt ? Math.sin(k.jolt * 26) * k.jolt * k.jolt * R * .11 : 0), y = a.sy, sd = a.sd % 7;
          if (k.rise < 1 && !k.flat) rel.push(x, y, R0, -1, 1 - ease(clamp(k.rise * 1.6 - .6)), 0, 0, 0); if (k.flat > 0) rel.push(x, y, R0, 1, v * ease(clamp(k.flat * 2.5)), 0, 0, 0);
          // The sphere rises out of its dent: only its top is visible above the plaster
          const up = ease(k.rise), cap = Math.sqrt(1 - (1 - up) * (1 - up)), see = 1 - smooth(.08, .85, k.flat), f = k.from, t = coat(k.to, k.sink); if (cap < .02 || see <= 0) continue;
          shade.push(x, y, R * cap, 0, Math.max(.04, k.h * up * (1 - k.flat * .9)), clamp(k.ring), see * clamp(cap * 1.4), lerp(.78, 1.62, k.ring));
          ball.push(x, y, R, cap, ...f.c, f.g, ...t.c, t.g, f.k, t.k, k.m, k.way, clamp(k.bowl), k.crack, k.ring, Math.min(1, k.gold), sd, see, ease(k.flat), 0);
        }
        K.into(null); gl.disable(gl.BLEND); pWall({ src: wall.t }); K.full(); gl.enable(gl.BLEND);
        gl.blendFunc(gl.DST_COLOR, gl.SRC_COLOR); pGroove({ ...u, sh: 0 }); bTube(groove);
        gl.blendFunc(gl.DST_COLOR, gl.ZERO); pTubeSh({ ...u, sh: 1 }); bTube(tube); K.blend(); pTube({ ...u, sh: 0 }); bTube(tube); pPatch({ ...u, src: wall.t }); bRelief(rel);
        gl.blendFunc(gl.DST_COLOR, gl.SRC_COLOR); pRelief(u); bRelief(rel);
        gl.blendFunc(gl.DST_COLOR, gl.ZERO); pShade(u); bShade(shade); K.blend(); pBall(u); bBall(ball); c.drawImage(K.cv, 0, 0, G.W, G.H);
      },
    };
  };

  vigil.graph(document.querySelector('canvas'), painter, { dpr: 2 });
})();
