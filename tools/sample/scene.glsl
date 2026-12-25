#version 330
// A night harbour, looped over `T` from 0 to 1. Output is light in nits / 10000 encoded with PQ, BT.2020.
uniform vec2 R; uniform float T; uniform sampler2D words, chart; in vec2 uv; out vec4 o;
#define TAU 6.2831853
float h1(float n){return fract(sin(n*127.1)*43758.5453);}
float h2(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float n2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h2(i),h2(i+vec2(1,0)),f.x),mix(h2(i+vec2(0,1)),h2(i+vec2(1,1)),f.x),f.y);}
float fbm(vec2 p){float s=0.,a=.5;for(int i=0;i<5;i++){s+=a*n2(p);p=p*2.03+7.1;a*=.5;}return s;}
float cam=0.;
// One layer of buildings: returns colour, alpha.
vec4 town(vec2 p,float seed,float scale,float base,float hgt,float lit){
  float x=p.x*scale+seed*31., id=floor(x), f=fract(x);
  float h=base+hgt*(.35+.65*h1(id+seed*17.));
  float roof=step(p.y,h)*step(.04,f)*step(f,.96);
  // antenna
  float ant=step(abs(f-.5),.012)*step(p.y,h+hgt*.35)*step(.6,h1(id*3.1+seed));
  vec2 w=vec2(f*7.,(p.y-base)*scale*7.*1.15); vec2 wi=floor(w), wf=fract(w);
  float on=step(1.-lit,h2(wi+id*13.7+seed)); 
  float pane=smoothstep(.18,.24,wf.x)*smoothstep(.82,.76,wf.x)*smoothstep(.2,.27,wf.y)*smoothstep(.85,.78,wf.y);
  pane*=1.-.55*step(.47,wf.x)*step(wf.x,.53);
  vec3 tint=mix(vec3(1.,.62,.28),vec3(.6,.82,1.),step(.78,h2(wi*1.7+id)));
  vec3 wall=vec3(.0035,.0045,.008)*(1.+.8*fbm(p*vec2(40.,160.)));
  vec3 c=wall+tint*pane*on*(.10+.75*pow(h2(wi+3.),2.))*step(f,.92)*step(.08,f)*step(p.y,h-.012);
  return vec4(mix(vec3(.004),c,roof),max(roof,ant));
}
vec3 sign(vec2 p,vec2 at,vec2 size,float row,vec3 col,float power){
  vec2 q=(p-at)/size; vec3 c=vec3(0);
  if(q.x>0.&&q.x<1.&&q.y>0.&&q.y<1.){float t=texture(words,vec2(q.x,(row+1.-q.y)/8.)).r;c+=col*t*power;}
  vec2 d=max(abs(p-at-size*.5)-size*.42,0.); c+=col*power*.03*exp(-length(d)*20.); return c;
}
vec3 lamp(vec2 p,vec2 at,vec3 col,float power){float d=length(p-at);return col*(power*smoothstep(.0085,.006,d)+power*.05*exp(-d*70.)+power*.004*exp(-d*13.));}
vec3 world(vec2 p){
  float drift=.035*sin(TAU*T);
  vec3 c=mix(vec3(.016,.008,.022),vec3(.0010,.0018,.0065),smoothstep(.38,1.02,p.y));
  c+=vec3(.22,.075,.03)*exp(-abs(p.y-.40)*9.)*.45;
  c+=vec3(.05,.03,.06)*fbm(vec2(p.x*2.2+drift*2.+T*0.,p.y*5.))*smoothstep(.95,.5,p.y);
  vec2 m=p-vec2(1.12,.86); c+=vec3(.75,.85,1.)*(1.5*smoothstep(.034,.0325,length(m))*(.25+1.1*fbm(m*38.+2.))+.05*exp(-length(m)*9.));
  vec2 sp=p*vec2(210.); float st=h2(floor(sp)); c+=vec3(.8,.9,1.)*step(.9986,st)*smoothstep(.5,.0,length(fract(sp)-.5))*smoothstep(.5,.7,p.y)*(1.+2.*fract(st*999.));
  vec4 t=town(p+vec2(drift*.5,0),1.,9.,.40,.22,.35); c=mix(c,t.rgb*.55+vec3(.007,.004,.009),t.a);
  t=town(p+vec2(drift,0),2.,6.,.40,.30,.45); c=mix(c,t.rgb,t.a);
  vec2 q=p+vec2(drift*1.6,0);
  t=town(q,5.,3.4,.385,.24,.5); c=mix(c,t.rgb*1.1,t.a);
  // Panels behind the signs, so the letters stand on black.
  for(int i=0;i<3;i++){ vec4 b=i==0?vec4(.09,.515,.32,.09):i==1?vec4(.61,.462,.36,.096):vec4(1.09,.548,.26,.058); vec2 e=q-b.xy; vec2 d2=min(e,b.zw-e);
    float in_=smoothstep(.0,.0012,min(d2.x,d2.y)); float edge=in_*smoothstep(.0042,.003,min(d2.x,d2.y)); c=mix(c,vec3(.0012),in_); c+=vec3(.05,.05,.06)*edge; }
  c+=sign(q,vec2(.10,.545),vec2(.30,.052),0.,vec3(1.,.02,.05),2.6);
  c+=sign(q,vec2(.62,.50),vec2(.34,.050),1.,vec3(.02,.16,1.),4.2);
  c+=sign(q,vec2(1.10,.555),vec2(.24,.044),2.,vec3(.02,1.,.20),1.6);
  c+=sign(q,vec2(.63,.470),vec2(.30,.021),3.,vec3(1.,.03,.42),1.4);
  c+=sign(q,vec2(.105,.522),vec2(.27,.019),4.,vec3(.06,.28,1.),2.2);
  return c;
}
void main(){
  vec2 p=vec2(uv.x*R.x/R.y,uv.y); vec3 c; float shore=.372;
  if(p.y>shore) c=world(p); else {
    // Water: the town upside down, broken by waves that travel a whole number of times round the loop.
    float d=(shore-p.y); float per=.02/(d+.02);
    float w=sin(d*per*900.+TAU*T*3.)*.35+n2(vec2(p.x*38.+4.*sin(TAU*T),d*420.*per+3.*cos(TAU*T)))-.5;
    vec2 r=vec2(p.x+w*(.004+d*.055),shore+d*1.15+abs(w)*.012);
    c=world(r)*vec3(.50,.56,.64)*(.75-.6*d)+vec3(.002,.004,.007);
    c+=world(vec2(r.x,r.y+.02))*.16;
  }
  float drift=.035*sin(TAU*T);
  // The quay with its lamps and rail, nearer and so quicker.
  vec2 k=p+vec2(drift*3.2,0);
  for(int i=-1;i<5;i++){float x=float(i)*.42+.17; float post=step(abs(k.x-x),.0036)*step(.13,k.y)*step(k.y,.452);
    c=mix(c,vec3(.006,.006,.008)+vec3(.12,.07,.03)*exp(-(.452-k.y)*18.),post);
    c+=lamp(k,vec2(x,.463),vec3(1.,.60,.24),14.);
    float beam=smoothstep(.17,.0,abs(k.x-x)-(.463-k.y)*.35)*step(k.y,.463)*step(.13,k.y); c+=vec3(1.,.6,.25)*.010*beam;}
  float quay=.150+.004*fbm(vec2(k.x*12.,1.)); 
  if(k.y<quay){ vec2 g=vec2(k.x/(k.y+.42),1./(k.y+.42)); vec2 b=vec2(g.x*16.+.5*mod(floor(g.y*34.),2.),g.y*34.); vec2 f=fract(b);
    float stone=smoothstep(.02,.08,f.x)*smoothstep(.04,.14,f.y); float tone=.5+.7*h2(floor(b))+.5*fbm(k*90.);
    float pool=0.; for(int i=-1;i<5;i++){float x=float(i)*.42+.17; pool+=exp(-pow((k.x-x)*7.,2.)-pow((k.y-.115)*17.,2.));}
    c=vec3(.040,.032,.030)*stone*tone*(.18+3.4*pool)*vec3(1.,.72,.46)+vec3(.002);
    float wet=smoothstep(.52,.62,fbm(k*vec2(5.,14.)+3.)); c+=wet*world(vec2(p.x,.744-p.y*.9))*.32; }
  float rail=step(abs(k.y-.232),.0022)+step(abs(k.y-.190),.0013)+step(abs(fract(k.x*24.)-.5),.028)*step(k.y,.232)*step(.147,k.y);
  c=mix(c,vec3(.010,.009,.011)+vec3(.03,.018,.008),min(rail,1.));
  // Grass in front, in the wind.
  vec2 g=p+vec2(drift*6.,0);
  for(int l=0;l<4;l++){float s=float(l); float dens=88.-s*13.; float x=g.x*dens+s*13.7;
    for(int j=-2;j<=2;j++){float id=floor(x)+float(j); float r=h1(id+s*71.); float len=(.050+.105*r)*(1.+s*.18)*smoothstep(.0,.9,.35+.65*n2(vec2(id*.05,s)));
      float up=g.y/len; if(up<1.){ float sway=(.9*sin(TAU*(T+r)+id*.09)+.5*sin(TAU*2.*T+id*.21))*up*up*.55+(r-.5)*1.5*up; float cx=id+.5+sway; float wd=(.17+.10*r)*(1.-up);
        float a=smoothstep(wd,wd-.09,abs(x-cx)); vec3 gc=mix(vec3(.006,.018,.007),vec3(.055,.120,.026),up)*(.4+.9*r); gc+=vec3(.22,.12,.035)*pow(up,3.)*r*.55; c=mix(c,gc,a);} } }
  // Rain, falling a whole number of times.
  for(int l=0;l<3;l++){float s=float(l)+1.; vec2 a=vec2(p.x*(34.+22.*s)+p.y*3.,p.y*(1.6+s*.8)); float col=floor(a.x); float y=fract(a.y+h1(col+s*9.)+T*(2.+s)); float d=smoothstep(.5,.35,abs(fract(a.x)-.5)*3.2/s*1.6)*smoothstep(.0,.03,y)*smoothstep(.13,.04,y)*step(.62,h1(col*1.7+s)); c+=vec3(.10,.115,.15)*d*.22;}
  // The game's map, on whole pixels: it stays where it is.
  vec2 spot=gl_FragCoord.xy-vec2(72.,R.y-150.-420.);
  if(spot.x>=0.&&spot.x<420.&&spot.y>=0.&&spot.y<420.){ vec4 m=texelFetch(chart,ivec2(spot),0); c=mix(c,pow(m.rgb,vec3(2.2))*.75,m.a); }
  c*=1.9; // 1 is 203 nits, paper white
  // Lamps are allowed to be lamps: up to 1,000 nits.
  c=c/(1.+max(max(c.r,c.g),c.b)/22.); c=min(c,vec3(4.93));
  const mat3 wide=mat3(.6274,.0691,.0164,.3293,.9195,.0880,.0433,.0114,.8956);
  vec3 L=max(wide*c,0.)*203./10000.; vec3 q=pow(L,vec3(.1593017578125)); vec3 e=pow((.8359375+18.8515625*q)/(1.+18.6875*q),vec3(78.84375));
  o=vec4(e,1.);
}
