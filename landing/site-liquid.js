// Start time, memory and disk size as liquid, drawn to scale. Three scenes, each on one WebGL canvas:
// a race (length is time), vials (height is memory, since both are the same width) and drops (volume is size on
// disk). Each runs at the same rate for Bloodscape and Chrome. They draw only while they are on screen.
(() => {
  'use strict';
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

  const LIGHT = `
    precision highp float;
    uniform vec2 R, V;   // pixels, and half the view in scene units
    uniform float T, X;  // seconds, and how far each half's centre is from the middle
    const vec3 FW = vec3(0.,-.2079,-.9781), UP = vec3(0.,.9781,-.2079);
    float box(vec3 r, vec3 c, vec3 u, vec2 s) {
      float f = dot(r,c);
      if (f<=.05) return 0.;
      vec2 q = abs(vec2(dot(r,u),dot(r,cross(c,u))))/f;
      return smoothstep(s.x+.035,s.x-.02,q.x)*smoothstep(s.y+.05,s.y-.03,q.y);
    }
    // A dark room with a tall lamp at the upper left, a thin lamp at the right and one above and behind.
    vec3 env(vec3 r) {
      vec3 c = vec3(.004,.001,.002)+vec3(.030,.003,.006)*smoothstep(-.1,-.9,r.y);
      vec3 k = normalize(vec3(-.80,.52,.24)), u = normalize(vec3(.29,.0,.96));
      vec2 q = vec2(dot(r,u),dot(r,cross(k,u)))/max(dot(r,k),.05);
      c += vec3(3.6,3.0,2.7)*box(r,k,u,vec2(.15,.46))*(.45+.55*smoothstep(-.5,.5,q.y));
      c += vec3(1.5,.62,.52)*box(r,normalize(vec3(.92,-.06,-.22)),normalize(vec3(.23,.0,.97)),vec2(.035,.72));
      c += vec3(.55,.36,.33)*box(r,normalize(vec3(.16,.86,-.48)),vec3(1.,0.,0.),vec2(.62,.05));
      return c;
    }
    // What polished chrome sees: a dark studio, light only along the horizon, with a big lamp overhead and
    // three tall ones around it. The hard edges between them are what makes it a mirror.
    vec3 chrome(vec3 r) {
      float y = r.y+.012*sin(5.*r.x+1.);
      vec2 h = r.xz/max(length(r.xz),.001);
      float round_ = .30+.70*smoothstep(.0,.85,abs(h.x)), tall = smoothstep(.80,.62,abs(r.y));
      vec3 sky = mix(vec3(.60,.585,.58),vec3(.026,.025,.029),smoothstep(.0,.30,y));
      vec3 ground = vec3(.007)+vec3(.33,.325,.325)*round_*smoothstep(-.05,-.34,y)*smoothstep(-1.02,-.40,y);
      vec3 c = mix(ground,sky,smoothstep(-.010,.010,y));
      c += vec3(.95,.92,.90)*box(r,normalize(vec3(0.,.80,.60)),vec3(1.,0.,0.),vec2(.42,.08));
      float a = dot(h,vec2(-.80,.60)), b = dot(h,vec2(.94,.34)), d = dot(h,vec2(-.78,-.626));
      c += tall*(vec3(.80,.78,.77)*smoothstep(.965,.985,a)*(.35+.65*smoothstep(.96,1.,a))+vec3(.42,.41,.40)*smoothstep(.990,.996,b)+vec3(.16,.155,.15)*smoothstep(.955,.985,d));
      return c;
    }
    vec3 tone(vec3 c) { c = c/(1.+c*.32); return pow(max(c,0.),vec3(1./2.2)); }
    float hash(vec2 p) { vec3 q=fract(vec3(p.xyx)*.1031); q+=dot(q,q.yzx+33.33); return fract((q.x+q.y)*q.z); }
  `;

  const VIALS = LIGHT+`
    uniform vec4 S[2];   // level, tilt x, tilt z, ripple
    uniform float P[2];  // radius of the stream
    const float H = 2.1, RI = .47, RO = .53, TICK = .4375;  // TICK is one line on the glass
    float cyl(vec3 p, float r, float a, float b, float k) {
      vec2 d = vec2(length(p.xz)-r+k,abs(p.y-.5*(a+b))-.5*(b-a)+k);
      return min(max(d.x,d.y),0.)+length(max(d,0.))-k;
    }
    float surf(vec2 q, vec4 s) {
      float r = length(q);
      return s.x+dot(s.yz,q)*(1.-.35*r*r)+s.w*.05*cos(15.*r-11.*T)*exp(-1.7*r)
        +.006*sin(5.*q.x+1.7*T)*sin(4.*q.y-1.3*T)+.035*smoothstep(RI-.1,RI,r);
    }
    float smin(float a, float b, float k) { float h=max(k-abs(a-b),0.)/k; return min(a,b)-h*h*k*.25; }
    float body(vec3 p, vec4 s, float pour) {
      float d = max(cyl(p,RI,0.,H+1.,.07),(p.y-surf(p.xz,s))*.82);
      if (pour>.001) {
        float w = pour*(1.+.16*sin(9.*p.y+17.*T))*(1.-.12*p.y);
        vec2 c = p.xz-vec2(.02*sin(5.*p.y+9.*T),0.);
        d = smin(d,max(length(c)-w,s.x-.1-p.y)*.8,.13);
      }
      return d;
    }
    vec4 vial(vec3 ro, vec4 s, float pour, vec3 deep, vec3 edge) {
      vec2 g0 = (ro+FW*((-.07-ro.y)/FW.y)).xz-vec2(.24,.12);
      float pool = exp(-dot(g0*vec2(2.7,1.7),g0*vec2(2.7,1.7))*1.6)*clamp(s.x*2.4,0.,1.)*smoothstep(X,X-.22,ro.x);
      vec4 col = vec4(edge*.9,pool*.42*step(.01,s.x));
      if (abs(ro.x)>RO+.02) return col;
      // Rays run straight, so x stays the same all the way.
      float t = 3., d; bool hit = false;
      for (int i=0;i<72;i++) {
        d = body(ro+FW*t,s,pour);
        if (d<.0015) { hit = true; break; }
        t += d; if (t>8.) break;
      }
      if (hit) {
        vec3 p = ro+FW*t; vec2 e = vec2(.004,0.);
        vec3 n = normalize(vec3(body(p+e.xyy,s,pour)-body(p-e.xyy,s,pour),body(p+e.yxy,s,pour)-body(p-e.yxy,s,pour),body(p+e.yyx,s,pour)-body(p-e.yyx,s,pour)));
        float b = clamp(abs(p.x)/RI,0.,1.), ndv = max(dot(n,-FW),0.), top = smoothstep(.45,.85,n.y);
        float depth = max(0.,surf(p.xz,s)-p.y);
        float r = length(p.xz)/RI;
        // Lit from the upper left, so the far right side glows and the middle stays dark.
        vec3 c = deep+edge*(.50*exp(-pow((p.x/RI-.66)*3.6,2.))+.05*exp(-pow((p.x/RI+.78)*6.,2.)));
        c += edge*.34*exp(-pow((p.x/RI-.42)*3.,2.))*exp(-p.y*5.);
        c += edge*.42*exp(-depth*20.)*(1.-top);
        c *= 1.-.55*pow(b,10.);
        vec3 lid = edge*(.07+.20*smoothstep(-.5,1.,(p.x-p.z)/RI)+.62*smoothstep(.86,.99,r));
        c = mix(c,lid,top);
        float f = .03+.97*pow(1.-ndv,5.);
        c += env(reflect(FW,n))*(f*.9+.03)*(.25+.75*top);
        if (p.y>s.x+.09) c = deep*1.3+edge*(.5*pow(clamp(n.x*.5+.5,0.,1.),3.)+.12)+vec3(1.5,1.2,1.1)*smoothstep(.93,.99,dot(n,normalize(vec3(-.5,.1,.86))));
        if (deep.g>.005) {
          c = chrome(reflect(FW,n));
          // Where the side meets the top, the measured normal is a mix of both, and a mirror shows that as dirt.
          float rim = smoothstep(.11,.05,abs(surf(p.xz,s)-p.y))*step(p.y,s.x+.2);
          vec2 q = p.xz*.78; // short of the wall, where the liquid climbs the glass
          vec3 lid = normalize(vec3(surf(q-e.xy,s)-surf(q+e.xy,s),2.*e.x,surf(q-e.yx,s)-surf(q+e.yx,s)));
          c = mix(c,mix(chrome(reflect(FW,normalize(vec3(p.x,0.,p.z)))),chrome(reflect(FW,lid)),top),rim);
          c *= 1.-.45*pow(b,8.)*(1.-top);
        }
        col = vec4(c,1.);
      }
      // The glass in front of it.
      vec3 g = vec3(0.);
      t = 3.; hit = false;
      for (int i=0;i<40;i++) { d = cyl(ro+FW*t,RO,-.07,H,.05); if (d<.002) { hit=true; break; } t+=d; if (t>8.) break; }
      if (hit) {
        vec3 p = ro+FW*t;
        vec3 n = p.y>H-.03 ? vec3(0.,1.,0.) : normalize(vec3(p.x,0.,p.z));
        if (p.y<H-.03) {
          float x = p.x/RO, b = abs(x), fade = smoothstep(-.02,.12,p.y)*smoothstep(H-.05,H-.2,p.y);
          g += vec3(1.25,1.08,1.0)*.42*smoothstep(.055,.02,abs(x+.70))*fade*(.55+.45*smoothstep(.2,1.9,p.y));
          g += vec3(1.,.8,.75)*.10*smoothstep(.02,.005,abs(x+.56))*fade;
          g += vec3(1.1,.62,.55)*.26*smoothstep(.03,.008,abs(x-.84))*fade;
          g += vec3(.5,.36,.35)*(.0025+.42*pow(b,16.));
          float y = p.y/TICK, k = abs(fract(y+.5)-.5)*TICK, arc = p.x/RO;
          if (y>.5 && y<4.5) g += vec3(.95,.84,.76)*.55*smoothstep(.009,.003,k)*smoothstep(.40,.43,arc)*smoothstep(.80,.77,arc);
        }
      }
      float tp = (H-ro.y)/FW.y; vec2 q = (ro+FW*tp).xz;
      g += vec3(.75,.6,.56)*.55*smoothstep(.038,.006,abs(length(q)-.505))*(.55+.45*smoothstep(-.3,.5,q.y-q.x));
      tp = (-.05-ro.y)/FW.y; q = (ro+FW*tp).xz;
      g += vec3(.6,.42,.4)*.22*smoothstep(.05,.0,abs(length(q)-.49))*step(0.,q.y);
      float ga = clamp(max(g.r,max(g.g,g.b))*1.3,0.,1.), a = max(col.a,ga);
      // Behind bare glass there is only the light it catches.
      col.rgb = col.a>.99 ? col.rgb+g : (col.rgb*col.a+g)/max(a,.001);
      col.a = a;
      return col;
    }
    void main() {
      vec2 u = (2.*gl_FragCoord.xy/R-1.)*V;
      float side = u.x<0. ? -1. : 1.;
      vec3 ro = vec3(u.x-side*X,0.,0.)+UP*(u.y+1.02)-FW*5.;
      vec4 c = u.x<0. ? vial(ro,S[0],P[0],vec3(.050,.0002,.002),vec3(.86,.006,.016)) : vial(ro,S[1],P[1],vec3(.014,.0105,.011),vec3(.25,.20,.19));
      gl_FragColor = vec4(tone(c.rgb)*c.a+(hash(gl_FragCoord.xy)-.5)/255.*c.a,c.a);
    }
  `;

  const DROPS = LIGHT+`
    uniform vec4 S[2];   // radius, wobble, offset x, offset y
    float blob(vec3 p, vec4 s, float k) {
      float r = s.x; vec3 q = p/max(r,.01);
      float w = sin(2.1*q.x+1.3*T+k)*sin(2.4*q.y-1.1*T)*sin(1.9*q.z+.9*T+k)
        +.55*(q.y*q.y-.5*(q.x*q.x+q.z*q.z))*sin(2.3*T+k*2.)
        +.4*q.x*q.y*sin(1.7*T+k);
      return (length(p)-r*(1.+s.y*w))*.72;
    }
    vec4 drop(vec3 ro, vec4 s, float k, vec3 deep, vec3 edge, float clear) {
      ro -= vec3(s.z,0.,0.)+UP*s.w;
      float reach = s.x*(1.12+1.6*s.y), px = 2.*V.y/R.y;
      vec2 c2 = vec2(ro.x,dot(ro,UP));
      if (s.x<.01 || dot(c2,c2)>reach*reach) return vec4(0.);
      float t = 5.-reach-.05, d, near = 9.; bool hit = false;
      for (int i=0;i<80;i++) {
        d = blob(ro+FW*t,s,k); near = min(near,d);
        if (d<.0012) { hit = true; break; }
        t += d; if (t>5.+reach) break;
      }
      if (!hit) return vec4(0.,0.,0.,0.);
      vec3 p = ro+FW*t; vec2 e = vec2(.004,0.);
      vec3 n = normalize(vec3(blob(p+e.xyy,s,k)-blob(p-e.xyy,s,k),blob(p+e.yxy,s,k)-blob(p-e.yxy,s,k),blob(p+e.yyx,s,k)-blob(p-e.yyx,s,k)));
      float ndv = max(dot(n,-FW),0.), f = .025+.975*pow(1.-ndv,5.);
      // Light enters at the upper left, crosses the drop and gathers inside the lower right edge.
      vec3 rf = refract(FW,n,1./1.36);
      float far = max(dot(n,normalize(vec3(.60,-.62,.50))),0.);
      float gather = pow(far,3.2)*smoothstep(.0,.32,ndv);
      float ring = pow(max(dot(normalize(rf-n*.55),normalize(vec3(-.46,.52,-.72))),0.),18.);
      vec3 c = deep*(.55+.9*(1.-ndv))+edge*(gather*.95+ring*.5)*clear+edge*.06*pow(1.-ndv,1.5);
      c += edge*.35*clear*pow(far,14.);
      c += env(reflect(FW,n))*(f+.035);
      float a = smoothstep(0.,1.,clamp(ndv/(px*7./s.x+.02),0.,1.));
      if (clear<.9) c = chrome(reflect(FW,n));
      return vec4(c,a);
    }
    void main() {
      vec2 u = (2.*gl_FragCoord.xy/R-1.)*V;
      float side = u.x<0. ? -1. : 1.;
      vec3 ro = UP*u.y+vec3(u.x,0.,0.)-FW*5.;
      vec4 a = drop(ro+vec3(X,0.,0.),S[0],0.,vec3(.075,.0005,.004),vec3(1.05,.014,.026),1.);
      vec4 b = drop(ro-vec3(X,0.,0.),S[1],2.4,vec3(.026,.020,.021),vec3(.27,.215,.205),.8);
      vec4 c = a.a>0. ? a : b;
      gl_FragColor = vec4(tone(c.rgb)*c.a+(hash(gl_FragCoord.xy)-.5)/255.*c.a,c.a);
    }
  `;

  // The race is laid out in pixels, where the page keeps room for it.
  const RACE = LIGHT+`
    uniform vec4 D;  // drops: top, width and height of a cell, columns
    uniform vec4 B;  // bar: middle, radius, length, waves
    uniform float C; // seconds since the start
    float smin(float a, float b, float k) { float h=max(k-abs(a-b),0.)/k; return min(a,b)-h*h*k*.25; }
    // A drop that has just let go: a ball with what is left of its neck.
    float pear(vec3 p, float s) {
      p = vec3(p.x/(1.+.6*s),(p.y+s)/(1.-s),p.z/(1.+.6*s));
      float y = clamp(p.y,0.,1.62);
      return smin(length(p)-1.,length(p-vec3(0.,y,0.))-mix(.66,.05,y/1.62),.6)*.72;
    }
    // A run of liquid with a heavy front. Waves travel back from it.
    float run(vec3 p, float len) {
      // Both ends round off without an edge. A mirror would show it.
      float o = len-.98-p.x, x = len-.98-.5*(o+sqrt(o*o+.03));
      o = x-.7; x = .7+.5*(o+sqrt(o*o+.03));
      float back = len-x;
      float tip = back-.98;
      float r = .60+.36*exp(-tip*tip*.20)+B.w*.10*sin(2.3*back+9.*T)*exp(-back*.10)*smoothstep(0.,1.6,tip)
        +.045*sin(.41*x-.55*T)+.028*sin(1.13*x+.8*T);
      return (length(p-vec3(x,.03*sin(.6*x+.9*T),0.))-r)*.8;
    }
    float map(vec3 p, float bar, float s) { return bar>.5 ? run(p,s) : pear(p,s); }
    vec4 liquid(vec3 ro, float bar, float s, float px, vec3 deep, vec3 edge) {
      float t = 2.6, d; bool hit = false;
      for (int i=0;i<64;i++) {
        d = map(ro+FW*t,bar,s);
        if (d<.002) { hit = true; break; }
        t += d; if (t>7.4) break;
      }
      if (!hit) return vec4(0.);
      vec3 p = ro+FW*t; vec2 e = vec2(.006,0.);
      vec3 n = normalize(vec3(map(p+e.xyy,bar,s)-map(p-e.xyy,bar,s),map(p+e.yxy,bar,s)-map(p-e.yxy,bar,s),map(p+e.yyx,bar,s)-map(p-e.yyx,bar,s)));
      float ndv = max(dot(n,-FW),0.), f = .025+.975*pow(1.-ndv,5.);
      // Light gathers inside the edge that is away from the lamp.
      float far = max(dot(n,normalize(vec3(.60,-.62,.50))),0.), a = smoothstep(0.,1.,clamp(ndv/(px*7.+.02),0.,1.));
      vec3 r = reflect(FW,n);
      if (bar>.5) return vec4(chrome(r),a);
      vec3 c = deep*(.55+.9*(1.-ndv))+edge*(pow(far,3.2)*smoothstep(0.,.32,ndv)+.3*pow(far,14.)+.06*pow(1.-ndv,1.5));
      c += env(r)*(f+.035);
      return vec4(c,a);
    }
    vec4 shade(vec2 at) {
      float dot1 = 2.*V.y/R.y; // one pixel of the canvas
      vec4 c = vec4(0.);
      if (abs(at.y-B.x)<B.y*1.5 && at.x<B.z+3. && B.z>1.) {
        vec3 ro = vec3(at.x/B.y,0.,0.)+UP*((B.x-at.y)/B.y)-FW*5.;
        c = liquid(ro,1.,B.z/B.y,dot1/B.y,vec3(.026,.020,.021),vec3(.27,.215,.205));
      } else if (at.y<D.x+D.z*ceil(23./D.w)) {
        float col = floor(at.x/D.y), row = D.w>22.5 ? 0. : max(0.,floor((at.y-D.x)/D.z)), id = col+row*D.w;
        float age = C-.12*(id+1.);
        if (id<22.5 && age>0.) {
          float size = min(11.,D.y*.36), up = 1.-min(age/.17,1.), b = max(age-.17,0.);
          vec2 mid = vec2((col+.5)*D.y,D.x+row*D.z+D.z-size*1.12-(1.-(1.-up)*(1.-up))*(D.w>22.5?30.:6.));
          vec3 ro = vec3((at.x-mid.x)/size,0.,0.)+UP*((mid.y-at.y)/size)-FW*5.;
          if (abs(at.x-mid.x)<size*1.4) {
            float squash = .20*exp(-6.5*b)*sin(23.*b)-.10*up+.012*sin(1.7*T+id*2.1);
            // Only the first one is a start that happened. The others are there to count.
            c = id<.5 ? liquid(ro,0.,squash,dot1/size,vec3(.075,.0005,.004),vec3(1.05,.014,.026))
              : liquid(ro,0.,squash,dot1/size,vec3(.022),vec3(.26));
            c.a *= min(age/.1,1.)*(id<.5 ? 1. : .36);
          }
        }
      }
      return vec4(tone(c.rgb)*c.a,c.a);
    }
    void main() {
      // Four samples a pixel: the reflections are thinner than that.
      vec4 c = vec4(0.);
      for (int i=0;i<4;i++) {
        vec2 o = i==0 ? vec2(-.125,-.375) : i==1 ? vec2(.375,-.125) : i==2 ? vec2(.125,.375) : vec2(-.375,.125);
        c += .25*shade(vec2(gl_FragCoord.x+o.x,R.y-gl_FragCoord.y-o.y)/R*V*2.);
      }
      gl_FragColor = vec4(c.rgb+(hash(gl_FragCoord.xy)-.5)/255.*c.a,c.a);
    }
  `;

  // Counts a number up beside its liquid.
  const say = (el,v) => { const s = String(Math.round(v)); if (el.textContent!==s) el.textContent = s; };

  function scene(card, frag, view, make) {
    const canvas = card.querySelector('canvas');
    const gl = canvas.getContext('webgl',{alpha:true,premultipliedAlpha:true,antialias:false,powerPreference:'low-power'});
    if (!gl) return;
    const prog = gl.createProgram();
    for (const [type,src] of [[gl.VERTEX_SHADER,'attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}'],[gl.FRAGMENT_SHADER,frag]]) {
      const sh = gl.createShader(type);
      gl.shaderSource(sh,src);
      gl.compileShader(sh);
      if (!gl.getShaderParameter(sh,gl.COMPILE_STATUS)) { console.error(gl.getShaderInfoLog(sh)); return; }
      gl.attachShader(prog,sh);
    }
    gl.bindAttribLocation(prog,0,'a');
    gl.linkProgram(prog);
    if (!gl.getProgramParameter(prog,gl.LINK_STATUS)) { console.error(gl.getProgramInfoLog(prog)); return; }
    gl.useProgram(prog);
    gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0,2,gl.FLOAT,false,0,0);
    const at = name => gl.getUniformLocation(prog,name);
    const sim = make(gl,at,[...card.querySelectorAll('strong')]);
    const uR = at('R'), uV = at('V'), uT = at('T'), uX = at('X');
    let raf = 0, last = 0, t = 0, seen = false, begun = false, lost = false;

    function draw() {
      const w = canvas.clientWidth, h = canvas.clientHeight;
      if (!w || !h) return;
      const s = Math.min(devicePixelRatio,2,Math.sqrt(900000/(w*h)));
      const cw = Math.round(w*s), ch = Math.round(h*s);
      if (canvas.width!==cw || canvas.height!==ch) { canvas.width=cw; canvas.height=ch; gl.viewport(0,0,cw,ch); sim.place?.(); }
      const vh = view ? Math.max(view.high,view.wide*h/w)/2 : h/2, vw = vh*w/h;
      gl.uniform2f(uR,cw,ch);
      gl.uniform2f(uV,vw,vh);
      gl.uniform1f(uT,t);
      gl.uniform1f(uX,vw/2);
      sim.send();
      gl.drawArrays(gl.TRIANGLES,0,3);
    }
    function tick(now) {
      raf = requestAnimationFrame(tick);
      const dt = Math.min((now-last)/1000,.05);
      last = now; t += dt;
      // Small steps keep the springs steady when a frame is late.
      for (let i=0;i<4;i++) sim.step(dt/4);
      draw();
    }
    function run() {
      cancelAnimationFrame(raf);
      if (lost || !seen || document.hidden || still) return;
      last = performance.now();
      raf = requestAnimationFrame(tick);
    }
    canvas.addEventListener('webglcontextlost',()=>{ lost=true; cancelAnimationFrame(raf); card.classList.remove('wet'); });
    card.classList.add('wet');
    if (still) { sim.finish(); t = 4; draw(); new ResizeObserver(draw).observe(canvas); return; }
    sim.reset();
    draw();
    new IntersectionObserver(([e])=>{
      seen = e.isIntersecting;
      if (e.intersectionRatio>=.45 && !begun) { begun = true; sim.pour(); }
      run();
    },{threshold:[0,.45]}).observe(canvas);
    document.addEventListener('visibilitychange',run);
    const again = card.querySelector('button');
    if (again) again.onclick = () => { begun = true; sim.reset(); sim.pour(); };
    let px = null, py = null;
    canvas.addEventListener('pointermove',e=>{
      const r = canvas.getBoundingClientRect(), x = (e.clientX-r.left)/r.width;
      if (px!==null) sim.push(x<.5?0:1,(e.clientX-px)/r.width,(e.clientY-py)/r.height);
      px = e.clientX; py = e.clientY;
    },{passive:true});
    canvas.addEventListener('pointerleave',()=>{ px=py=null; });
    let sy = scrollY;
    addEventListener('scroll',()=>{ if (seen) sim.shake(Math.max(-90,Math.min(90,scrollY-sy))); sy = scrollY; },{passive:true});
  }

  // ---- From start to ready, ten times slower. A drop falls for each start of Bloodscape. ----
  const race = document.querySelector('.race');
  if (race) scene(race,RACE,null,(gl,at,out)=>{
    const goal = [12,272], END = 2.72;
    const uD = at('D'), uB = at('B'), uC = at('C');
    const drops = race.querySelector('.drops'), track = race.querySelector('.track');
    let clock = 0, on = false, wave = 0, cells = [0,1,1,23], bar = [0,1,1];
    const show = () => out.forEach((el,i)=>say(el,Math.min(goal[i],clock*100)));
    return {
      // Where the page has the drops and the bar.
      place() {
        const top = track.closest('.lanes').getBoundingClientRect().top, d = drops.getBoundingClientRect(), t = track.getBoundingClientRect();
        const cols = getComputedStyle(drops).gridTemplateColumns.split(' ').length;
        cells = [d.top-top, d.width/cols, d.height/Math.ceil(23/cols), cols];
        bar = [t.top-top+t.height/2, t.height/2, t.width];
      },
      reset() { clock = 0; on = false; wave = 0; show(); },
      pour() { on = true; wave = .6; },
      finish() { clock = 99; show(); },
      push(i,dx,dy) { wave = Math.min(1.4,wave+Math.hypot(dx,dy)*2.4); },
      shake(d) { wave = Math.min(1.2,wave+Math.abs(d)*.004); },
      step(dt) {
        if (on) {
          const before = clock;
          clock += dt;
          if (before<END) { wave += (.6-wave)*dt*3; if (clock>=END) wave = 1.5; }
        }
        if (!on || clock>=END) wave *= Math.exp(-dt*1.5);
        show();
      },
      send() {
        gl.uniform4f(uD,...cells);
        gl.uniform4f(uB,bar[0],bar[1],bar[2]*Math.min(1,clock/END),wave);
        gl.uniform1f(uC,clock);
      },
    };
  });

  // ---- Memory. The same stream fills both vials. ----
  // Each line on the glass is LINE MiB, and it fills at RATE MiB a second.
  const vials = (goal,LINE,RATE) => (gl,at,out) => {
    const unit = .4375/LINE;
    const uS = at('S[0]'), uP = at('P[0]');
    const v = goal.map(()=>({mib:0,x:0,z:0,vx:0,vz:0,rip:0,flow:0,on:false}));
    const S = new Float32Array(8), P = new Float32Array(2);
    const show = () => v.forEach((o,i)=>say(out[i],o.mib));
    return {
      reset() { v.forEach(o=>Object.assign(o,{mib:0,x:0,z:0,vx:0,vz:0,rip:0,flow:0,on:false})); show(); },
      pour() { v.forEach(o=>{ o.on=true; }); },
      finish() { v.forEach((o,i)=>{ o.mib=goal[i]; }); show(); },
      push(i,dx,dy) { const o=v[i]; o.vx-=dx*13; o.vz+=dy*7; o.rip=Math.min(1,o.rip+Math.abs(dx)*1.2); },
      shake(d) { v.forEach(o=>{ o.vz+=d*.006; o.rip=Math.min(.7,o.rip+Math.abs(d)*.002); }); },
      step(dt) {
        v.forEach((o,i)=>{
          const left = goal[i]-o.mib;
          o.flow += ((o.on && left>0 ? 1 : 0)-o.flow)*(1-Math.exp(-dt*11));
          if (o.on && left>0) {
            o.mib = Math.min(goal[i],o.mib+RATE*dt*Math.min(1,o.flow*1.4));
            o.rip = Math.min(1,o.rip+dt*2.6);
            o.vx += Math.sin(performance.now()/210+i)*dt*1.1;
            if (o.mib>=goal[i]) { o.on=false; o.vx+=.5; }
          }
          // A shallow layer sways slower and calms sooner than a full vial.
          const deep = Math.min(1,o.mib/90), pull = 34+58*deep, drag = 2.5-.9*deep;
          for (const [p,q] of [['x','vx'],['z','vz']]) {
            o[q] += (-pull*o[p]-drag*o[q])*dt;
            o[p] += o[q]*dt;
            const most = Math.min(.5,.12+o.mib*unit*.8,(2.1-o.mib*unit)*1.7); // stays off the floor and under the rim
            if (Math.abs(o[p])>most) { o[p]=Math.sign(o[p])*most; o[q]*=-.25; }
          }
          o.rip *= Math.exp(-dt*1.5);
        });
        show();
      },
      send() {
        v.forEach((o,i)=>{ S.set([o.mib*unit-(o.mib<.5?.2:0),o.x,o.z,o.rip],i*4); P[i]=o.flow>.03?.055*o.flow:0; });
        gl.uniform4fv(uS,S);
        gl.uniform1fv(uP,P);
      },
    };
  };
  const memory = document.querySelector('#memory'), tab = document.querySelector('#tab');
  if (memory) scene(memory,VIALS,{high:2.62,wide:3.0},vials([35,216],50,62));
  if (tab) scene(tab,VIALS,{high:2.5,wide:3.0},vials([168,297],100,124));

  // ---- Size on disk. Volume grows evenly, so the radius follows its cube root. ----
  const disk = document.querySelector('#disk');
  if (disk) scene(disk,DROPS,{high:2.7,wide:4.35},(gl,at,out)=>{
    const goal = [34.8,793], RATE = 230; // MB a second
    const uS = at('S[0]');
    const v = goal.map(()=>({mb:0,w:0,vw:0,x:0,y:0,vx:0,vy:0,on:false}));
    const S = new Float32Array(8);
    let clock = 0;
    const show = () => v.forEach((o,i)=>say(out[i],o.mb));
    return {
      reset() { v.forEach(o=>Object.assign(o,{mb:0,w:0,vw:0,x:0,y:0,vx:0,vy:0,on:false})); show(); },
      pour() { v.forEach(o=>{ o.on=true; }); },
      finish() { v.forEach((o,i)=>{ o.mb=goal[i]; }); show(); },
      push(i,dx,dy) { const o=v[i], m=i?1:2.6; o.vx+=dx*2.6*m; o.vy-=dy*2.6*m; o.vw+=Math.hypot(dx,dy)*3.4; },
      shake(d) { v.forEach((o,i)=>{ o.vy+=d*(i?.0022:.006); o.vw+=Math.abs(d)*.004; }); },
      step(dt) {
        clock += dt;
        v.forEach((o,i)=>{
          if (o.on) {
            o.mb = Math.min(goal[i],o.mb+RATE*dt);
            if (o.mb>=goal[i]) { o.on=false; o.vw+=i?1.1:2.2; }
          }
          o.vw += (-(i?60:120)*o.w-(i?2.3:3)*o.vw)*dt;
          o.w = Math.max(-.16,Math.min(.16,o.w+o.vw*dt));
          for (const [p,q] of [['x','vx'],['y','vy']]) { o[q]+=(-(i?26:15)*o[p]-2.6*o[q])*dt; o[p]=Math.max(-.3,Math.min(.3,o[p]+o[q]*dt)); }
        });
        show();
      },
      send() {
        v.forEach((o,i)=>S.set([Math.cbrt(o.mb/793),.028+Math.abs(o.w),o.x,o.y+(i?.018:.05)*Math.sin(clock*(i?.8:1.25)+i)],i*4));
        gl.uniform4fv(uS,S);
      },
    };
  });
})();
