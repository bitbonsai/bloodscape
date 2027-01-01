// The welcome screen of the onboarding (v4), for a page that goes on below it: the film, the ink behind it,
// the title, the line that types itself and the slash. The film covers the whole screen (#frame). When the
// camera pulls back, everything outside the badge is clear, so the ink shows around it. Everything here
// stops drawing and playing while the top of the page is out of view.
(() => {
  'use strict';
  const hero = document.querySelector('#hero');
  const $ = sel => hero.querySelector(sel);
  // The scene ends up as a page inside the browser below. site-window.js takes it there: it copies each frame
  // through these hooks, and sends the pointer back.
  const view = {};
  new MutationObserver(tell).observe(hero,{attributes:true,attributeFilter:['class']});
  function tell() { document.body.dataset.hero = hero.className; }
  tell();
  const canvas = $('#stage'), orb = $('#orb');
  const [skip,sound,replay] = ['#skip','#sound','#replay'].map(id => document.querySelector(id)), frame = $('#frame');
  const spin = $('#spin');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const audio = new Audio();
  audio.preload = 'auto';
  audio.src = 'gel-myarc.m4a';
  const plop = new Audio('gel-tap.wav'), swish = new Audio('gel-twist.wav');
  // What the visitor chose is in `paused` and `audible`. Being out of view changes neither.
  let inView = true, away = false, remote = false;
  const asleep = () => document.hidden || !inView || away;
  function effect(clip) {
    if (!audible || asleep()) return;
    clip.currentTime=0;
    clip.play().catch(err=>{ if (err.name!=='AbortError') console.warn(err); });
  }
  function silence() {
    audio.pause();
    plop.pause();
    swish.pause();
  }
  let raf, failed = false;
  function fallback() {
    failed = true;
    cancelAnimationFrame(raf);
    silence();
    canvas.hidden = true;
    hero.classList.remove('film','live');
    hero.classList.add('still');
    showAll();
    ink.go(true);
  }

  // Beats of the song: 2.75 s the B lands, 5.45 s the badge is in place and the title comes up,
  // 6.5 to 9 s the line types itself with a breath before "Blood", 9.8 s the slash.
  const letters = [], at = [];
  (function split(node) {
    for (const child of [...node.childNodes]) {
      if (child.nodeType===1) { if (child.id!=='claw') split(child); continue; }
      const parts = document.createDocumentFragment();
      for (const ch of child.data) {
        const u = document.createElement('u');
        u.textContent = ch;
        parts.append(u);
        letters.push(u);
      }
      child.replaceWith(parts);
    }
  })($('#typed'));
  let sum = 0;
  letters.forEach((u,i)=>{
    sum += u.textContent===' ' ? .75 : u.parentNode.tagName==='EM' && !u.previousSibling ? 4 : .8+.5*Math.abs(Math.sin(i*7.3));
    at.push(sum);
  });
  at.forEach((x,i,all)=>{ all[i] = 6.5+2.5*(x-1)/(sum-1); });
  let typed = 0, done = false;
  // Follows the song's own clock, or the film's when it is silent.
  const clock = () => audio.paused ? time : audio.currentTime;
  function beats() {
    if (done) return;
    const t = clock(), before = typed;
    if (t>=5.42) hero.classList.add('titled');
    if (t>6.1) hero.classList.add('typing');
    while (typed<letters.length && t>=at[typed]) letters[typed++].classList.add('in');
    if (t>6.1 && (typed!==before || !typed)) {
      const line = $('#line').getBoundingClientRect(), k = letters[Math.max(0,typed-1)].getBoundingClientRect();
      $('#caret').style.left = (typed?k.right:k.left)-line.left+1+'px';
    }
    if (typed===letters.length) hero.classList.add('rest');
    if (t>=9.8) showAll();
  }
  function showAll() {
    done = true;
    typed = letters.length;
    for (const u of letters) u.classList.add('in');
    hero.classList.add('titled','rest','cut','done');
    view.third?.();
  }
  function hideAll() {
    done = false;
    typed = 0;
    for (const u of letters) u.classList.remove('in');
    hero.classList.remove('titled','typing','rest','cut','done');
  }

  // Velvet base, ink drifting through it, and the badge backlit when it lands.
  const ink = (() => {
    const c = document.querySelector('#ink'), g = c.getContext('webgl',{antialias:false});
    let raf = 0, last = 0;
    if (!g) return { go() { c.style.background='radial-gradient(ellipse 80% 85% at 50% 38%,#5a0716,#2c020a 58%,#140105)'; }, stop() {} };
    function sh(type,src) {
      const o = g.createShader(type);
      g.shaderSource(o,src);
      g.compileShader(o);
      if (!g.getShaderParameter(o,g.COMPILE_STATUS)) console.error(g.getShaderInfoLog(o));
      return o;
    }
    const SRC=[
      'precision highp float;uniform vec2 R,A;uniform float T,E,Z;uniform vec3 M,B;',
      'float h(vec2 p){vec3 q=fract(vec3(p.xyx)*.1031);q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}',
      'float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*f*(f*(f*6.-15.)+10.);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+1.),f.x),f.y);}',
      'float f(vec2 p){float s=0.,a=.5;for(int i=0;i<4;i++){s+=a*n(p);p=mat2(1.6,1.2,-1.2,1.6)*p+7.;a*=.5;}return s;}',
      'vec3 bg(vec2 u){vec2 a=vec2(A.x/A.y,1.),p=u*a;',
      // the landing sends one soft wave out from the badge. It bends the ink, and only its crest catches light.
      ' float crest=0.;if(Z>0.&&Z<3.2){vec2 v=p-B.xy*a;float dd=length(v)/B.z,fr=1.+4.4*(1.-exp(-Z*.62)),wd=.20+.16*Z,o=(dd-fr)/wd,am=smoothstep(0.,.05,Z)*exp(-Z*1.15)*smoothstep(3.2,2.4,Z);',
      '  float wv=exp(-o*o)-.55*exp(-(o+1.7)*(o+1.7));p-=normalize(v+1e-5)*wv*am*.12;crest=am*(exp(-o*o*2.2)+.4*exp(-(o+3.3)*(o+3.3)*2.));u=p/a;}',
      ' float d=length(p-B.xy*a)/B.z;',
      ' vec2 e=(p-vec2(.5*a.x,.36))*vec2(.95,1.15);',
      ' vec3 col=M.y*mix(vec3(.070,.004,.018),vec3(.33,.024,.078),exp(-dot(e,e)*3.4))+(1.-min(M.y,1.))*vec3(.032,.02,.024);',
      // ink: two warps moving against each other, so it curls instead of sliding
      ' vec2 w=p*2.1+vec2(0.,-T*.018);vec2 q=vec2(f(w+T*.031),f(w+vec2(5.2,1.3)-T*.026));',
      ' vec2 r=vec2(f(w+3.2*q+vec2(1.7,9.2)+T*.022),f(w+3.2*q+vec2(8.3,2.8)-T*.018));float v=f(w+2.8*r);',
      ' float body=smoothstep(.36,.74,r.x),fil=pow(max(0.,1.-abs(v-.48)*8.),2.4);',
      ' vec2 k=(p-vec2(.5*a.x,.72))*vec2(1.5,3.6);float calm=1.-.94*exp(-dot(k,k)*1.7);',
      ' col+=M.x*calm*(body*vec3(.46,.02,.065)+fil*body*vec3(.52,.05,.075));',
      ' float o=max(d-1.,0.);col+=M.z*E*(exp(-o*mix(15.,5.,E))*vec3(.9,.16,.16)+exp(-o*mix(5.,1.5,E))*vec3(.46,.025,.07))*mix(1.,calm,.55);',
      ' col*=1.-.3*smoothstep(.45,1.05,length((u-.5)*vec2(1.1,1.)));',
      ' col+=crest*(vec3(.05,.004,.009)+col*.5);return col;}'].join('\n');
    const SCENE='void main(){vec2 u=gl_FragCoord.xy/R;u.y=1.-u.y;gl_FragColor=vec4(bg(u)+(h(gl_FragCoord.xy+fract(T)*61.)-.5)/160.,1.);}';
    const P = g.createProgram();
    g.attachShader(P,sh(g.VERTEX_SHADER,'attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}'));
    g.attachShader(P,sh(g.FRAGMENT_SHADER,SRC+SCENE));
    g.bindAttribLocation(P,0,'a');
    g.linkProgram(P);
    g.useProgram(P);
    g.bindBuffer(g.ARRAY_BUFFER,g.createBuffer());
    g.bufferData(g.ARRAY_BUFFER,new Float32Array([-1,-1,3,-1,-1,3]),g.STATIC_DRAW);
    g.enableVertexAttribArray(0);
    g.vertexAttribPointer(0,2,g.FLOAT,false,0,0);
    const U = Object.fromEntries(['R','A','T','E','Z','M','B'].map(k=>[k,g.getUniformLocation(P,k)]));
    function frame(now,still) {
      const W = c.clientWidth, H = c.clientHeight, cw = Math.round(W*.6), ch = Math.round(H*.6);
      if (c.width!==cw || c.height!==ch) { c.width=cw; c.height=ch; }
      g.viewport(0,0,cw,ch);
      const o = orb.getBoundingClientRect(), b = c.getBoundingClientRect();
      // The second beat hits at 5.45 s and rings out by 6.45. The glow appears over exactly that, then holds.
      const k = still ? 1 : Math.max(0,Math.min(1,clock()-5.45));
      g.uniform2f(U.R,cw,ch);
      g.uniform2f(U.A,W,H);
      g.uniform1f(U.T,still?40:now/1000*2.4);
      g.uniform1f(U.E,.32*k*k*(3-2*k));
      g.uniform1f(U.Z,still?0:time-5.45);
      g.uniform3f(U.M,.5,.7,.8);
      g.uniform3f(U.B,(o.left-b.left+o.width/2)/b.width,(o.top-b.top+o.height/2)/b.height,o.height/2/b.height);
      g.drawArrays(g.TRIANGLES,0,3);
      view.ink?.(c);
    }
    function loop(now) {
      raf = requestAnimationFrame(loop);
      if (now-last<31) return;
      last = now;
      frame(now);
    }
    return {
      go(still) { cancelAnimationFrame(raf); if (still) frame(0,true); else loop(performance.now()); },
      stop() { cancelAnimationFrame(raf); },
    };
  })();
  canvas.addEventListener('webglcontextlost', fallback);
  const gl = canvas.getContext('webgl', { antialias: true, depth: true, powerPreference: 'low-power' });
  if (!gl) return fallback();

  const shared = `
    precision highp float;
    uniform float t;
    uniform vec4 shot; // rising swell, B altitude, impact envelope, camera pullback
    uniform vec4 view; // world center and half extents
    uniform vec3 look; // pointer in badge coordinates, hover intensity
    uniform vec4 turn; // cosine, sine, wake strength, seconds since tap
    uniform bool water;
    varying vec3 pos, normal;
    varying float focus;
    const vec3 eye = vec3(0.,0.52,4.2);
    const vec3 fw = vec3(0.,-0.12287,-0.99242);
    const vec3 up = vec3(0.,0.99242,-0.12287);
  `;

  const VERT_SRC = shared + `
    attribute vec2 a_pos;
    uniform vec4 ripples[4]; // screen position, displaced volume, age
    float sq(float x) { return x*x; }
    float height(vec2 p) {
      float x=p.x, z=p.y;
      float d = z+0.12;
      float still = -0.438 - 0.025*x*x - 0.032*d*d;
      float dome = -0.307 - 0.137*x*x - 0.095*d*d + 0.048*smoothstep(0.0,0.85,z);
      float h = mix(still, dome, shot.x);
      float age = max(0.,t-1.0667);
      // One small depression. The moving lip merges into the swelling surface.
      float drop = length(p - vec2(0.,0.28));
      float crest = drop - 0.62*age;
      h += smoothstep(0.,0.065,age)*exp(-1.85*age)*(
        0.014*exp(-sq(crest)*38.)*sin(24.*crest) - 0.022*exp(-sq(drop)*92.)*cos(13.*age));

      // The gel takes the load under the foot first. Its shoulders yield later,
      // pushing the displaced volume outwards as the centre springs back.
      vec2 foot = vec2(x-clamp(x,-0.305,0.235), z-0.18);
      float r = length(foot*vec2(1.0,0.83));
      float local = max(0., t-2.75-r*0.39);
      float bend = sin(11.6*local)*exp(-3.45*local);
      float lateral = sin(8.7*local)*exp(-2.95*local);
      float shoulder = exp(-sq((r-0.49)*3.1));
      h += -0.126*bend*exp(-sq(r*2.9)) + 0.076*lateral*shoulder;
      // A low, broad crest follows the initial compression out to the shoulders.
      float lift = smoothstep(2.89,4.24,t) - 0.48*smoothstep(4.24,5.48,t);
      float ridge = 0.32 + 0.42*smoothstep(2.89,4.95,t);
      h += lift * (0.092*exp(-sq((r-ridge)*2.1)) + 0.028*exp(-sq(r*1.6)));
      float settled = smoothstep(2.75,2.93,t);
      float pool = length(vec2(x+0.016*sin(z*9.+t*.42),.81*z+.028*sin(5.*x-.47*t)));
      float lip = pool-.59+.017*cos(11.*x+3.*z+.58*t);
      h += settled*(0.012*exp(-sq((r-.21)*9.)) - 0.012*exp(-sq(r*6.)));
      h += settled*0.005*exp(-sq(7.*lip))*sin(22.*lip-1.08*t);
      // The broad face displaces more liquid than the narrow edge.
      if (turn.z>0.) {
        vec2 axis = vec2(turn.x,-turn.y);
        vec2 offset = p-axis*clamp(dot(p,axis),-0.31,0.31);
        float wake = pool-0.24-0.56*turn.w;
        h += turn.z*(0.032*exp(-sq(wake*4.6))*cos(23.*wake)
             -0.024*exp(-dot(offset,offset)*24.));
      }
      // Sample the same wave for displacement, normals and curvature. A rounded
      // centre keeps the returning slope continuous under the point of contact.
      if (ripples[0].z>0.) {
        vec3 v = vec3(p.x,h,p.y)-eye;
        vec2 screen = 4.2*vec2(v.x,-dot(v,up))/dot(v,fw);
        for (int i=0;i<4;i++) {
          vec4 tap = ripples[i];
          if (tap.z<=0.) continue;
          vec2 offset = (screen-tap.xy)*vec2(1.,2.15);
          float r0 = sqrt(dot(offset,offset)+0.0025);
          float front = r0-0.58*tap.w;
          float width = 0.087+0.064*tap.w;
          h += tap.z*(exp(-sq((front-0.11)/width))
                    - 0.77*exp(-sq(front/(1.33*width))));
        }
      }
      return h + 0.0026*sin(6.*x-0.72*t)*sin(4.5*z+x+0.42*t);
    }

    void main() {
      pos = normal = vec3(0.); focus = 0.;
      if (!water) { gl_Position = vec4(a_pos,0.99,1.); return; }
      vec2 p = a_pos;
      float h = height(p);
      vec2 e = vec2(0.009,0.);
      float l=height(p-e), r=height(p+e), b=height(p-e.yx), f=height(p+e.yx);
      normal = normalize(vec3(l-r,2.*e.x,b-f));
      focus = clamp((4.*h-l-r-b-f)*1400.,0.,1.);
      pos = vec3(p.x,h,p.y);
      vec3 v = pos-eye;
      float w = dot(v,fw);
      vec2 projected = vec2(v.x,dot(v,up))*4.2;
      gl_Position = vec4((projected-view.xy*w)/view.zw, -p.y*0.28*w, w);
    }
  `;

  const FRAG_SRC = shared + `
    uniform vec2 u_res;
    uniform float radius;
    uniform sampler2D u_letter;
    uniform sampler2D u_edge;
    const float IOR = 1.38;
    const float F0 = 0.0255;
    // Beer-Lambert spectral absorption for translucent ruby blood:
    // transmits luminous ruby red while attenuating green and blue rapidly.
    const vec3 SIGMA_A = vec3(0.52, 9.4, 11.4);
    const vec3 IVORY_LIN = vec3(0.972, 0.872, 0.735);

    // Map world (x, y) on the upright z=0 B plane to exact intro/letter.png UV
    // Calibrated to 50% badge diameter height matching landing/intro/badge.webp.
    vec2 letterUV(vec2 xy) {
      return vec2(600.5, 639.0) / 1254.0 + vec2(xy.x, -xy.y) * (876.0 / 1254.0);
    }

    vec4 sampleLetterSingle(vec2 uv) {
      if (uv.x < 0.002 || uv.x > 0.998 || uv.y < 0.002 || uv.y > 0.998) {
        return vec4(0.0);
      }
      return texture2D(u_letter, uv);
    }

    // 4-tap rotated-grid supersampling for razor-clean serif edges
    vec4 sampleLetterAA(vec2 worldXY, float pxWorld) {
      vec2 baseUV = letterUV(worldXY);
      if (baseUV.x < -0.02 || baseUV.x > 1.02 || baseUV.y < -0.02 || baseUV.y > 1.02) {
        return vec4(0.0);
      }
      float d = pxWorld * (876.0 / 1254.0);
      vec2 o1 = vec2( 0.375,  0.125) * d;
      vec2 o2 = vec2(-0.125,  0.375) * d;
      vec4 s = sampleLetterSingle(baseUV + o1)
             + sampleLetterSingle(baseUV - o1)
             + sampleLetterSingle(baseUV + o2)
             + sampleLetterSingle(baseUV - o2);
      return s * 0.25;
    }

    // Soft multi-tap sample for glossy surface reflection of the upright B
    float sampleLetterSoft(vec2 worldXY, float radius) {
      vec2 uv = letterUV(worldXY);
      if (uv.x < -0.04 || uv.x > 1.04 || uv.y < -0.04 || uv.y > 1.04) return 0.0;
      float r = radius * (876.0 / 1254.0);
      float a = sampleLetterSingle(uv).a * 0.30;
      a += sampleLetterSingle(uv + vec2( r,  0.0)).a * 0.175;
      a += sampleLetterSingle(uv + vec2(-r,  0.0)).a * 0.175;
      a += sampleLetterSingle(uv + vec2(0.0,  r )).a * 0.175;
      a += sampleLetterSingle(uv + vec2(0.0, -r )).a * 0.175;
      return a;
    }

    // Long, narrow, tapering studio softbox scrim on the virtual studio dome
    vec3 taperedSoftbox(
      vec3 R,
      vec3 center,
      vec3 longHint,
      float halfLen,
      float halfWidth,
      vec3 coreCol,
      vec3 edgeCol
    ) {
      float fwd = dot(R, center);
      if (fwd <= 0.08) return vec3(0.0);
      vec3 axisL = normalize(longHint - center * dot(longHint, center));
      vec3 axisS = normalize(cross(center, axisL));
      float u = dot(R, axisL) / fwd;
      float v = dot(R, axisS) / fwd;
      float un = u / halfLen;
      if (abs(un) >= 1.38) return vec3(0.0);

      // Gentle arc bow and sleek tapering ends
      float vBowed = v + 0.022 * un * un;
      float taper = max(0.16, 1.0 - 0.80 * un * un);
      float vn = vBowed / (halfWidth * taper);

      float along = 1.0 - smoothstep(0.14, 1.12, abs(un));
      float core = exp(-vn * vn * 2.9) * along;
      float halo = exp(-vn * vn * 0.55) * (1.0 - smoothstep(0.0, 1.32, abs(un)));
      return coreCol * core + edgeCol * halo * 0.30;
    }

    vec3 evalStudioEnv(vec3 R) {
      vec3 env = vec3(0.008,0.00015,0.0004);
      env += taperedSoftbox(R,normalize(vec3(-0.215,0.055,-1.0)),vec3(1.,0.08,-0.2),
              0.105,0.031,vec3(1.48,1.08,0.92),vec3(1.7,0.17,0.08));
      env += taperedSoftbox(R,normalize(vec3(0.253,0.105,-1.0)),vec3(1.,-0.14,0.25),
              0.071,0.037,vec3(1.06,0.44,0.32),vec3(1.5,0.15,0.08));
      env += taperedSoftbox(R,normalize(vec3(-0.04,-0.126,-1.0)),vec3(1.,0.02,0.),
              0.36,0.027,vec3(0.52,0.055,0.034),vec3(0.6,0.023,0.01));
      env += taperedSoftbox(R,normalize(vec3(-0.32,0.54,-1.0)),vec3(1.,0.28,-0.17),
              0.155,0.030,vec3(2.5,0.85,0.65),vec3(2.0,0.11,0.05));
      env += taperedSoftbox(R,normalize(vec3(0.36,0.55,-1.0)),vec3(1.,-0.15,0.27),
              0.175,0.033,vec3(3.3,1.95,1.52),vec3(2.0,0.10,0.05));
      return env;
    }

    // Deep studio oxblood-to-near-black backdrop behind the liquid swell & ivory B
    vec3 evalBackdrop(vec2 ndc) {
      vec2 d = (ndc - vec2(0.0, -0.14)) * vec2(1.02, 1.18);
      float glow = exp(-dot(d, d) * 2.15);
      float topShade = 1.0 - smoothstep(-0.10, 1.02, ndc.y);
      vec3 dark = vec3(0.0020, 0.00008, 0.00022);
      vec3 oxblood = vec3(0.075, 0.00008, 0.0010);
      return mix(dark, oxblood, glow * (0.28 + 0.72 * topShade));
    }

    // Shade the dry upright ivory serif B with restrained macro studio modeling
    vec3 shadeDryLetter(vec2 worldXY, float surfH) {
      // Gentle studio key gradient (soft upper-left warmth, subtle lower warmth)
      float grad = 0.94 + 0.07 * smoothstep(-0.45, 0.50, worldXY.y)
                        - 0.03 * smoothstep(-0.35, 0.40, worldXY.x);
      vec3 col = IVORY_LIN * grad;

      // Subtle physical crimson bounce & wet-contact rim just above the liquid surface
      float aboveLiq = max(0.0, worldXY.y - surfH);
      float wetBounce = exp(-aboveLiq * 32.0);
      float rimAO = exp(-aboveLiq * 115.0);
      col = mix(col, col * vec3(0.95, 0.48, 0.42), wetBounce * 0.24);
      col *= (1.0 - 0.18 * rimAO);
      return col;
    }

    // Trace the short side wall of the extruded outline only during a turn.
    float turnFace(inout vec2 p, float px, out float z, out float side) {
      z = 0.; side = 0.;
      if (abs(turn.y)<0.001) {
        p.x *= turn.x;
        return sampleLetterAA(p,px).a;
      }
      if (abs(p.y)>0.51) return 0.;
      vec2 dir = turn.xy;
      float halfDepth = 0.044;
      float mid = -dir.y*p.x;
      float lo = -0.4, hi = 0.4;
      if (abs(dir.x)>0.001) {
        lo = max(lo,mid/dir.x-halfDepth/abs(dir.x));
        hi = min(hi,mid/dir.x+halfDepth/abs(dir.x));
      } else if (abs(p.x)>halfDepth) return 0.;
      z = hi;
      for (int i=0;i<30;i++) {
        if (z<lo) break;
        vec2 local = vec2(dir.x*p.x-dir.y*z,p.y);
        float dist = (0.502-texture2D(u_edge,letterUV(local)).r)*0.0728;
        if (dist<px*0.48) {
          side = smoothstep(0.,0.008,hi-z);
          p = local;
          return mix(sampleLetterAA(local,px).a,1.,side);
        }
        z -= max(0.001,dist)/abs(dir.y);
      }
      return 0.;
    }

    // Shade a 3D hit point on the translucent ruby liquid surface
    vec3 shadeLiquid(vec3 P, vec3 rd) {
      vec2 ripple = P.xz-vec2(0.,0.08);
      float phase = 33.*length(ripple)+0.74*sin(6.*P.x+0.7*t)-1.75*t;
      float capillary = smoothstep(2.74,2.95,t)*smoothstep(0.12,0.64,P.z);
      float slope = capillary*(0.026*cos(phase)+0.009*sin(1.43*phase+P.x*3.));
      vec2 tilt = slope*ripple/max(length(ripple),0.01);
      vec3 N = normalize(normal + vec3(tilt.x,0.,tilt.y));
      float NdotV = clamp(dot(N, -rd), 0.001, 1.0);
      float fresnel = F0 + (1.0 - F0) * pow(1.0 - NdotV, 5.0);

      // --- 1. Reflection (studio softboxes + real reflection of dry ivory B) ---
      vec3 R = reflect(rd, N);
      // The pointer turns the studio lights around the pool. No spot follows it.
      float ax=-0.20*look.x, ay=0.13*look.y;
      vec3 Rl = vec3(R.x*cos(ax)+R.z*sin(ax),R.y,R.z*cos(ax)-R.x*sin(ax));
      Rl = vec3(Rl.x,Rl.y*cos(ay)+Rl.z*sin(ay),Rl.z*cos(ay)-Rl.y*sin(ay));
      vec2 drift = 0.018*vec2(sin(t*0.85),cos(t*0.73));
      vec3 reflCol = evalStudioEnv(normalize(Rl + vec3(drift,0.0)));
      // A long red scrim grazes the moving edges of the wave.
      float streak = R.y - 0.22 + 0.11*R.x + 0.08*sin(t*0.72+R.x*4.);
      reflCol += vec3(0.42,0.006,0.004)*exp(-streak*streak*660.)*exp(-4.*R.x*R.x);

      // A crimson reflection of the rotating face, broken up by small capillary waves.
      vec2 axis = vec2(turn.y,turn.x);
      float incidence = dot(R.xz,axis);
      if (abs(incidence)>0.025 && P.z>0.) {
        float travel = -dot(P.xz,axis)/incidence;
        if (travel>0. && travel<2.8) {
          vec3 reflected = P+R*travel;
          vec2 uv = vec2(dot(reflected.xz,vec2(turn.x,-turn.y)),reflected.y-shot.y);
          float image = sampleLetterSoft(uv,0.004+travel*0.013);
          reflCol += image * vec3(1.35,0.032,0.022)*exp(-travel*1.25);
        }
      }

      // --- 2. Refraction & Beer-Lambert ruby absorption ---
      vec3 T = refract(rd, N, 1.0 / IOR);
      if (dot(T, T) < 0.001) {
        T = R;
        fresnel = 1.0;
      }

      // Backlight is flagged off except where the ripple focuses it into the foreground.
      float depth = smoothstep(-0.5,1.34,P.z);

      vec2 caustic = (P.xz-vec2(0.18-look.x*0.16,0.8+0.07*sin(t)+look.y*0.07))*vec2(4.5,6.0);
      float pool = exp(-dot(caustic,caustic));
      float light = 0.011 + 0.017*max(0.,-T.z) + 0.15*focus + pool*(1.86 + 3.2*focus);
      // Backlight shines through the thin crest, leaving the thick pool dark.
      float crown = smoothstep(-0.385,-0.21,P.y) * smoothstep(2.93,4.36,t);
      light += crown * (0.19 + 0.54*focus) * (1.-smoothstep(0.1,0.84,P.z));
      // Project a narrow backlight through the refracted ray into the ruby volume.
      vec2 under = P.xz + T.xz*(0.23/max(0.1,-T.y));
      float ribbon = under.y + 0.32*under.x - 0.42 - 0.17*sin(2.7*under.x+t*0.67);
      light += exp(-ribbon*ribbon*72.) * (0.14 + 1.65*focus);
      vec3 refrCol = exp(-SIGMA_A*(1.15 + 4.0*depth*depth))*light;

      // Combine refracted ruby volume with physically weighted Fresnel specular reflection
      vec3 col = refrCol * (1.0 - fresnel) + reflCol * fresnel;

      // Shallow grazing angles stretch the red spill beyond the foot of the B.
      float spill = R.y - 0.59 + 0.12*sin(5.*P.x+0.62*t);
      float glints = 0.76*exp(-spill*spill*520.) + 0.16*exp(-spill*spill*110.);
      col += vec3(0.49,0.003,0.006)*capillary*glints*exp(-2.*P.x*P.x);

      // Grazing Fresnel crimson rim sheen on the curved dome horizon
      float grazing = pow(1.0 - NdotV, 4.0);
      col += vec3(0.16, 0.001, 0.002) * grazing * (1.0 - smoothstep(0.25, 1.10, P.z));
      return col;
    }

    // Saturation-preserving filmic highlight shoulder: keeps ruby transmission pure red
    // while rolling intense studio softbox cores smoothly to crisp warm white.
    vec3 filmicToneMap(vec3 x) {
      vec3 a = x * (2.51 * x + 0.03);
      vec3 b = x * (2.43 * x + 0.59) + 0.14;
      vec3 aces = clamp(a / b, 0.0, 1.0);
      // Preserve saturated ruby chroma against ACES red-to-orange shift
      vec3 reinhard = x / (1.0 + x * 0.85);
      float sat = clamp((max(x.r, max(x.g, x.b)) - min(x.r, min(x.g, x.b))) / (max(x.r, max(x.g, x.b)) + 0.001), 0.0, 1.0);
      float hi = smoothstep(0.65, 2.4, max(x.r, max(x.g, x.b)));
      return mix(reinhard, aces, 0.38 + 0.55 * hi * (1.0 - 0.45 * sat));
    }

    // Tiny deterministic blue-like hash dither to eliminate 8-bit banding in near-black garnet
    float ditherHash(vec2 p) {
      vec3 p3 = fract(vec3(p.xyx) * 0.1031);
      p3 += dot(p3, p3.yzx + 33.33);
      return fract((p3.x + p3.y) * p3.z) - 0.5;
    }

    vec3 drop(vec3 bg, vec2 bead, float opacity) {
      float rr=dot(bead,bead);
      if (rr>=1.) return bg;
      vec3 n=vec3(bead,sqrt(1.-rr));
      float glint=pow(max(0.,dot(n,normalize(vec3(-0.45,0.6,0.72)))),56.);
      vec3 ruby=vec3(0.29,0.001,0.002)*(rr+max(0.,-bead.y))+vec3(2.,1.4,1.1)*glint;
      return mix(bg,ruby,opacity*(1.-smoothstep(0.72,1.,rr)));
    }

    void main() {
      vec2 uv = gl_FragCoord.xy/u_res;
      vec2 q = view.xy + (2.*uv-1.)*view.zw;
      float px = 2.*view.w/u_res.y;
      float rad = length(q);
      float mask = 1.-smoothstep(radius-px,radius,rad);
      if (mask<=0.) discard;
      vec3 behindCol = water ? shadeLiquid(pos,normalize(pos-eye)) : evalBackdrop(q);
      // At the horizon the surface is seen edge-on and its highlights alias. Melt that sliver into the backdrop.
      if (water) behindCol = mix(evalBackdrop(q),behindCol,smoothstep(0.015,0.115,dot(normalize(normal),-normalize(pos-eye))));
      float dawn = smoothstep(0.12,2.82,t);
      behindCol *= mix(0.012,1.,dawn*dawn) + 0.1*shot.z;
      behindCol += vec3(0.0028,0.0026,0.0027)*(1.-dawn);
      if (t < 1.0667) {
        float a = t/1.0667;
        vec2 bead = (q-vec2(0.,0.335-0.842*a*a))/vec2(0.011,0.014+0.006*a);
        behindCol=drop(behindCol,bead,smoothstep(0.1,0.65,a));
      } else if (turn.w<1.10 && q.y<0.08 && q.y>-.51) {
        // Two short, staggered arcs as each side of the B cuts through the pool.
        for (int i=0;i<6;i++) {
          float j=float(i), side=mod(j,2.)*2.-1.;
          float age=turn.w-0.20-0.055*j-0.13*step(3.,j);
          float u=age/(0.45+0.065*sin(4.*j));
          if (u<=0. || u>=1.) continue;
          vec2 center=vec2(side*(0.255+(0.27+0.095*cos(5.*j))*u),
                           -0.31-0.045*u+4.*u*(1.-u)*(0.17+0.082*cos(2.6*j)));
          float size=0.012+0.005*cos(3.2*j);
          vec2 d=q-center;
          d.x-=side*d.y*(0.5-u);
          behindCol=drop(behindCol,d/(size*vec2(0.92,1.+abs(2.*u-1.))),
                         smoothstep(0.,0.12,u)*(1.-smoothstep(0.87,1.,u)));
        }
      }
      vec3 col = behindCol;
      if (t>2.13 && abs(q.x)<0.48) {
        vec2 p = q-vec2(0.,shot.y);
        float z, side;
        float face = turnFace(p,px,z,side);
        // Liquid covers the bowl first. The foot projects forward to its own
        // contact line. Both boundaries follow the visible mesh, including wakes.
        float plane = mix(0.76, -0.09, smoothstep(-0.15,0.005,p.x));
        plane -= 0.06*exp(-abs(p.x-0.36)*45.) + 0.045*exp(-abs(p.x-0.231)*42.);
        plane += z*(1.-abs(turn.x));
        float distanceInGel = water ? pos.z-plane : -1.;
        float landed = smoothstep(2.745,2.815,t);
        float wet = landed*smoothstep(-0.008,0.025,distanceInGel);
        float depth = max(0.,distanceInGel);
        float edge = exp(-depth*55.);
        vec2 slope = water ? normal.xz : vec2(0.);
        vec2 refracted = p+wet*clamp(depth*0.22,0.,0.06)*slope;
        float submerged = mix(sampleLetterAA(refracted,px).a,face,smoothstep(0.,0.1,abs(turn.y)));
        // Rounded bevel from the signed distance to the original ivory outline.
        vec2 st = letterUV(p), e = vec2(2./1254.,0.);
        float sdf = texture2D(u_edge,st).r-0.502;
        vec2 slopeB = vec2(texture2D(u_edge,st+e).r-texture2D(u_edge,st-e).r,
                           texture2D(u_edge,st-e.yx).r-texture2D(u_edge,st+e.yx).r);
        float bevel = smoothstep(0.,0.15,sdf);
        vec3 n = normalize(vec3(-slopeB*(1.-bevel)*25.,1.));
        vec2 light = vec2(-0.57,0.64) + vec2(0.75,0.45)*look.xy;
        float key = max(0.,dot(n,normalize(vec3(light,0.51))));
        vec3 ivory = shadeDryLetter(p,-0.5-shot.y) * vec3(3.35,2.18,1.44);
        ivory *= (0.23+1.51*key)*(0.97+0.32*p.y-0.19*p.x);
        ivory += pow(key,16.)*vec3(3.,2.8,2.5);
        float gloss = pow(max(0.,abs(turn.x*0.94-turn.y*0.34)),26.);
        ivory *= mix(0.28,1.,abs(turn.x)) + 0.36*gloss*abs(turn.y);
        ivory = mix(ivory,vec3(0.62,0.31,0.17)*(0.58+0.82*key+z),side);
        float wetEdge = water ? exp(-abs(distanceInGel)*12.)*landed : 0.;
        ivory *= 1.-wetEdge*vec3(0.23,0.56,0.63);
        float shadow = smoothstep(-0.19,0.02,sdf);
        float back = p.x-0.19-0.09*look.x+0.12*slope.y;
        vec3 trans = exp(-SIGMA_A*(0.38+2.35*depth));
        vec3 ruby = trans*(0.046+1.65*exp(-100.*back*back)+0.17*(1.-bevel));
        ruby += behindCol*0.27 + edge*vec3(0.48,0.038,0.01);
        if (water) {
          float seam = exp(-abs(distanceInGel)*42.)*landed;
          behindCol *= 1.-0.74*seam*sampleLetterSoft(p,0.03);
          behindCol += vec3(0.24,0.023,0.011)*seam*shadow;
        }
        col = mix(behindCol,mix(ivory,ruby,wet),mix(face,submerged,wet));
      }

      col *= 1.-0.36*smoothstep(0.75,1.,rad)*shot.w;
      col = pow(filmicToneMap(max(col,0.)),vec3(1./2.2));
      // Keep the edge dark until the camera has found the circle.
      float reveal = smoothstep(4.95,5.45,t);
      float rim = 1.-smoothstep(0.002,0.005+px,radius-rad);
      float key = max(0.,dot(q,vec2(-0.62,0.78)));
      vec3 copper = mix(vec3(0.57,0.22,0.18),vec3(1.,0.78,0.6),key*key);
      col = mix(col,copper,rim*reveal*0.84);
      col = clamp(col+ditherHash(gl_FragCoord.xy)/255.,0.,1.);
      gl_FragColor = vec4(col*mask,mask);
    }
  `;
  function compileShader(type, src) {
    const sh = gl.createShader(type);
    if (!sh) return null;
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      console.error(gl.getShaderInfoLog(sh));
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  const vs = compileShader(gl.VERTEX_SHADER, VERT_SRC);
  const fs = compileShader(gl.FRAGMENT_SHADER, FRAG_SRC);
  if (!vs || !fs) return fallback();

  const prog = gl.createProgram();
  gl.attachShader(prog, vs);
  gl.attachShader(prog, fs);
  gl.linkProgram(prog);
  gl.deleteShader(vs);
  gl.deleteShader(fs);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
    console.error(gl.getProgramInfoLog(prog));
    gl.deleteProgram(prog);
    return fallback();
  }

  gl.useProgram(prog);

  const uniform = key => gl.getUniformLocation(prog,key);
  const u = Object.fromEntries(['view','radius','water','t','shot','look','turn','u_res'].map(k=>[k,uniform(k)]));
  const rippleLocation = uniform('ripples[0]');
  const aPos = gl.getAttribLocation(prog,'a_pos');
  gl.enableVertexAttribArray(aPos);

  // Densest tessellation near the B, where the short waves form.
  const side = 224, points = [-1,-1, 3,-1, -1,3], faces = [];
  for (let j=0; j<=side; j++) {
    const z = j/side*2-1;
    for (let i=0; i<=side; i++) {
      const x = i/side*2-1;
      points.push(x*(1.3+2.6*x*x),z*(1.7+1.4*z*z));
      if (j && i) {
        const a = 3 + j*(side+1)+i, b = a-side-1;
        faces.push(b-1,b,a,a,a-1,b-1);
      }
    }
  }
  gl.bindBuffer(gl.ARRAY_BUFFER,gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER,new Float32Array(points),gl.STATIC_DRAW);
  gl.vertexAttribPointer(aPos,2,gl.FLOAT,false,0,0);
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER,gl.createBuffer());
  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER,new Uint16Array(faces),gl.STATIC_DRAW);
  gl.enable(gl.DEPTH_TEST);

  const letterTex = gl.createTexture();
  gl.activeTexture(gl.TEXTURE0);
  gl.bindTexture(gl.TEXTURE_2D, letterTex);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.uniform1i(uniform('u_letter'),0);
  const lerp = (a,b,f) => a+(b-a)*f;
  function smooth(a,b,t) {
    const x = Math.max(0, Math.min(1,(t-a)/(b-a)));
    return x*x*(3-2*x);
  }

  let ready=false, film=document.querySelector('#hero').classList.contains('film'), paused=reduce.matches, audible=true, blocked=false;
  // Someone who turned the sound off doesn't hear it on the next visit either.
  try { audible = localStorage.getItem('sound')!=='off'; } catch {}
  let time=film ? 0 : 6, last=0, box, w, h, density, start=0;
  let spinStart=-10;
  let mx=0, my=0, lx=0, ly=0, hovering=false, intensity=0;
  const taps=[], ripples=new Float32Array(4*4);
  function updateRipples(t) {
    ripples.fill(0);
    for (let i=0;i<taps.length;i++) {
      const p=taps[i], age=t-p.time;
      if (age>=1.55) { taps.length=i; break; }
      const amount=.014*smooth(0,.075,age)*Math.exp(-age*1.77)*(1-smooth(1,1.55,age));
      ripples.set([p.x,p.y,amount,age],i*4);
    }
    gl.uniform4fv(rippleLocation,ripples);
  }
  function layout() {
    w=frame.clientWidth; h=frame.clientHeight; density=devicePixelRatio;
    const from=frame.getBoundingClientRect(), r=orb.getBoundingClientRect();
    // Measured from the frame, so scrolling during the film doesn't move where the camera ends.
    box={left:r.left-from.left, top:r.top-from.top, width:r.width, height:r.height};
    const width=film?w:box.width, height=film?h:box.height;
    Object.assign(canvas.style,{
      left:(film?0:box.left)+'px', top:(film?0:box.top)+'px',
      width:width+'px',height:height+'px'
    });
    const scale=Math.min(film?2:3,devicePixelRatio*(film?1:1.5),Math.sqrt((film?2000000:1000000)/(width*height)));
    canvas.width=Math.round(width*scale);
    canvas.height=Math.round(height*scale);
    gl.viewport(0,0,canvas.width,canvas.height);
    gl.uniform2f(u.u_res,canvas.width,canvas.height);
    if (ready) draw();
  }

  function draw() {
    const t=time;
    const p0 = Math.max(0,Math.min(1,(t-3.45)/2)), pull = p0*p0*p0; // eases in and touches down on the second thump, at 5.45 s
    const age = Math.max(0,t-2.75);
    const energy = smooth(2.74,2.81,t)*Math.exp(-age*1.95);
    const rise = smooth(1.02,3.19,t);
    const fall = Math.max(0,(t-2.15)/0.60);
    const altitude = Math.max(1.65,0.62+0.54*h/w)*(1-Math.min(1,fall*fall))-0.065*Math.sin(11.6*age)*Math.exp(-age*5.7);
    let x=0, y=0, sx=1, sy=1, radius=1;
    if (film) {
      const half=Math.max(0.61,0.54*h/w)+0.15*smooth(0,3.3,t);
      const close=h/(2*half);
      const size=lerp(close,box.width/2,pull);
      sx=w/(2*size); sy=h/(2*size);
      x=-(box.left+box.width/2-w/2)*pull/size;
      y=(box.top+box.height/2-h/2)*pull/size-0.21*(1-smooth(1.4,2.95,t));
      radius=lerp(Math.hypot(sx+Math.abs(x),sy+Math.abs(y))+0.01,1,p0*p0*(1.6-.6*p0));
    }
    gl.uniform4f(u.view,x,y,sx,sy);
    gl.uniform1f(u.radius,radius);
    gl.uniform1f(u.t,t);
    gl.uniform4f(u.shot,rise,altitude,energy,pull);
    gl.uniform3f(u.look,lx*intensity,ly*intensity,intensity);
    const elapsed=t-spinStart;
    const angle=2*Math.PI*smooth(0,1.12,elapsed);
    const wakeStrength=smooth(0,.22,elapsed)*(1-smooth(.39,1.94,elapsed));
    gl.uniform4f(u.turn,Math.cos(angle),Math.sin(angle),wakeStrength,elapsed);
    updateRipples(t);
    gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
    gl.uniform1i(u.water,0);
    gl.drawArrays(gl.TRIANGLES,0,3);
    gl.uniform1i(u.water,1);
    gl.drawElements(gl.TRIANGLES,faces.length,gl.UNSIGNED_SHORT,0);
    if (!film) view.badge?.(canvas);
  }

  function tick(now) {
    if (failed || asleep() || !ready || (!film && paused)) return;
    const elapsed=now-last;
    if (elapsed>=1000/(film || taps.length || time-spinStart<1.12 ? 60 : 30)-1) {
      const dt=Math.min(elapsed/1000,0.08);
      time=film?(now-start)/1000:time+dt;
      last=now;
      if (film && time>=5.6) return finish(true);
      const follow=1-Math.exp(-dt*5);
      lx=lerp(lx,mx,follow);
      ly=lerp(ly,my,follow);
      intensity=lerp(intensity,hovering?1:0,hovering?follow:1-Math.exp(-dt*8));
      draw();
      beats();
    }
    raf=requestAnimationFrame(tick);
  }
  function resume() {
    cancelAnimationFrame(raf);
    if (!ready || failed || asleep()) return;
    last=performance.now();
    start=last-time*1000;
    ink.go(paused && !film);
    if (film && audible) playSound();
    if (film || !paused) raf=requestAnimationFrame(tick);
  }
  function finish(playTail=false) {
    film=false;
    if (!playTail) {
      audio.pause();
      time=Math.max(time,10);
      showAll();
    }
    hero.classList.remove('film');
    layout();
    resume();
  }
  function playSound() {
    if (audio.paused || Math.abs(audio.currentTime-time)>.15) audio.currentTime=time;
    // Browsers refuse sound until someone has clicked or typed. It then joins the film where that is.
    audio.play().then(()=>hold(false), err=>{ if (err.name==='NotAllowedError') hold(true); });
  }
  function label() {
    sound.setAttribute('aria-pressed',String(audible && !blocked));
    sound.querySelector('span').textContent=!audible?'Sound off':blocked?'Click for sound':'Sound on';
  }
  function hold(value) { blocked=value; label(); }
  function setSound(on) {
    audible=on;
    blocked=false;
    label();
    if (!on) silence();
    else if (ready && !paused && (film || time<audio.duration)) playSound();
  }
  label();
  sound.onclick=()=>{ setSound(blocked || !audible); try { localStorage.setItem('sound',audible?'on':'off'); } catch {} };
  for (const type of ['pointerup','keydown']) window.addEventListener(type,e=>{
    if (blocked && audible && !(e.target instanceof Node && sound.contains(e.target))) setSound(true);
  },true);
  skip.onclick=()=>{ finish(); replay.focus({preventScroll:true}); };
  window.addEventListener('keydown',e=>{
    if (e.key==='Escape' && inView && ready && !done) finish();
  });
  replay.onclick=()=>{
    silence();
    away=false; remote=false;
    view.replay?.();
    hideAll();
    paused=false; spin.disabled=false;
    film=true; time=0; spinStart=-10;
    release(); intensity=0;
    taps.length=0;
    hero.classList.add('film');
    layout(); resume(); skip.focus({preventScroll:true});
  };
  function setPause(value) {
    paused=value;
    spin.disabled=paused;
    if (paused) {
      release(); intensity=0;
      taps.length=0;
      if (!film) silence();
    }
    if (ready && paused && !film) {
      spinStart=-10;
      draw();
    }
    if (paused && !film) showAll();
    resume();
  }
  spin.onclick=e=>{
    if (film || paused || time-spinStart<1.12) return;
    if (e.detail) {
      const {x,y}=position(e);
      // The button overlaps the pool through the lower bowl and beside the foot.
      if (y>.17+.16*x*x && !onLetter(x,y)) return ripple(x,y);
    }
    spinStart=time;
    effect(swish);
  };
  reduce.addEventListener('change',()=>{
    if (reduce.matches && film) finish();
    setPause(reduce.matches);
  });
  function position(e) {
    const r=orb.getBoundingClientRect();
    return {x:2*(e.clientX-r.left)/r.width-1, y:2*(e.clientY-r.top)/r.height-1};
  }
  function release() { hovering=false; }
  window.addEventListener('pointermove',e=>{ if (!remote) look(e); },{passive:true});
  function look(e) {
    if (film || paused) return;
    const {x,y}=position(e);
    hovering=true;
    mx=Math.max(-1,Math.min(1,x/2.4)); my=Math.max(-1,Math.min(1,-y/2));
  }
  function ripple(x,y) {
    // Repeated clicks in the same spot should push the pool once, not stack spikes.
    if (taps.length && time-taps[0].time<.15 && Math.hypot(x-taps[0].x,y-taps[0].y)<.12) return;
    taps.unshift({x,y,time});
    effect(plop);
    if (taps.length>4) taps.pop();
  }
  canvas.addEventListener('click',e=>{
    if (film || paused || !ready) return;
    const {x,y}=position(e);
    if (Math.hypot(x,y)<=1 && y>=.17+.16*x*x) ripple(x,y);
  });
  document.addEventListener('pointerleave',release);
  window.addEventListener('blur',release);
  window.addEventListener('pointercancel',release);
  window.addEventListener('pointerup',e=>{ if(e.pointerType==='touch') release(); });
  // The welcome goes on after the film. If leaving cut it off, coming back picks it up there.
  let cut=false;
  function sleepOrWake() {
    if (failed) return;
    // Someone who scrolls past the film has seen enough of it.
    if (film && !inView) finish();
    if (asleep()) {
      cut=cut || (!film && !audio.paused);
      cancelAnimationFrame(raf);
      ink.stop();
      silence();
      release();
      return;
    }
    if (cut && audible && !film) audio.play().catch(()=>{});
    cut=false;
    resume();
  }
  document.addEventListener('visibilitychange',sleepOrWake);
  window.film = {
    hero, orb, view,
    get done() { return done; },
    get failed() { return failed; },
    skip() { if (!done && ready) finish(); },
    remote(on) { remote=on; release(); },
    // Without motion each picture is drawn once. A copy that comes later needs it again.
    redraw() { if (ready && paused && !film) { draw(); ink.go(true); } },
    away(on) { if (away!==on) { away=on; sleepOrWake(); } },
    wake() { if (blocked && audible) setSound(true); },
    look, release,
    // Where a click lands decides: the B spins, the blood ripples.
    tap(e) {
      if (film || paused || !ready) return;
      const {x,y}=position(e);
      if (Math.hypot(x,y)>1) return;
      if (y>.17+.16*x*x && !onLetter(x,y)) return ripple(x,y);
      if (Math.abs(x)<.42 && Math.abs(y)<.55 && time-spinStart>=1.12) { spinStart=time; effect(swish); }
    },
  };
  new IntersectionObserver(entries=>{
    const seen=entries[entries.length-1].isIntersecting;
    if (seen===inView) return;
    inView=seen;
    sleepOrWake();
  }).observe(frame);
  // Phones send a resize whenever scrolling hides the address bar. The hero keeps its size then.
  window.addEventListener('resize',()=>{
    if (frame.clientWidth!==w || frame.clientHeight!==h || devicePixelRatio!==density) {
      layout();
      if (failed || paused) ink.go(true);
    }
  });
  let mask;
  function onLetter(x,y) {
    if (!mask) {
      const ctx=document.createElement('canvas').getContext('2d');
      ctx.canvas.width=ctx.canvas.height=128;
      ctx.drawImage(letter,0,0,128,128);
      mask=ctx.getImageData(0,0,128,128).data;
    }
    const u=Math.floor((600.5+x*876)*128/1254);
    const v=Math.floor((639+y*876)*128/1254);
    return mask[4*(128*v+u)+3]>127;
  }
  const letter=new Image(), edge=new Image();
  letter.src='intro/letter.png';
  edge.src='gel-edge.png';
  Promise.all([letter.decode(),edge.decode()]).then(()=>{
    if (failed) return;
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,letter);
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D,gl.createTexture());
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR);
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,edge);
    gl.uniform1i(uniform('u_edge'),1);
    ready=true;
    hero.classList.add('live');
    hero.classList.toggle('film',film);
    layout();
    if (!film) { time=10; showAll(); }
    setPause(paused);
  }).catch(fallback);
})();
