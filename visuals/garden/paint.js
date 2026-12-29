// 'Garden': a dandelion meadow, top view. An agent's state is the age of the flower:
// queued — seed, thinking — bud, working — open flower, waiting for subagents — rosette of leaves, waiting for a person — poppy,
// error — wilted flower, finished — fluff, disappearing — the wind carries the seeds away. The project root is a stump: not an agent, so not a flower.
(() => {
  const painter = ({ L, gl: glkit }) => {
    const { lerp, clamp, smooth, mk, TAU } = L, K = glkit(); if (!K) return { resize() {}, draw(c, G) { c.fillStyle = '#182119'; c.fillRect(0, 0, G.W, G.H); } };
    const { gl } = K, COMMON = `const vec3 S=vec3(-.50,-.58,.643);const float TAU=6.2831853;
vec3 light(vec3 b,vec3 N,float ao,float thin){float d=dot(N,S),l=max(0.,d);vec3 c=b*(vec3(.23,.29,.33)*(.6+.4*N.z)+vec3(1.32,1.2,.98)*l)*ao;c+=b*vec3(1.05,1.0,.35)*thin*(.25+.35*max(0.,-d+.35))*ao;c+=vec3(.9,.95,1.)*pow(max(0.,dot(N,normalize(S+vec3(0,0,1)))),26.)*.055*ao;return c;}
`;
    // ── Background: flat dark green, so it doesn't compete with the flowers. Computed once ──
    const pGround = K.prog(null, `in vec2 uv;out vec4 o;uniform vec2 res;void main(){vec2 p=vec2(uv.x,1.-uv.y)*res;float a=fbm2(p*.0022+3.),g=n2(p*.8)+n2(p*.33);o=vec4(mix(vec3(.0150,.0262,.0205),vec3(.0265,.0410,.0265),smoothstep(.25,.75,a))*(.965+.035*g),1);}`);
    const pCopy = K.prog(null, 'in vec2 uv;out vec4 o;uniform sampler2D src,sun;void main(){o=vec4(texture(src,uv).rgb*texture(sun,uv).rgb,1);}');
    // ── Light through foliage: the patches slowly sway with the wind ───────
    const pSun = K.prog(null, `in vec2 uv;out vec4 o;uniform vec2 res;uniform float t;
float spots(vec2 p,float s,float k){p/=s;vec2 i=floor(p);float v=0.;for(int y=-1;y<2;y++)for(int x=-1;x<2;x++){vec2 c=i+vec2(x,y),h=h22(c+k);if(h.x<.34)continue;vec2 q=c+.5+(h-.5)*.8+vec2(sin(t*.23+h.y*6.3),cos(t*.19+h.x*6.3))*.10+vec2(sin(t*.61+c.x*.7+c.y*.4))*.035;float r=.34+.34*h.y;v+=smoothstep(r,r*.42,length(p-q))*(.55+.45*h.x);}return v;}
void main(){vec2 p=vec2(uv.x,1.-uv.y)*res;vec2 w=vec2(n2(p*.006+t*.03),n2(p*.006+9.-t*.025))*46.;float v=spots(p+w,250.,3.)*.75+spots(p*mat2(.8,.6,-.6,.8)+w*.6,118.,17.)*.42;v=1.-exp(-v*1.25);
 vec2 q=p/res-vec2(.42,.40);v*=1.-.45*smoothstep(.1,.75,length(q*vec2(1.,.9)));o=vec4(mix(vec3(.80,.85,.90),vec3(1.26,1.20,1.04),v),1);}`);
    // ── Stems ────────────────────────────────────────────────────────────
    const ATTR = (n, body) => Array.from({ length: n }, (_, i) => `layout(location=${i}) in vec4 a${i};`).join('') + 'uniform vec2 res;uniform float px,t;vec4 at(vec2 p){return vec4(p.x/res.x*2.-1.,1.-p.y/res.y*2.,0.,1.);}\n' + body;
    const STEM = `uniform float sh;out float v,al;flat out float W,Ln;out vec2 nn;flat out vec4 C,D;void main(){float e=float(gl_VertexID>>1)/22.,s=float(gl_VertexID&1)*2.-1.,u=1.-e;vec2 A=a0.xy,B=a0.zw,Q=a1.xy;vec2 p=u*u*A+2.*u*e*Q+e*e*B,d=mix(Q-A,B-Q,e);float L=distance(A,B)+.01;vec2 n=vec2(-d.y,d.x)/max(length(d),.001);
 p+=n*sin(e*3.14159)*sin(e*TAU*1.15+a3.w)*min(L*.045,6.);float w=mix(a1.z,a1.w,e);w*=1.+a3.y*exp(-pow((e-a3.x)*L/(w*5.+4.),2.));float h=w+(sh>.5?w*1.1+2.5:px*1.5);v=s*h;W=w;Ln=L;al=e;nn=n;C=a2;D=a3;gl_Position=at(p+n*s*h+(sh>.5?vec2(.65,.75)*(w*1.3+2.):vec2(0)));}`;
    const pStemSh = K.prog(ATTR(4, 'const float TAU=6.2831853;' + STEM), 'in float v,al;flat in float W,Ln;in vec2 nn;flat in vec4 C,D;out vec4 o;void main(){o=vec4(0,0,0,(1.-smoothstep(W*.1,W*2.+2.4,abs(v)))*.55*C.a);}');
    const pStem = K.prog(ATTR(4, 'const float TAU=6.2831853;' + STEM), COMMON + `uniform float px,t;uniform vec2 res;uniform sampler2D sun;in float v,al;flat in float W,Ln;in vec2 nn;flat in vec4 C,D;out vec4 o;void main(){float q=clamp(v/W,-1.,1.),a=1.-smoothstep(W-px*.8,W+px*.8,abs(v));vec3 N=normalize(vec3(nn*q*.95,sqrt(max(.02,1.-q*q))));float s=al*Ln;
 vec3 b=C.rgb*(.80+.4*n2(vec2(s*.16,q*2.3+D.w*9.)))*(1.+.10*sin(q*11.+D.w));vec3 c=light(b,N,.9,.18);float k=exp(-pow((al-D.x)*Ln/(W*5.+4.),2.))*D.y;c+=mix(vec3(.55,.62,.22),vec3(1.,.30,.10),D.z)*k*.45;
 c*=1.+D.z*.75*pow(.5+.5*sin(s*.085+t*3.4),6.);o=vec4(c*texture(sun,gl_FragCoord.xy*px/res).rgb,1.)*a*C.a;}`);
    // ── Everything else: leaves, flowers, fluff, shadows, particles — in one batch, strictly in order ──
    // a0: x, y, size, rotation · a1: type and three parameters · a2: color and density · a3: grain, light, two more parameters
    const pPlant = K.prog(ATTR(4, 'out vec2 u;flat out vec4 A,B,C,D;flat out vec2 R;void main(){vec2 s=vec2(gl_VertexID&1,gl_VertexID>>1)*2.-1.;u=a1.x<1.5?vec2(s.x*.58+.5,s.y*.5):s*1.22;R=vec2(cos(a0.w),sin(a0.w));A=a0;B=a1;C=a2;D=a3;vec2 p=u*a0.z;gl_Position=at(a0.xy+vec2(p.x*R.x-p.y*R.y,p.x*R.y+p.y*R.x));}'), COMMON + `
in vec2 u;flat in vec4 A,B,C,D;flat in vec2 R;uniform float px,t;uniform vec2 res;uniform sampler2D sun;out vec4 o;vec4 acc;
vec2 turn(vec2 v){return vec2(v.x*R.x-v.y*R.y,v.x*R.y+v.y*R.x);}
void over(vec3 c,float a){acc=vec4(c,1.)*a+acc*(1.-a);}
// Dandelion leaf: teeth point toward the root, halves folded along the midrib
float leafEdge(float x,float saw,float sd){float w=pow(max(x,0.),.85)*pow(max(1.-x,0.),.50)*1.72;float k=pow(max(x,0.),.8)*6.2+sd,f=fract(k),z=smoothstep(0.,.84,f)*(1.-smoothstep(.86,1.,f));return w*mix(1.,.40+.78*z,saw*smoothstep(1.02,.60,x));}
void leaf(bool shade){float x=u.x,y=u.y-B.y*x*x,saw=B.z,dry=B.w,e=px*1.3/A.z;float W=mix(.200,.155,dry)*D.z,w=W*leafEdge(x,saw,D.x)+.010*(1.-x);float side=y<0.?-1.:1.,d=w-abs(y);
 if(shade){float f=D.w;float m=smoothstep(-f,f*1.1,d)*smoothstep(-.06,.05,x)*smoothstep(1.05,.93,x);o=vec4(0,0,0,m*C.a);return;}
 float a=smoothstep(-e*.5,e,d)*smoothstep(-e,e,x)*smoothstep(1.+e,1.-e,x);if(a<=.002)discard;
 float v=clamp(abs(y)/max(W*leafEdge(x,0.,D.x),.004),0.,1.),q=x*8.5-v*2.1+D.x,wave=sin(q*TAU);
 vec3 N=normalize(vec3(-.05+.07*wave*(1.-v*.5)+(x-.5)*.55,side*mix(-.46,.62,smoothstep(.08,1.,v))+.10*sin(x*11.+D.x*5.),1.));N=normalize(vec3(turn(N.xy),N.z));
 vec3 b=C.rgb*(.74+.52*n2(u*vec2(7.,13.)+D.x*31.));b=mix(b,b*vec3(1.35,1.28,.75),smoothstep(.45,1.,v)*.35+smoothstep(.7,1.,x)*.25);b=mix(b,vec3(.115,.080,.045)*(.7+.6*n2(u*14.+D.x*7.)),dry);
 float ao=mix(.30,1.,smoothstep(.0,.42,x));vec3 c=light(b,N,ao,.42*(1.-dry));
 float vein=.45*smoothstep(.86,.99,.5+.5*cos(q*TAU))*(1.-v)*smoothstep(.02,.12,x)*smoothstep(5.,18.,A.z);c=mix(c,c*1.55+b*.10,vein*.55);
 float rib=smoothstep(.0135+e,.0045,abs(y)/(1.25-x));c=mix(c,(b*1.9+vec3(.030,.028,.012))*ao*(.55+.6*max(0.,dot(N,S))),rib*.85);
 o=vec4(c*D.y,1.)*a*C.a;}
// Flower: layers of tongue-shaped petals from outer to inner. open 0 — bud, 1 — open
void bloom(){float open=B.y,wilt=B.z,r=length(u);if(r>1.1)discard;float th=atan(u.y,u.x)+A.w*0.,e=px*1.2/A.z;vec2 rad=u/max(r,1e-3),tan_=vec2(-rad.y,rad.x);int N_=A.z<7.?2:A.z<16.?4:7;
 {float n=8.,f=fract((th+D.x)*n/TAU)-.5,Rg=mix(.66,.60,open),x=r/Rg,lat=abs(f)*TAU/n*r,w=Rg*.30*sqrt(max(0.,1.-x*x))*smoothstep(-.2,.3,x);float a=smoothstep(e,-e,lat-w)*step(x,1.);vec3 N=normalize(vec3(turn(rad)*.5+turn(tan_)*f*1.3,1.));over(light(mix(vec3(.10,.165,.050),vec3(.10,.07,.04),wilt),N,.85,.2),a);}
 for(int i=0;i<N_;i++){float fi=float(i)/float(N_-1),n=(A.z<16.?21.:31.)-floor(fi*(A.z<16.?11.:17.)),Ri=mix(1.,.27,pow(fi,.85))*mix(.47-.05*fi,1.,open),Rn=i+1<N_?mix(1.,.27,pow((float(i)+1.)/float(N_-1),.85))*mix(.45,1.,open):0.;
  float tw=(1.-open)*(1.9*(1.-r/.5)+D.w),g=(th+tw+fi*2.4+D.x*3.)*n/TAU,k=mod(floor(g),n),f=fract(g)-.5,h=h12(vec2(k,float(i)*7.+floor(D.x*97.)));
  float Rr=Ri*(.84+.16*h)*(1.+.035*sin(k/n*TAU*2.-B.w)*open)*mix(1.,.42+.66*h,wilt);f+=(h-.5)*.35*wilt*r;float x=r/Rr;if(x>1.06)continue;
  float lat=abs(f)*TAU/n*r,w=Rr*(3.14159/n)*1.22*smoothstep(-.05,.34,x)*sqrt(max(0.,1.-pow(x,7.))),a=smoothstep(e,-e,lat-w)*smoothstep(1.+e,1.-e,x+.045*abs(sin(f*9.42)));if(a<=.003)continue;
  float ln=clamp(f*2.,-1.,1.);vec3 N=normalize(vec3(turn(tan_)*ln*.75+turn(rad)*mix(r*2.1,.10+.55*x*x-.25*fi,open),1.));
  vec3 b=C.rgb*mix(vec3(.62,.36,.20),vec3(1.02,1.20,1.9),smoothstep(.05,1.,x))*(.90+.10*cos(f*20.))*(.90+.2*h);b=mix(b,vec3(.13,.055,.030)*(.6+.8*h),wilt);
  float ao=mix(.24,1.,smoothstep(Rn*.80,Rn*1.38+.03,r))*(1.-.42*pow(abs(ln),3.));over(light(b,N,ao,.24*(1.-wilt)),a);}
 // Sepals: for an agent waiting on subagents the bud is closed
 if(D.z>.01){float cl=D.z;for(int i=0;i<2;i++){float n=5.,f=(th+D.x*4.+float(i)*.628)*n/TAU,k=floor(f);f=fract(f)-.5;float h=h12(vec2(k,float(i)+D.x*31.)),r0=.62,x=(r0-r)/(r0*mix(.12,.98-.10*float(i),cl));if(x<0.||x>1.)continue;float lat=abs(f)*TAU/n*r,w=r0*.50*sqrt(max(0.,1.-pow(x,2.2)))*(.94+.12*h),a=smoothstep(e,-e,lat-w)*smoothstep(0.,e*2.,r0-r);vec3 N=normalize(vec3(turn(rad)*(r*2.3)+turn(tan_)*clamp(f*1.6,-1.,1.)*.8,1.));over(light(mix(vec3(.105,.190,.060),vec3(.17,.23,.08),x)*(.85+.3*h),N,mix(.55,1.,smoothstep(0.,.3,r0-r))*(1.-.35*pow(abs(f*2.),3.)),.15),a);}}
 o=vec4(acc.rgb*D.y,acc.a)*C.a;}
// Poppy: six wide crumpled petals, dark heart, ring of stamens
void poppy(){float open=B.y,r=length(u);if(r>1.15)discard;float th=atan(u.y,u.x),e=px*1.2/A.z;vec2 rad=u/max(r,1e-3),tan_=vec2(-rad.y,rad.x);
 for(int i=0;i<2;i++){float fi=float(i),g=(th+fi*1.047+D.x*3.+.05*sin(B.z*.6+fi*2.))*3./TAU,k=floor(g),f=fract(g)-.5,h=h12(vec2(mod(k,3.),fi*5.+D.x*13.)),ruf=n2(vec2(f*9.+k*7.+fi*3.,B.z*.28))-.5;
  float Rr=mix(.60,1.-.13*fi,open)*(.94+.08*h)*(1.-.42*pow(abs(f*2.),3.6))+.085*ruf+.018*sin(f*44.+h*9.);float x=r/Rr;float a=smoothstep(1.+e*1.3,1.-e*1.3,x);if(a<=.003)continue;
  float fold=sin(f*46.+n2(vec2(f*11.+h*20.,r*4.))*7.),big=n2(vec2(f*5.+h*9.,r*2.5-B.z*.12))-.5;vec3 N=normalize(vec3(turn(tan_)*(f*1.5+fold*.22*x+big*1.1)+turn(rad)*mix(.95,-.30+.95*x*x,open),1.));
  vec3 b=mix(C.rgb*.62,C.rgb*vec3(1.12,1.5,1.7),smoothstep(.25,1.05,x))*(.93+.07*fold);b=mix(vec3(.018,.006,.012),b,smoothstep(.20,.36,r+.03*fold));
  float ao=(i==0?mix(.42,1.,smoothstep(.62,1.02,x+.25*abs(f))):1.)*(1.-.45*smoothstep(.36,.5,abs(f)));vec3 c=light(b,N,ao,.75)+C.rgb*.14*smoothstep(.84,1.,x);over(c,a);}
 float cr=smoothstep(.0,.6,open);for(int j=0;j<2;j++){float n=j==0?23.:17.,Rs=(j==0?.255:.185)*mix(.7,1.,open),g=(th+float(j)*.3+D.x)*n/TAU,k=floor(g),h=h12(vec2(k,float(j)+D.x*7.));vec2 q=vec2(r-Rs*(.86+.3*h),(fract(g)-.5)*TAU/n*r);float a=smoothstep(.030,.030-e*2.,length(q*vec2(.8,1.)))*cr;vec3 N=normalize(vec3(turn(rad*q.x+tan_*q.y)*28.,1.));over(light(vec3(.050,.032,.060),N,1.,0.)*1.5,a);
  float s=smoothstep(.007+e,.003,abs(q.y))*step(.08,r)*step(r,Rs)*cr;over(vec3(.03,.012,.03),s*.8);}
 {float a=smoothstep(.115+e,.115-e,r)*cr;vec3 N=normalize(vec3(turn(u)*8.,1.));vec3 b=mix(vec3(.16,.21,.095),vec3(.035,.030,.028),smoothstep(.55,.95,cos(th*9.)*.5+.5)*smoothstep(.012,.03,r)*smoothstep(.108,.095,r));over(light(b,N,1.,0.),a);}
 o=vec4(acc.rgb*D.y,acc.a)*C.a;}
// Fluff: umbrellas on three spheres. loss — how many seeds have already flown away
void fluff(){float loss=B.y,r=length(u);if(r>1.18)discard;float th=atan(u.y,u.x),e=px/A.z,dim=B.z;vec2 rad=u/max(r,1e-3),tan_=vec2(-rad.y,rad.x);float left=1.-loss;
 float ball=smoothstep(1.,.25,r);over(vec3(.42,.44,.40)*(.5+.6*dot(turn(rad)*min(r,1.),S.xy)+.35)*dim,ball*.30*left);
 {float a=smoothstep(.135+e,.135-e,r);vec3 N=normalize(vec3(turn(u)*6.,1.));float g=n2(turn(u)*60.);over(light(mix(vec3(.20,.17,.10),vec3(.33,.28,.17),g),N,1.,0.)*mix(.6,1.,dim),a);}
 for(int i=0;i<3;i++){float fi=float(i),n=i==0?15.:i==1?23.:28.,Rs=i==0?.36:i==1?.66:.90;for(int j=0;j<2;j++){float g=(th+fi*1.7+D.x*5.+float(j)*3.14159/n)*n/TAU+.0,k=mod(floor(g),n),h=h12(vec2(k+float(j)*41.,fi*3.+D.x*61.));if(j==1&&(A.z<20.))break;if(h<loss*1.05)continue;float h2=fract(h*57.3),Rt=Rs*(.88+.2*h2);
  vec2 q=vec2(r-Rt,(fract(g)-.5+(h2-.5)*.35)*TAU/n*r);float d=length(q),sz=.155+.035*h,an=atan(q.y,q.x);float hair=.30+.70*pow(abs(cos(an*4.5+h*6.)),mix(2.,7.,smoothstep(14.,40.,A.z)));float a=smoothstep(sz,sz*.15,d)*hair;
  float stalk=smoothstep(.0055+e,.001,abs(q.y))*step(.1,r)*step(r,Rt)*.42;float lit=.62+.5*dot(turn(rad)*r,S.xy)+.20;vec3 c=C.rgb*(lit*1.05+.18)*mix(.62,1.12,fi*.5);over(c*.8,stalk*mix(.5,1.,dim));over(c,a*.62*mix(.45,1.,dim));over(vec3(.66,.66,.60)*lit,smoothstep(.022+e,.006,d)*.8*dim);}}
 o=vec4(acc.rgb*D.y,acc.a)*C.a;}
void seed(){vec2 q=u;float r=length(q),e=px/A.z,an=atan(q.y,q.x);float a=smoothstep(.72,.1,r)*(.25+.75*pow(abs(cos(an*5.+D.x*6.)),6.))*step(-.35,-q.y+.35);over(C.rgb,a*.75);float s=smoothstep(.03+e,.008,abs(q.x))*step(0.,q.y)*step(q.y,.95);over(C.rgb*.7,s*.7);float b=smoothstep(1.,.6,length((q-vec2(0,1.))/vec2(.07,.17)));over(vec3(.12,.08,.045),b);o=acc*C.a;}
void flake(){vec2 q=vec2(u.x,u.y/max(.12,abs(B.y)));float w=.36*sqrt(max(0.,1.-pow(abs(q.x),3.)))*mix(.75,1.,smoothstep(-1.,.4,q.x)),e=px*1.4/A.z,a=smoothstep(e,-e,abs(q.y)-w)*step(abs(q.x),1.);vec3 N=normalize(vec3(turn(vec2(.2*q.x,q.y*1.4+B.y*.7)),1.));o=vec4(light(C.rgb*mix(.7,1.1,smoothstep(-1.,1.,q.x)),N,1.,.3),1.)*a*C.a;}
void bee(){float e=px*1.4/A.z;vec2 q=u;float f=.5+.5*sin(t*70.+D.x*9.);for(int i=0;i<2;i++){float s=i==0?-1.:1.;vec2 w=q-vec2(-.02,s*.10);w=mat2(.62,s*.78,-s*.78,.62)*w;w-=vec2(-.10,s*.34);float a=smoothstep(1.+e*4.,.86,length(w/vec2(.22,mix(.30,.42,f))));over(vec3(.62,.68,.70),a*.36);}
 float bd=length((q-vec2(-.22,0))/vec2(.42,.23)),a=smoothstep(1.+e*4.,1.-e*4.,bd);vec3 N=normalize(vec3(turn((q-vec2(-.22,0))/vec2(.42,.23)),.9));float st=smoothstep(-.2,.2,sin(q.x*21.+1.2));over(light(mix(vec3(.030,.020,.012),vec3(.62,.32,.045),st),N,1.,0.),a);
 float hd=length((q-vec2(.18,0))/vec2(.21,.20));over(light(vec3(.36,.21,.07)*(.7+.6*n2(q*26.)),normalize(vec3(turn((q-vec2(.18,0))/.2),.8)),1.,0.),smoothstep(1.+e*5.,1.-e*5.,hd));over(light(vec3(.03,.022,.016),normalize(vec3(turn((q-vec2(.42,0))/.13),.9)),1.,0.),smoothstep(.135+e,.135-e,length((q-vec2(.42,0))*vec2(1.15,.9))));o=acc*C.a;}
// The project root is not an agent: a stump the stems grow from. B.y — how alive the project is
void stump(){float r=length(u),th=atan(u.y,u.x),e=px*1.3/A.z;vec2 cs=vec2(cos(th),sin(th));float w=.055*(n2(cs*1.6+D.x*20.)-.5)*2.+.035*(n2(cs*5.+D.x*9.)-.5)*2.,R=.93+w,Ri=R-.115-.03*n2(cs*7.+3.);
 float a=1.-smoothstep(R-e,R+e,r);if(a<=.002)discard;float bark=smoothstep(Ri-e,Ri+e,r);vec2 q=u-vec2(.09,-.06)*(1.-r);float rr=length(q)/R+w*.55+.018*(n2(u*5.+D.x*7.)-.5);
 float rg=.5+.5*cos(rr*TAU*mix(5.,9.,smoothstep(12.,34.,A.z)));float ring=pow(rg,2.6)*smoothstep(5.,13.,A.z);vec3 wood=mix(vec3(.255,.200,.130),vec3(.125,.088,.052),ring*.85)*(.86+.28*n2(vec2(th*16.,rr*3.)))*mix(1.12,.80,rr);
 for(int i=0;i<3;i++){float ca=D.x*20.+float(i)*2.3,ln=abs(sin(th-ca))*r;float k=(1.-smoothstep(.010,.018+e,ln*(1.4-r)))*step(0.,cos(th-ca))*smoothstep(.0,.12,r)*(1.-smoothstep(.45,.75,r));wood*=1.-.55*k;}
 vec3 N=normalize(vec3(cs*mix(.03,.95,bark)*mix(1.,smoothstep(Ri,R,r)*1.3,bark)+vec2(n2(u*22.)-.5,n2(u*22.+9.)-.5)*mix(.10,.9,bark),1.));vec3 bk=mix(vec3(.060,.046,.032),vec3(.105,.080,.055),n2(vec2(th*15.,r*9.)));
 float moss=smoothstep(.50,.72,n2(cs*2.2+D.x*31.)+.18*n2(u*17.))*smoothstep(Ri-.16,Ri+.03,r)*B.y;vec3 b=mix(mix(wood,bk,bark),vec3(.075,.125,.035)*(.7+.7*n2(u*26.)),moss);
 float ao=mix(1.,.62,smoothstep(Ri-.07,Ri,r)*(1.-bark));b=mix(b*.55*vec3(.85,.95,1.),b,B.y);o=vec4(light(b,N,ao,0.)*D.y,1.)*a*C.a;}
void main(){acc=vec4(0);int T=int(B.x+.5);if(T==9){stump();o.rgb*=texture(sun,gl_FragCoord.xy*px/res).rgb;return;}if(T==0)leaf(true);else if(T==1)leaf(false);else if(T==2)bloom();else if(T==3)poppy();else if(T==4)fluff();else if(T==5)seed();else if(T==6)flake();else if(T==8)bee();
 else{float r=length(u);float a=B.y>.5?1.-smoothstep(B.z,1.1,r):exp(-r*r*4.5)*smoothstep(1.2,.7,r);o=vec4(C.rgb*a*C.a,B.w>.5?0.:a*C.a);}o.rgb*=texture(sun,gl_FragCoord.xy*px/res).rgb;}`);
    const bStem = K.batch(4, 46), bPlant = K.batch(4), GREEN = [[.052, .098, .046], [.062, .112, .048], [.046, .090, .046], [.070, .120, .050]], GOLD = [.90, .47, .018], RED = [.86, .070, .018], SILVER = [.50, .53, .47], GA = 2.399963;
    const wind = (x, y, t) => .55 * Math.sin(x * .0058 + y * .0031 - t * .85) + .30 * Math.sin(x * .013 - y * .008 - t * 1.55) + .22 * Math.sin(y * .011 + t * .6);
    let wall = null, sun = null, bits = [], last = 0, seenPulse = new WeakSet();

    // What each state wants: opening, flower, poppy, fluff, wilting, dryness, how many seeds have flown away
    const want = (a, G) => {
      const p = clamp(a.t / G.o.fade), kids = a.kids.length > 0;
      switch (a.st) {
        case 'queue': return { open: 0, fl: .42, po: 0, fu: 0, wi: 0, dry: 0, loss: 0, cup: 1 };
        case 'think': return { open: .24 + .10 * Math.sin(G.t * 1.5 + a.sd * 9), fl: kids ? .72 : .92, po: 0, fu: 0, wi: 0, dry: 0, loss: 0, cup: 0 };
        case 'tool': return { open: 1, fl: 1, po: 0, fu: 0, wi: 0, dry: 0, loss: 0, cup: 0 };
        case 'wait': return { open: 0, fl: .62, po: 0, fu: 0, wi: 0, dry: 0, loss: 0, cup: 1 };
        case 'ask': return { open: 1, fl: 0, po: 1, fu: 0, wi: 0, dry: 0, loss: 0, cup: 0 };
        case 'err': return { open: .8, fl: .92, po: 0, fu: 0, wi: 1, dry: .75, loss: 0, cup: 0 };
        case 'done': return { open: .5, fl: 0, po: 0, fu: 1, wi: 0, dry: .25 * p, loss: .5 * p * p, cup: 0 };
        case 'dark': return { open: 0, fl: 0, po: 0, fu: .82, wi: 0, dry: .85, loss: .86, cup: 0 };
        default: return { open: 0, fl: 0, po: 0, fu: .8, wi: 0, dry: 1, loss: 1, cup: 0 };
      }
    };
    const SPEED = { open: 2.1, fl: 2.4, po: 2.6, fu: 1.5, wi: 1.1, dry: .8, loss: 1.6, cup: 1.8 };

    return {
      resize(G) {
        K.size(Math.round(G.W * G.dpr), Math.round(G.H * G.dpr)); G.px = 1 / G.dpr; if (wall) { wall.free(); sun.free(); } wall = K.target(Math.ceil(G.W / 3), Math.ceil(G.H / 3)); sun = K.target(Math.ceil(G.W / 8), Math.ceil(G.H / 8));
        K.into(wall); gl.disable(gl.BLEND); pGround({ res: [G.W, G.H] }); K.full();
      },
      draw(c, G, S) {
        const t = G.t, dt = Math.min(.1, Math.max(0, t - last)); last = t; const z = G.cam.z, P = [], T = [], near = smooth(3.5, 8, 26 * z), u = { res: [G.W, G.H], px: G.px, t, sun: sun.t }, rich = S.A.length < 260;
        const dot = (x, y, r, col, al, hard, add, soft = .35) => P.push(x, y, r, 0, 7, hard ? 1 : 0, soft, add ? 1 : 0, col[0], col[1], col[2], al, 0, 1, 1, 0);
        const flow = new Map(); for (const q of S.pulses) flow.set(q.a, q);

        for (const a of S.A) {
          const w = want(a, G); if (!a.g) { a.g = { ...w, was: a.st, px: 0, py: 0 }; if (a.grow < 1) Object.assign(a.g, { fl: 0, open: 0, fu: 0 }); } const g = a.g;
          for (const k in SPEED) g[k] += (w[k] - g[k]) * (1 - Math.exp(-dt * SPEED[k] * (k === 'loss' && a.st === 'gone' ? .6 : 1)));
          if (g.was !== a.st) { g.burst = rich ? a.st : null; g.was = a.st; g.at = t; }
        }
        // Stems: the root is thicker, toward young ones thinner; for faded ones they dry out
        const curve = (a, e) => { const p = a.parent, u1 = 1 - e, L0 = Math.hypot(a.sx - p.sx, a.sy - p.sy) + .01, dx = lerp(a.qx - p.sx, a.sx - a.qx, e), dy = lerp(a.qy - p.sy, a.sy - a.qy, e), d = Math.hypot(dx, dy) || 1, o = Math.sin(e * Math.PI) * Math.sin(e * TAU * 1.15 + a.sd) * Math.min(L0 * .045, 6); return [u1 * u1 * p.sx + 2 * u1 * e * a.qx + e * e * a.sx - dy / d * o, u1 * u1 * p.sy + 2 * u1 * e * a.qy + e * e * a.sy + dx / d * o, Math.atan2(dy, dx), L0]; };
        for (const a of S.A) if (a.parent && !a.fork) {
          const e = Math.min(a.parent.askE || 0, a.askE || 0), dry = a.g.dry, w = (.42 + .30 * Math.pow(a.s.sub, lerp(.22, .44, smooth(.12, .9, z)))) * lerp(.8, 2.3, smooth(.12, 1, z)) * lerp(1, .6, dry) * smooth(0, .4, a.grow) + e * .7, q = flow.get(a), hl = 1 + a.hl * .9, lum = lerp(.55, 1, a.root ? a.root.lum : 1);
          const col = [lerp(lerp(.105, .13, dry), .60, e), lerp(lerp(.150, .100, dry), .060, e), lerp(lerp(.050, .060, dry), .022, e)].map((v) => v * hl * lum);
          T.push(a.parent.sx, a.parent.sy, a.sx, a.sy, a.qx, a.qy, w * 1.2, w * .9, ...col, 1 - (a.dis || 0), q && q.kind !== 'result' ? (q.dir > 0 ? q.p : 1 - q.p) : -1, q && q.kind !== 'result' ? 1.1 : 0, e, a.sd);
        }
        // Leaves: drawn first for everyone, so no flower ends up under someone else's leaf
        const leaf = (x, y, l, q, bend, saw, dry, col, al, sd, lum, wd) => { const h = l * .085 + 1; P.push(x + h * .8, y + h, l, q, 0, bend, saw, dry, 0, 0, 0, al * .62, sd, 1, wd, clamp(3.5 / l, .03, .16), x, y, l, q, 1, bend, saw, dry, col[0], col[1], col[2], al, sd, lum, wd, 0); };
        // Fork — the runner a strawberry sends out to start a new plant: thin, straw-colored, hanging in an arc above the ground. In the middle a young leaf
        const run = [], under = [];
        for (const a of S.A) if (a.fork) {
          const p = a.parent, dry = a.g.dry, up = smooth(0, .6, a.grow), v = (1 - (a.dis || 0)) * up, len = Math.hypot(a.sx - p.sx, a.sy - p.sy), hi = clamp(len * .16, 3, 30), w = lerp(.55, 1.55, smooth(.12, 1, z)), m = (1 + a.hl * .9) * lerp(.55, 1, a.root ? a.root.lum : 1), col = [.30, .27, .115].map((c) => c * lerp(1.9, 1.1, near)).map((c, i) => lerp(c, [.13, .10, .06][i], dry) * m);
          run.push(p.sx, p.sy, a.sx, a.sy, a.qx, a.qy, w * 1.15, w * .8, ...col, v, -1, 0, 0, a.sd); under.push(p.sx, p.sy, a.sx, a.sy, a.qx + hi * 1.25, a.qy + hi * 1.5, w * 1.3, w, 0, 0, 0, v * .8, -1, 0, 0, a.sd);
          if (a.rs < 11) continue; const [x, y, an] = curve(a, .52), l = Math.min(a.rs * .8, 15) * up * smooth(11, 15, a.rs), W = wind(a.wx || 0, a.wy || 0, t);
          for (const d of [-1, 1]) leaf(x, y, l, an + d * .95 + W * .1, d * .16, 0, dry, [.105 * m, .165 * m, .060 * m], v, .5 + d * .2, 1, 1.5);
        }
        for (const a of S.A.slice().sort((p, q) => q.depth - p.depth)) {
          const g = a.g, r = a.rs, al = 1 - Math.pow(a.dis || 0, 2), W = wind(a.wx || 0, a.wy || 0, t), kids = a.kids.length, rnd = mk(Math.round(a.sd * 1e3) + 5), lum = (1 + a.hl * .55 + a.flash * .35) * lerp(.55, 1, a.root ? a.root.lum : 1); g.W = W;
          if (a.hub) { const k = Math.max(r, 3) * 1.06 * smooth(0, .8, a.grow); dot(a.sx + k * .34, a.sy + k * .42, k * 1.18, [0, 0, 0], .55 * al, true, false, .45); P.push(a.sx, a.sy, k, 0, 9, smooth(.1, .5, a.heat), 0, 0, 1, 1, 1, al, a.sd % 1, lum, 0, 0); continue; }
          if (r > 3.2) {
            const n = kids ? 4 : 2, len = r * (kids ? 1.6 : 1.75) * lerp(1, .8, g.dry), base = a.sd * 5;
            for (let i = 0; i < n; i++) {
              const k = i / n, j = rnd(), up = smooth(k * .45, k * .45 + .55, a.grow), pop = up * (1 + .25 * Math.sin(up * Math.PI)), l = len * lerp(1, .72, k) * lerp(.92, 1.08, j) * pop; if (l < 1.5) continue;
              const q = base + i * GA + W * .075 * (1 + k) + Math.sin(t * 2.1 + i * 1.7 + a.sd) * .012, bend = (rnd() - .5) * .34 + W * .07 + g.dry * (j - .5) * .7, m = GREEN[(i + (a.sd * 10 | 0)) % 4], br = lerp(.78, 1.28, k) * lerp(.9, 1.1, rnd());
              leaf(a.sx, a.sy, l, q, bend, 0, g.dry * lerp(1, .8, j), m.map((v) => v * br), al, j, lum, 1.35);
            }
          } else { const m = lerp(.8, .4, g.dry); dot(a.sx, a.sy, r * 1.5, [.085 * m, .150 * m, .055 * m], al, true, false, .5); }
        }
        // Flowers
        const heads = S.A.filter((a) => !a.hub).sort((p, q) => (p.st === 'ask') - (q.st === 'ask'));
        for (const a of heads) {
          const g = a.g, r = a.rs, kids = a.kids.length, W = g.W, al = 1 - smooth(.35, 1, a.dis || 0), lum = (1 + a.hl * .35 + a.flash * .5) * lerp(.55, 1, a.root ? a.root.lum : 1), R = r * (kids ? 1.12 : 1.42), x = a.sx + W * r * .20, y = a.sy + Math.abs(W) * r * .05 - r * .06; g.px = x; g.py = y;
          const shade = (k, s) => dot(a.sx + r * .42, a.sy + r * .56, k, [0, 0, 0], .50 * s * al, true, false, .30);
          if (r < 3.2) { const c0 = g.po > .5 ? RED : g.fu > .5 ? SILVER.map((v) => v * lerp(.62, .22, g.loss)) : g.wi > .5 ? [.20, .06, .03] : GOLD.map((v, i) => lerp(v * lerp(.62, 1, g.open), GREEN[1][i] * 1.25, g.cup)); dot(x, y, r * (g.po > .5 ? 2.2 : lerp(1.35, .9, g.cup)), c0, al, true, false, .4); continue; }
          if (g.fl > .03 && g.fl * (1 - g.fu) > .02) { const k = R * g.fl * (1 - .55 * g.fu) * (kids && a.st === 'wait' ? .82 : 1), v = 1 - smooth(.45, .95, g.fu); shade(k * lerp(.62, 1.02, g.open), v); P.push(x, y, k, a.sd * 3 + W * .06, 2, g.open, g.wi, t * 2.2, ...GOLD, al * v, a.sd % 1, lum, g.cup, Math.sin(t * .8 + a.sd) * .5); }
          if (g.fu > .03) { const old = a.st === 'done' ? clamp(a.t / G.o.fade) : a.st === 'dark' || a.st === 'gone' ? 1 : 0, k = R * .86 * lerp(.35, 1.04, g.fu) * (1 + .015 * Math.sin(t * 1.3 + a.sd)); shade(k * .96, .55 * (1 - g.loss * .8) * g.fu); P.push(x, y, k, a.sd + W * .10, 4, g.loss, lerp(1, .42, smooth(.35, .9, g.loss)), 0, ...SILVER, al * smooth(0, .35, g.fu) * lerp(.92, .55, old), a.sd % 1, lum, 0, 0); }
          if (g.po > .02) {
            const pop = g.po * (1 + .22 * Math.sin(Math.min(1, g.po) * Math.PI)), k = Math.max(9, R * 1.5) * pop * (1 + .035 * Math.sin(t * 2.4)); dot(a.sx, a.sy, k * 2.5, [.42, .045, .010], .55 * g.po * al, false, true); shade(k * 1.02, 1);
            P.push(x, y, k, a.sd + W * .09 + Math.sin(t * 1.7) * .03, 3, .72 + .28 * Math.sin(t * 1.2 + 1) * .5 + .14, t * 2.6, 0, ...RED, al, a.sd % 1, 1.18 * lum, 0, 0);
          }
          // Events: petals fall, seeds fly off, pollen rises
          if (g.burst) {
            const st = g.burst, add = (n, f) => { for (let i = 0; i < n && bits.length < 420; i++) bits.push({ t: 0, x, y, ...f(i, Math.random, Math.random() * TAU) }); }; g.burst = null;
            if (r > 5 && st === 'done') add(8, (i, q, an) => ({ k: 6, s: R * lerp(.20, .32, q()), vx: Math.cos(an) * r * 1.5, vy: Math.sin(an) * r * 1.5, a: an, w: (q() - .5) * 5, d: lerp(2.2, 3.8, q()), c: GOLD, h: 1 }));
            if (r > 5 && st === 'err') add(4, (i, q, an) => ({ k: 6, s: R * .46, vx: Math.cos(an) * r * .8, vy: Math.sin(an) * r * .8, a: an, w: (q() - .5) * 2, d: 6, c: [.16, .06, .03], h: 1 }));
          }
          if (a.st === 'gone' && g.loss < .985 && r > 4 && Math.random() < dt * 5 && bits.length < 420) { const an = Math.random() * TAU; bits.push({ k: 5, t: 0, x: x + Math.cos(an) * R * .8, y: y + Math.sin(an) * R * .8, s: Math.max(3.5, R * .26), vx: 14 + Math.random() * 26, vy: (Math.random() - .6) * 22, a: an, w: (Math.random() - .5) * .8, d: lerp(4, 7, Math.random()), c: SILVER, h: 2 }); }
          if (a.st === 'done' && r > 7 && Math.random() < dt * .03 && bits.length < 300) { const an = Math.random() * TAU; bits.push({ k: 5, t: 0, x: x + Math.cos(an) * R * .9, y: y + Math.sin(an) * R * .9, s: R * .24, vx: 8, vy: -4, a: an, w: .3, d: 7, c: SILVER, h: 2 }); }
        }
        // The result to the parent is carried by a bee
        for (const q of S.pulses) if (q.kind === 'result' && q.a.parent && q.a.rs > 5) { const e = q.dir > 0 ? q.p : 1 - q.p, [x, y] = curve(q.a, e), [x2, y2] = curve(q.a, clamp(e - .03 * q.dir * -1 * -1)), k = clamp(9 + z * 7, 9, 17), hx = x + Math.sin(t * 5 + q.a.sd) * 5, hy = y + Math.cos(t * 4.2 + q.a.sd) * 5, an = Math.atan2(y2 - y, x2 - x) + Math.sin(t * 6) * .18, v = smooth(0, .08, q.p) * smooth(1, .94, q.p); dot(hx + 9, hy + 13, k * .55, [0, 0, 0], .42 * v, true, false, .1); P.push(hx, hy, k, an, 8, 0, 0, 0, 1, 1, 1, v, q.a.sd % 1, 1, 0, 0); }
        // Particles fly on the same wind
        for (const b of bits) {
          b.t += dt / b.d; const W = wind(b.x, b.y, t), f = Math.exp(-dt * 1.5); b.vx = b.vx * f + (W * 16 + 13) * b.h * dt; b.vy = b.vy * f + (b.k === 6 ? 5 : -4 + W * 6) * dt * b.h; b.x += b.vx * dt * (b.k === 6 ? smooth(1, .6, b.t) : 1); b.y += b.vy * dt * (b.k === 6 ? smooth(1, .6, b.t) : 1); b.a += b.w * dt * (1 - b.t);
          const v = smooth(0, .08, b.t) * smooth(1, .72, b.t); if (b.k === 7) { dot(b.x, b.y, b.s * 2.2, b.c, v * .9, false, false); continue; }
          const lift = b.k === 6 ? (1 - b.t) * 5 : 12; if (b.k === 6) dot(b.x + lift * .7, b.y + lift, b.s * .55, [0, 0, 0], .34 * v, true, false, .1); P.push(b.x, b.y, b.s, b.a, b.k, b.k === 6 ? Math.cos(b.a * 2.3 + b.t * 7 * (1 - b.t)) : 0, 0, 0, ...b.c, v, .4, 1, 0, 0);
        }
        bits = bits.filter((b) => b.t < 1);

        K.into(sun); gl.disable(gl.BLEND); pSun({ res: [G.W, G.H], t }); K.full();
        K.begin(); gl.disable(gl.BLEND); pCopy({ src: wall.t, sun: sun.t }); K.full(); K.blend();
        pStemSh({ ...u, sh: 1 }); if (z > .3) bStem(T); bStem(under); pStem({ ...u, sh: 0 }); bStem(T); bStem(run); pPlant(u); bPlant(P);
        K.end({ t, res: [K.cv.width, K.cv.height], bloom: .055, haze: 0, expo: 1.55, vig: .34, sat: 1.06, spread: .7 }); c.drawImage(K.cv, 0, 0, G.W, G.H);
      },
    };
  };

  vigil.graph(document.querySelector('canvas'), painter, { dpr: 1.6 });
})();
