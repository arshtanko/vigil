(() => {
  // Drawing. Detail depends only on the on-screen size: dot → bead → glass ball
  const painter = ({ L, gl: glkit }) => {
    const { lerp, clamp, smooth } = L, K = glkit(), mix3 = (a, b, t) => t <= 0 ? a : a.map((v, i) => lerp(v, b[i], t));
    const PAL = {
      // [thinks: light, depth, works: light, depth]
      'Aurora': [[.1, .36, 1], [.2, .15, .95], [.05, .86, .66], [.04, .52, .95]], 'Ice': [[.08, .28, 1], [.12, .14, .8], [.32, .8, 1], [.08, .48, 1]], 'Pearl': [[.3, .44, .82], [.26, .3, .66], [.5, .88, .94], [.3, .6, .84]],
    }, ASK = [1, .4, .035], ASK2 = [1, .24, .02], ERR = [1, .06, .05], ERR2 = [.75, .01, .06], DONE = [.72, .9, 1];
    // Color is state only. Alarm colors switch on fast, so there are no in-between shades
    const HUB = [[.95, .13, .62], [.52, .07, .88]], tint = (a, P) => { if (a.hub) return HUB; /* the project root is not an agent: the same ball, but in a color no state has */ const w = Math.max(smooth(.16, .9, a.act), a.hollow * .42), q = smooth(0, .3, a.ask), e = smooth(0, .3, a.err), d = smooth(0, .8, a.done); return [mix3(mix3(mix3(mix3(P[0], P[2], w), DONE, d * .8), ASK, q), ERR, e), mix3(mix3(mix3(mix3(P[1], P[3], w), DONE, d * .55), ASK2, q), ERR2, e)]; };
    if (!K) return { resize() {}, draw(c, G, S) {
      c.fillStyle = '#07090d'; c.fillRect(0, 0, G.W, G.H); const css = (q) => `rgb(${q.map((v) => Math.round(Math.pow(clamp(v), 1 / 2.2) * 255))})`, P = PAL[G.o.palette] || PAL['Aurora'];
      for (const a of S.A) { const q = css(tint(a, P)[0]); if (a.parent) { c.globalAlpha = .06 + .2 * a.heat; c.strokeStyle = q; c.beginPath(); c.moveTo(a.parent.sx, a.parent.sy); c.lineTo(a.sx, a.sy); c.stroke(); } }
      for (const a of S.A) { c.globalAlpha = (1 - a.dis) * (.15 + .85 * a.heat); c.fillStyle = css(tint(a, P)[0]); c.beginPath(); c.arc(a.sx, a.sy, a.rs, 0, L.TAU); c.fill(); }
    } };
    const { gl } = K, NL = 40, LP = new Float32Array(NL * 4), LC = new Float32Array(NL * 4); let smoke = null;
    const VS = (n, body) => Array.from({ length: n }, (_, i) => `layout(location=${i}) in vec4 a${i};`).join('') + 'uniform vec2 res;vec4 at(vec2 p){return vec4(p.x/res.x*2.-1.,1.-p.y/res.y*2.,0.,1.);}\n' + body, CORNER = 'vec2 s=vec2(gl_VertexID&1,gl_VertexID>>1)*2.-1.;';
    const pSmoke = K.prog(null, `in vec2 uv;out vec4 o;uniform vec2 res;uniform float t;void main(){vec2 w=vec2(uv.x,1.-uv.y)*res/360.+vec2(t*.01,-t*.006);float a=fbm2(w+fbm2(w*1.5-t*.01)*1.5),b=fbm2(w*2.2+a*2.+9.);o=vec4(smoothstep(.22,.85,a*.7+b*.4));}`);
    const pBack = K.prog(null, `in vec2 uv;out vec4 o;uniform vec2 res;uniform vec4 L[${NL}],C[${NL}];uniform int iN;uniform sampler2D smoke;
void main(){vec2 p=vec2(uv.x,1.-uv.y)*res;float sm=texture(smoke,uv).r;vec2 q=uv-vec2(.5,.6);vec3 c=mix(vec3(.0021,.0029,.0046),vec3(.0052,.0072,.011),exp(-dot(q,q)*3.2))*(.5+.8*sm);
 for(int i=0;i<iN;i++){vec4 l=L[i];if(l.z<.004)continue;vec2 d=l.xy-p;float r=l.w,s=sqrt(dot(d,d));c+=C[i].rgb*l.z*(r*r/(s*s+r*r*1.5)*.012*(.5+sm)+r/(s+r*2.)*exp(-s/(r*6.))*(.003+.04*sm*sm));}o=vec4(c,1);}`);
    const pVein = K.prog(VS(4, `out vec2 v;out vec4 C;flat out float W;uniform float px;void main(){float e=float(gl_VertexID>>1)/8.,s=float(gl_VertexID&1)*2.-1.,u=1.-e;vec2 p=u*u*a0.xy+2.*u*e*a1.xy+e*e*a0.zw,d=mix(a1.xy-a0.xy,a0.zw-a1.xy,e);vec2 n=vec2(-d.y,d.x)/max(length(d),.001);float w=mix(a1.z,a1.w,e),h=w*2.6+px*1.5;v=vec2(w,s*h);C=mix(a2,a3,e);W=h;gl_Position=at(p+n*s*h);}`),
      `in vec2 v;in vec4 C;out vec4 o;uniform float px;void main(){float w=v.x*.5,d=abs(v.y),l=1.-smoothstep(max(0.,w-px*.5),w+px*.6,d);l*=min(1.,v.x/px*.9+.1);float g=exp(-d*d/(w*w*3.+.4))*.22;o=vec4(C.rgb*C.a*(l+g),0.);}`);
    // Fork: the glass has stretched and is about to split. Wide at the balls, thinner than a hair in the middle
    const pNeck = K.prog(VS(4, `out float v,al;out vec4 C;flat out float L;out float W;uniform float px;void main(){float e=float(gl_VertexID>>1)/32.,s=float(gl_VertexID&1)*2.-1.,u=1.-e;vec2 p=u*u*a0.xy+2.*u*e*a1.xy+e*e*a0.zw,d=mix(a1.xy-a0.xy,a0.zw-a1.xy,e);vec2 n=vec2(-d.y,d.x)/max(length(d),.001);
 float l=distance(a0.xy,a0.zw)*.5,f0=clamp(1.-(distance(p,a0.xy)-a1.z*.88)/max(1.,l-a1.z*.88),0.,1.),f1=clamp(1.-(distance(p,a0.zw)-a1.w*.88)/max(1.,l-a1.w*.88),0.,1.);float w=max(max(a1.z*.44*pow(f0,2.6),a1.w*.44*pow(f1,2.6)),px*.65),h=w+px*1.5;v=s*h;W=w;al=e;C=mix(a2,a3,e);L=distance(a0.xy,a0.zw);gl_Position=at(p+n*s*h);}`),
      `in float v,al,W;in vec4 C;flat in float L;out vec4 o;uniform float px;void main(){float q=abs(v)/W,a=1.-smoothstep(W-px*.7,W+px*.7,abs(v)),fat=smoothstep(px*1.2,px*5.,W);float rim=mix(1.,smoothstep(.45,1.,q)*.95+.05,fat),sh=exp(-pow((v/W+.38)/.13,2.))*fat;
 vec3 c=C.rgb*rim*C.a*1.15+mix(C.rgb,vec3(.85,.94,1.),.5)*sh*.30*C.a;o=vec4(c*a,a*mix(.0,.55,fat)*min(1.,C.a*1.6));}`);
    const pLine = K.prog(VS(7, `out vec4 v;out vec3 col;flat out vec4 k;flat out float w;void main(){float e=float(gl_VertexID>>1),s=float(gl_VertexID&1)*2.-1.;w=a5.w;float hw=14.*w+3.;v=vec4(mix(a2.x,a2.y,e),s*hw,mix(a2.z,a2.w,e),mix(a3.x,a3.y,e));k=a4;col=mix(a5.rgb,a6.rgb,smoothstep(.1,.9,v.x/a4.z));gl_Position=at(mix(a0.xy,a1.xy,e)+mix(a0.zw,a1.zw,e)*s*hw);}`),
      `in vec4 v;in vec3 col;flat in vec4 k;flat in float w;out vec4 o;uniform float t,px;
void main(){float u=v.x/w,L=k.z/w,sp=sin(clamp(u/L,0.,1.)*3.14159);float amp=(2.+5.*k.w)*pow(sp,.8)*w;vec3 c=vec3(0);
 for(int i=0;i<6;i++){float f=float(i),ph=f*1.047+k.y,a=u*.021*(1.+.13*f)+ph+t*(.22+.06*f)*(.3+.7*k.w);float y=sin(a)*amp*(1.-.1*f),z=cos(a);
  float d=abs(v.y-y),wd=max((.55+.17*z)*w,px*.5);float l=(1.-smoothstep(wd-px*.6,wd+px*.8,d))*min(1.,.45+w*.6);float run=pow(n2(vec2(u*.03-t*(.8+.2*f)*k.x,f*7.+k.y)),3.)*2.4;
  float I=(.6+.4*z)*(.02+v.z*(.16+1.05*run));c+=(col*I+vec3(1.)*I*.08*run*v.z)*(l+exp(-d*d*.35/(w*w))*.1);}
 float hd=v.w,q=v.y/w;c+=mix(col,vec3(1.),.4*hd)*hd*(exp(-q*q*.22)*3.6+exp(-q*q*.03)*.4);o=vec4(c,0.);}`);
    const pBead = K.prog(VS(3, `out vec2 u;flat out vec4 A,B,C;void main(){${CORNER}float e=a0.z*2.6+5.+a2.y*max(0.,sign(a2.y))*16.;u=s*e;A=a0;B=a1;C=a2;gl_Position=at(a0.xy+u);}`),
      `in vec2 u;flat in vec4 A,B,C;out vec4 o;uniform float t,px;void main(){float rs=A.z,r=length(u),h=B.w*B.w,hol=max(0.,C.x)*smoothstep(1.7,3.2,rs),qd=max(0.,-C.x);vec3 k=B.rgb;float body=1.-smoothstep(rs-px*.7,rs+px*.7,r),q=min(1.,r/rs);
 float rimw=max(.24,px*1.1/rs),shell=smoothstep(1.-rimw*1.7,1.-rimw*.6,q);vec3 c=k*h*mix(1.25*(.5+.5*(1.-q*q))+.35*shell,1.7*shell+.04,hol)+mix(k,vec3(1.),.5)*h*exp(-q*q*6.5)*1.25*(1.-hol);
 c+=(vec3(.012,.017,.024)+vec3(.085,.12,.155)*shell*(1.-u.y/rs*.5))*(1.-min(1.,h*1.4));c*=body;c+=k*h*exp(-max(r-rs,0.)/(rs*.7+1.1))*.11*(1.-body)*(1.-smoothstep(.45,1.,r/(rs*2.6+5.)));
 if(qd>.01){float w=max(.55,rs*.07),g=1.-smoothstep(w,w+px*1.1,abs(r-rs*.93)),da=smoothstep(.25,.5,abs(fract(atan(u.y,u.x)/6.28318*7.)-.5)*2.);c=mix(c,vec3(.2,.34,.46)*g*mix(1.,da,smoothstep(3.2,5.,rs)),qd);body*=1.-qd;}
 if(C.y>.01){float R=rs*1.75+1.2,p=fract(t*.36+C.z),w=max(.7,rs*.09);c+=k*C.y*(1.-smoothstep(w,w+px*1.4,abs(r-R)))*1.3;float r2=R+p*(rs*.8+13.);c+=k*C.y*(1.-smoothstep(w*.8,w*.8+px*1.6,abs(r-r2)))*pow(1.-p,1.6)*1.2;}
 if(C.y<-.01){float R=rs*1.7+1.2,w=max(.7,rs*.09),g=abs(atan(u.y+u.x,u.x-u.y));c+=k*-C.y*(1.-smoothstep(w,w+px*1.4,abs(r-R)))*smoothstep(.55,.7,g)*1.1;}
 o=vec4(c,body*.94)*A.w;}`);
    const pOrb = K.prog(VS(6, `out vec2 u;flat out vec4 A,B,C,D,E,F;void main(){${CORNER}u=s*2.5;A=a0;B=a1;C=a2;D=a3;E=a4;F=a5;gl_Position=at(a0.xy+u*a0.z);}`),
      `in vec2 u;flat in vec4 A,B,C,D,E,F;out vec4 o;uniform float t,ppx;float sd,heat,act,px;
mat2 R(float a){float c=cos(a),s=sin(a);return mat2(c,-s,s,c);}
vec2 orbit(int i,vec2 p){float f=float(i);vec3 n=normalize(h33(vec3(sd,f,7.))*2.-1.+vec3(0,0,.55*sign(h11(sd+f)-.5)));if(abs(n.z)<.24)n=normalize(vec3(n.xy,.24*sign(n.z+.001)*1.4));
 vec3 q=vec3(p,-(n.x*p.x+n.y*p.y)/n.z);float r=length(q),ro=1.32+.17*f;vec3 ax=normalize(cross(n,vec3(0,1,.01))),ay=cross(n,ax);float an=atan(dot(q,ay),dot(q,ax));
 float hd=C.w*(1.25+.42*f)*(i==1?-1.:1.)+sd+f*2.1;float da=mod((hd-an)*(i==1?-1.:1.),6.28318);float w=max(.013,px*.75);float g=length(vec2(dFdx(r),dFdy(r)))/max(length(vec2(dFdx(p.x),dFdy(p.y))),1e-5);
 float dl=abs(r-ro)/max(g,.4);float line=1.-smoothstep(w*.5,w*1.5,dl);float tr=exp(-da*(1.15+.4*f));vec3 hp=(ax*cos(hd)+ay*sin(hd))*ro;vec2 hh=p-hp.xy;float bead=exp(-dot(hh,hh)*420.)*2.2+exp(-dot(hh,hh)*60.)*.24;
 float vis=step(length(p),1.)*step(q.z,0.),vb=step(length(hp.xy),1.)*step(hp.z,0.);return vec2(line*(tr*1.4+.04)*(1.-vis),bead*(1.-vb));}
void main(){px=ppx/A.z;sd=A.w;heat=B.x;act=C.z;float base=B.y,front=B.z,dis=C.x,fl=C.y,vis=E.w,hol=max(0.,D.w),qd=max(0.,-D.w),fm=F.x;vec3 c1=D.rgb,c2=E.rgb;float r=length(u);vec3 c=vec3(0);float a=0.;vec2 dir=vec2(cos(B.w),sin(B.w));
 float edge=px*1.2;float body=1.-smoothstep(1.-edge,1.+edge*.4,r);
 if(r<1.+edge){vec2 q=u*min(1.,.999/max(r,1e-4));vec3 N=vec3(q,sqrt(max(0.,1.-dot(q,q))));vec3 rd=refract(vec3(0,0,-1),N,.72);float st=-2.*dot(N,rd)/12.;float j=h12(gl_FragCoord.xy);vec3 em=vec3(0);float tr=1.;
  for(int i=0;i<12;i++){vec3 p=N+rd*(float(i)+j)*st;float l=length(p);float pr=.5-dot(p.xy,dir)*.5;float h=front>=1.?heat:mix(base,heat,clamp((front*1.6-pr)/.45,0.,1.));
   vec3 s=p;s.xz=R(C.w*.55+l*2.2)*s.xz;s.xy=R(C.w*.31-l*1.4+sd)*s.xy;float n=n3(s*2.5+sd),m=n3(s*5.4+n*2.6+sd*2.);float wisp=pow(1.-abs(2.*(n*.6+m*.4)-1.),13.);
   float dn=wisp*smoothstep(1.,.62,l)*smoothstep(.34,.66,n3(s*1.7-sd))*(1.-.86*hol);vec3 cc=mix(c1,c2,smoothstep(.25,.75,n3(s*1.25+sd+11.)));float hh=h*h;
   em+=tr*st*(cc*dn*hh*4.4+cc*exp(-l*l*4.2)*hh*.07*(1.-hol)+mix(cc,vec3(1.),.42)*exp(-l*l*42.)*hh*(1.-hol)*(3.8+4.*fl+1.2*sin(t*1.9+sd)*act)+cc*dn*.035);tr*=1.-min(.6,dn*.9*st);}
  float fr=pow(1.-N.z,3.);vec3 rf=reflect(vec3(0,0,-1),N);vec3 env=mix(vec3(.006,.008,.012),vec3(.05,.065,.085),smoothstep(-.4,1.,-rf.y));vec2 bx=R(.55)*vec2(rf.x+.4,rf.y+.58);float win=smoothstep(.2,.14,abs(bx.x+bx.y*bx.y*.6))*smoothstep(.105,.055,abs(bx.y));win*=.7+.3*smoothstep(.1,-.1,bx.y);
  float strip=smoothstep(.09,.0,abs(length(rf.xy-vec2(.1,.1))-.985))*smoothstep(.1,.9,rf.y+rf.x*.4);vec3 cool=vec3(.75,.88,1.);c=vec3(.0035,.0045,.0062)*(.6+N.z)+em;c+=env*(.08+.92*fr)+cool*win*(.2+.25*fr)+cool*strip*.05;
  c+=mix(c1,c2,.35)*heat*heat*(pow(1.-N.z,3.)*.55+.008+hol*(pow(1.-N.z,1.7)*2.+.05));vec3 ld=normalize(vec3(F.yz,.35));float nb=max(0.,dot(N,ld));c+=F.w*mix(c1,vec3(.7,.85,1.),.25)*(pow(nb,3.)*fr*2.2+pow(nb,40.)*.35);
  c+=vec3(.55,.7,.85)*exp(-pow((r-.972)/.02,2.))*.05;a=body;c*=body;
  if(dis>0.){vec3 sp=N*2.6+sd;float er=n3(sp)*.6+n3(sp*2.9)*.4,cu=dis*1.12-.06;float kp=smoothstep(cu-.02,cu+.05,er);float rim=exp(-pow((er-cu-.03)*20.,2.));c=c*kp+mix(c1,c2,.3)*rim*body*(1.-dis);a*=kp;}}
 if(qd>.01){float w=max(.016,px*.8),g=1.-smoothstep(w,w+px*1.2,abs(r-.96)),da=smoothstep(.3,.45,abs(fract(atan(u.y,u.x)/6.28318*18.)-.5)*2.);c=mix(c,vec3(.24,.4,.54)*g*da+vec3(.006,.009,.013)*body,qd);a=mix(a,body*.6,qd);}
 float hv=heat*heat*smoothstep(.2,1.,front),keep=1.-smoothstep(0.,.3,dis);
 if(act>.02){vec2 s=vec2(0);for(int i=0;i<3;i++)s+=orbit(i,u)*(i==0?1.:smoothstep(.25*float(i),.25*float(i)+.3,act));c+=(mix(c1,vec3(1.),.25)*s.x*.8+mix(c1,vec3(1.),.7)*s.y*1.4)*act*hv*keep;}
 c+=mix(c1,c2,.4)*exp(-max(r-1.,0.)*3.2)*(1.-body)*hv*.045*smoothstep(2.5,1.6,r);
 if(fl>.01){float rr=1.+(1.-fl)*.5;c+=mix(c1,vec3(1.),.3)*exp(-pow((r-rr)/.03,2.))*fl*fl*.7*(1.-body*.6);}
 float w=max(.022,px*.9);if(fm>.01){float p=fract(t*.36+sd);c+=c1*fm*((1.-smoothstep(w,w+px*1.4,abs(r-1.42)))*1.5+(1.-smoothstep(w,w+px*1.6,abs(r-1.42-p*.95)))*pow(1.-p,1.6)*1.2+exp(-pow((r-1.42)/.16,2.))*.12);}
 if(fm<-.01){float g=abs(atan(u.y+u.x,u.x-u.y));c+=c1*-fm*(1.-smoothstep(w,w+px*1.4,abs(r-1.4)))*smoothstep(.5,.6,g)*1.3;}
 o=vec4(c,a)*vis;}`);
    const pDot = K.prog(VS(3, `out vec2 u;flat out vec4 A,B;void main(){${CORNER}u=s;A=a1;B=a2;vec2 d=a0.zw,n=vec2(-d.y,d.x);gl_Position=at(a0.xy+d*s.x*a1.x+n*s.y*a1.y);}`), `in vec2 u;flat in vec4 A,B;out vec4 o;void main(){float r=dot(u,u);if(r>1.)discard;o=vec4(B.rgb*pow(1.-r,2.2)*A.w,0.);}`);
    const bVein = K.batch(4, 18), bNeck = K.batch(4, 66), bLine = K.batch(7), bBead = K.batch(3), bOrb = K.batch(6), bDot = K.batch(3);
    return {
      resize(G) { const k = G.dpr; K.size(Math.round(G.W * k), Math.round(G.H * k)); G.px = 1 / k; if (smoke) smoke.free(); smoke = K.target(Math.max(8, K.cv.width >> 3), Math.max(8, K.cv.height >> 3)); },
      draw(c, G, S) {
        const res = [G.W, G.H], { A, pulses, bits, sheet } = S, z = sheet ? .16 : G.cam.z, P = PAL[G.o.palette] || PAL['Aurora'], near = G.near || 0, out = (x, y, m) => x < -m || y < -m || x > G.W + m || y > G.H + m, STEEL = [.32, .5, .72];
        G.pt = (a, t) => { const p = a.parent, u = 1 - t; return [u * u * p.sx + 2 * u * t * a.qx + t * t * a.sx, u * u * p.sy + 2 * u * t * a.qy + t * t * a.sy]; };
        G.len = (a) => Math.max(1, (Math.hypot(a.sx - a.parent.sx, a.sy - a.parent.sy) + Math.hypot(a.qx - a.parent.sx, a.qy - a.parent.sy) + Math.hypot(a.sx - a.qx, a.sy - a.qy)) / 2);
        const vein = [], line = [], bead = [], orb = [], top = [], thread = [], drop = []; let N = 0;
        for (const a of A) { const k = a.act + a.hollow * 3 + a.ask * 7 + a.err * 13 + a.done * 29; if (a.cp !== P || Math.abs(k - a.ck) > .003) { [a.c1, a.c2] = tint(a, P); a.ck = k; a.cp = P; } a.lm = a.root.lum; }
        for (const s of G.lamps || []) { const h = s.a; if (!h || N >= NL) continue; const big = s.sub > 10 && !sheet; LP.set([h.sx, h.sy, h.heat * h.heat * h.lm * (sheet ? .4 : big ? .8 : 1) * (h.hub ? .6 : 1), big ? Math.max(h.rs, 115 * z) : h.rs], N * 4); LC.set([...mix3(h.c1, h.c2, .4), 0], N * 4); N++; }
        const show = A.filter((a) => !out(a.sx, a.sy, a.rs * 2.5 + 30)).sort((p, q) => p.rs - q.rs), from = show.length - 240, orbs = show.length - 14;
        const lead = (a) => { const l = []; for (const q of pulses) if (q.a === a) l.push(q); return l; };
        for (const a of A) {
          if (!a.parent || (out(a.sx, a.sy, 60) && out(a.parent.sx, a.parent.sy, 60))) continue; const p = a.parent, v = a.lm * (1 - smooth(.05, .7, a.dis)) * smooth(0, .5, a.grow), hot = Math.min(p.heat, a.heat + .15), e = Math.min(p.askE || 0, a.askE || 0), hi = a.hl || 0, col = mix3(mix3(a.c1, ASK, e), [1, 1, 1], hi * .55), cp = mix3(mix3(p.c1, ASK, e), [1, 1, 1], hi * .55);
          if (a.fork) {
            const tone = (o) => mix3(mix3(STEEL, o.c1, .7), [1, 1, 1], .06 + hi * .4), at = (o) => (.34 + .5 * o.heat + hi * .5) * v, r = clamp(Math.min(p.rs, a.rs) * .11, .8, 3.4), m = G.pt(a, .5);
            thread.push(p.sx, p.sy, a.sx, a.sy, a.qx, a.qy, p.rs * .97, a.rs * .97, ...tone(p), at(p), ...tone(a), at(a)); drop.push(m[0], m[1], 1, 0, r * 2.1, r * 2.1, 0, at(a) * 1.5, ...mix3(tone(a), [1, 1, 1], .4), 0); continue;
          }
          // Link thickness — how many agents are lower on the branch: from the trunk toward the tips the line tapers to nothing
          if (near < 1) {
            const w = Math.min(6, .42 + .45 * Math.pow(a.s.sub, .44)) * lerp(1, 2.4, smooth(.12, .45, z)) * (sheet ? .8 : 1) + e * .5 + hi * .8, on = smooth(.12, .6, hot), al = v * (1 - near) * Math.max(.07 + .5 * on * hot, e * .95, hi * .9);
            vein.push(p.sx, p.sy, a.sx, a.sy, a.qx, a.qy, w * 1.12, w * .86, ...(on < .5 ? mix3(STEEL, cp, on * 2) : cp), al, ...(on < .5 ? mix3(STEEL, col, on * 2) : col), al);
          }
          if (near > 0) {
            const len = G.len(a), w = clamp(Math.pow(z, .62) * (.72 + .15 * Math.pow(a.s.sub, .4)), .3, 1.5), ps = lead(a), hp = Math.max(p.heat, a.heat * .7);
            K.ribbon(line, G, a, (t) => { let q0 = 0; for (const q of ps) { const d = ((q.dir > 0 ? q.p : 1 - q.p) - t) * len * q.dir; q0 += (q.kind === 'msg' ? .55 : 1) * (d < 0 ? Math.exp(-d * d / 34) : Math.exp(-d / (30 * w + 6))); } const m = lerp(hp, a.heat, t); return [near * v * Math.max(m * m * .75 * Math.min(1, .35 + Math.min(hp, a.heat)) + .03, e * .85, hi * .7), near * v * Math.min(1.1, q0), 0]; }, [1, a.sd, len, clamp(a.heat) * .8 + .2, ...cp, w, ...col, 0], p.rs * .97, a.rs * .97);
          }
        }
        for (const q of pulses) { const a = q.a, t = q.dir > 0 ? q.p : 1 - q.p, p = G.pt(a, t), o = G.pt(a, clamp(t - q.dir * .12)), col = q.kind === 'ask' ? ASK : a.c1, w = clamp(Math.pow(z, .5), .5, 1), dx = p[0] - o[0], dy = p[1] - o[1], d = Math.hypot(dx, dy) || 1; if (near < 1) top.push(p[0] - dx / d * 6, p[1] - dy / d * 6, dx / d, dy / d, 11, 2.1, 0, 1.7 * a.lm * (1 - near), ...col, 0); top.push(p[0], p[1], 1, 0, 8 * w, 8 * w, 0, 1.9 * a.lm * lerp(.75, 1, near), ...mix3(col, [1, 1, 1], .5), 0); }
        for (const b of bits) top.push(b.x, b.y, 1, 0, b.w * 1.4, b.w * 1.4, 0, 1.1 * (1 - b.l), .5, .75, 1, 0);
        show.forEach((a, i) => {
          if (a.rs < .3) return; const vis = a.lm * (a.st === 'gone' && a.rs < 11 ? 1 - smooth(0, .9, a.dis) : 1), d = i < from ? 0 : smooth(7, 11, a.rs), form = a.ask > a.err ? a.ask : -a.err;
          if (d < 1) bead.push(a.sx, a.sy, a.rs, vis * (1 - d), ...mix3(a.c1, a.c2, .4), a.heat, (a.hub ? 0 : a.hollow) - a.queue, form, a.sd % 1, 0);
          if (d > 0) { let X = 0, Y = 0, s = 0; for (let j = 0; j < N; j++) { const dx = LP[j * 4] - a.sx, dy = LP[j * 4 + 1] - a.sy, q = Math.hypot(dx, dy); if (q < 2) continue; const k = LP[j * 4 + 2] * LP[j * 4 + 3] ** 2 * 5 / (q * q + LP[j * 4 + 3] ** 2); s += k; X += dx / q * k; Y += dy / q * k; }
            s = Math.min(1, s / Math.max(400, a.rs * a.rs)); const m = Math.hypot(X, Y) || 1; orb.push(a.sx, a.sy, a.rs, a.sd, a.heat, a.base, a.front, a.from, a.dis, a.flash, sheet || i >= orbs ? a.act * smooth(15, 24, a.rs) : 0, a.spin, ...a.c1, (a.hub ? 0 : a.hollow) - a.queue, ...a.c2, vis * d, form, X / m * s, Y / m * s, s); }
        });
        gl.disable(gl.BLEND); K.into(smoke); pSmoke({ res, t: G.t }); K.full(); K.begin(); pBack({ res, smoke: smoke.t, L: LP, C: LC, iN: N }); K.full(); K.blend(); const u = { res, t: G.t, px: G.px, ppx: G.px };
        pVein(u); bVein(vein); pLine({ ...u, t: G.flow || 0 }); bLine(line); pNeck(u); bNeck(thread); pDot(u); bDot(drop); pBead(u); bBead(bead); pOrb(u); bOrb(orb); pDot(u); bDot(top);
        K.end({ res: [K.cv.width, K.cv.height], t: G.t, bloom: .11, haze: 0, sat: 1.16, expo: 1.15, vig: .42, spread: .9 }); c.drawImage(K.cv, 0, 0, G.W, G.H);
      },
    };
  };

  vigil.graph(document.querySelector('canvas'), painter, { dpr: 1.5 });
})();
