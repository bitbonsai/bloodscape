(() => {
  'use strict';
  const $ = sel => document.querySelector(sel);
  const canvas = $('#stage'), main = $('main'), orb = $('#orb');
  const skip = $('#skip'), sound = $('#sound'), replay = $('#replay'), pause = $('#pause');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const audio = new Audio();
  audio.preload = 'none';
  audio.src = 'tide.m4a';
  let raf, failed = false;
  function fallback() {
    failed = true;
    cancelAnimationFrame(raf);
    audio.pause();
    canvas.hidden = true;
    main.className = '';
    $('footer').hidden = true;
  }
  canvas.addEventListener('webglcontextlost', fallback);
  const gl = canvas.getContext('webgl', { antialias: true, depth: true, powerPreference: 'low-power' });
  if (!gl) return fallback();

  const shared = `
    precision highp float;
    uniform float t;
    uniform vec4 shot; // rising swell, B altitude, impact envelope, camera pullback
    uniform vec4 view; // world center and half extents
    uniform vec4 hand; // x, z, strength, wake age
    uniform vec2 look;
    uniform bool water;
    varying vec3 pos, normal;
    varying float focus;
    const vec3 eye = vec3(0.,0.52,4.2);
    const vec3 fw = vec3(0.,-0.12287,-0.99242);
    const vec3 up = vec3(0.,0.99242,-0.12287);
  `;

  const VERT_SRC = shared + `
    attribute vec2 a_pos;
    float sq(float x) { return x*x; }
    float height(vec2 p) {
      float x=p.x, z=p.y;
      float d = z+0.12;
      float still = -0.438 - 0.025*x*x - 0.032*d*d;
      float dome = -0.307 - 0.137*x*x - 0.095*d*d + 0.048*smoothstep(0.0,0.85,z);
      float h = mix(still, dome, shot.x);
      float age = max(0.,t-1.0667);
      float r = length(vec2(x+0.014*sin(7.*z+0.7*t), 0.83*z+0.035*sin(5.*x-0.5*t)));
      float drop = length(p - vec2(0.,0.28));
      float crest = drop-0.54*age;
      h += smoothstep(0.,0.07,age)*exp(-1.28*age)*(
        0.022*exp(-sq(crest)*30.)*sin(42.*crest) - 0.026*exp(-sq(drop)*92.)*cos(15.*age));
      float hit = max(0.,t-2.75);
      float front = r - 0.22 - 0.85*hit;
      h += shot.z * (0.039*exp(-sq(front)*18.)*cos(23.*front) - 0.049*exp(-r*r*9.));
      float wave = r-0.565 + 0.024*cos(12.*x+3.*z+t) + 0.005*sin(35.*x+9.*z-1.7*t);
      float ripple = 0.008*exp(-wave*wave*62.)*sin(39.*wave-1.65*t+0.22*sin(23.*x));
      float foot = length((p-vec2(-0.2,0.11))*vec2(1.,0.73));
      h += smoothstep(2.71,2.95,t)*smoothstep(-0.1,0.33,z)*(ripple + 0.007*exp(-155.*sq(foot-0.18)));
      float dist = length(p-hand.xy);
      float wake = dist-0.49*hand.w;
      h += hand.z * (0.011*cos(wake*25.)*exp(-wake*wake*12.) - 0.025*exp(-dist*dist*20.));
      return h + 0.0035*sin(6.*x-0.72*t)*sin(4.5*z+x+0.42*t);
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
              0.096,0.062,vec3(1.85,1.3,1.15),vec3(1.7,0.17,0.08));
      env += taperedSoftbox(R,normalize(vec3(0.253,0.105,-1.0)),vec3(1.,-0.14,0.25),
              0.094,0.057,vec3(1.9,1.38,1.22),vec3(1.5,0.15,0.08));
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

    // Shade a 3D hit point on the translucent ruby liquid surface
    vec3 shadeLiquid(vec3 P, vec3 rd) {
      vec3 N = normalize(normal);
      float NdotV = clamp(dot(N, -rd), 0.001, 1.0);
      float fresnel = F0 + (1.0 - F0) * pow(1.0 - NdotV, 5.0);

      // --- 1. Reflection (studio softboxes + real reflection of dry ivory B) ---
      vec3 R = reflect(rd, N);
      vec2 drift = 0.035*vec2(sin(t*0.85),cos(t*0.73)) + look*vec2(0.13,0.077);
      vec3 reflCol = evalStudioEnv(normalize(R + vec3(drift,0.0)));
      // A long red scrim grazes the moving edges of the wave.
      float streak = R.y - 0.22 + 0.11*R.x + 0.08*sin(t*0.72+R.x*4.);
      reflCol += vec3(0.95,0.025,0.016)*exp(-streak*streak*660.)*exp(-4.*R.x*R.x);

      // Intersect reflected ray with upright ivory B at z = 0
      if (R.z < -0.02 && P.z > 0.005) {
        float tRef = -P.z / R.z;
        if (tRef > 0.0 && tRef < 2.2) {
          vec3 Pr = P + R * tRef - vec3(0.,shot.y,0.);
          if (Pr.y > -0.525 && Pr.y < 0.52 && abs(Pr.x) < 0.44) {
            float blur = 0.006 + tRef * 0.032;
            float bRef = sampleLetterSoft(Pr.xy, blur);
            if (bRef > 0.001) {
              float distFade = exp(-tRef * 1.85);
              vec3 bCol = IVORY_LIN * vec3(0.96, 0.84, 0.78) * (0.42 + 0.58 * distFade);
              reflCol = mix(reflCol, bCol, bRef * 0.13 * distFade);
            }
          }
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
      
      vec2 caustic = (P.xz-vec2(0.18+look.x*0.33,0.8+0.07*sin(t)))*vec2(4.5,6.0);
      float pool = exp(-dot(caustic,caustic));
      float light = 0.028 + 0.032*max(0.,-T.z) + 0.24*focus + pool*(1.15 + 3.2*focus);
      // Project a narrow backlight through the refracted ray into the ruby volume.
      vec2 under = P.xz + T.xz*(0.23/max(0.1,-T.y));
      float ribbon = under.y + 0.32*under.x - 0.42 - 0.17*sin(2.7*under.x+t*0.67);
      light += exp(-ribbon*ribbon*72.) * (0.25 + 2.8*focus);
      vec3 refrCol = exp(-SIGMA_A*(1.15 + 4.0*depth*depth))*light;

      // Combine refracted ruby volume with physically weighted Fresnel specular reflection
      vec3 col = refrCol * (1.0 - fresnel) + reflCol * fresnel;

      // Grazing Fresnel crimson rim sheen on the curved dome horizon
      float grazing = pow(1.0 - NdotV, 4.0);
      col += vec3(0.091, 0.0008, 0.002) * grazing * (1.0 - smoothstep(0.25, 1.10, P.z));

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

    void main() {
      vec2 uv = gl_FragCoord.xy/u_res;
      vec2 q = view.xy + (2.*uv-1.)*view.zw;
      float px = 2.*view.w/u_res.y;
      float rad = length(q);
      float mask = 1.-smoothstep(radius-px,radius,rad);
      if (mask<=0.) discard;
      vec3 behindCol = water ? shadeLiquid(pos,normalize(pos-eye)) : evalBackdrop(q);
      float dawn = smoothstep(0.0,2.7,t);
      behindCol *= mix(0.012,1.,dawn*dawn) + 0.1*shot.z;
      behindCol += vec3(0.0028,0.0026,0.0027)*(1.-dawn);
      if (t < 1.0667) {
        float a = t/1.0667;
        vec2 bead = (q-vec2(0.,0.335-0.847*a*a))/vec2(0.011,0.014+0.006*a);
        float rr=dot(bead,bead);
        if (rr<1.0) {
          vec3 n=vec3(bead,sqrt(1.-rr));
          float glint=pow(max(0.,dot(n,normalize(vec3(-0.45,0.6,0.72)))),56.);
          vec3 ruby=vec3(0.29,0.001,0.002)*(rr+max(0.,-bead.y))+vec3(2.,1.4,1.1)*glint;
          behindCol=mix(behindCol,ruby,smoothstep(0.1,0.65,a)*(1.-smoothstep(0.72,1.,rr)));
        }
      }
      vec3 col = behindCol;
      if (t>2.24 && abs(q.x)<0.48) {
        vec2 Pb = q-vec2(0.,shot.y);
        float dryAlpha = sampleLetterAA(Pb,px).a;
        float contact = -0.232 - 0.118*q.x*q.x + 0.004*cos(31.*q.x+t) + 0.036*shot.z + 0.007*sin(t*1.6);
        float depth = max(0., contact-q.y);
        float landed = smoothstep(2.742,2.78,t);
      float edge = -0.102 + 0.030 * smoothstep(0.420,0.493,-Pb.y);
      float wet = landed*smoothstep(edge-0.017,edge+0.009,Pb.x) * smoothstep(0.,0.005,depth);
      vec3 dry = shadeDryLetter(Pb, -0.515-shot.y) * vec3(4.0,2.4,1.55);
      vec3 trans = exp(-SIGMA_A * (0.46 + 2.95*depth));
      float bevel = sampleLetterSoft(Pb+vec2(-0.023,0.018),0.015);
      float shine = exp(-95.0*(Pb.x-0.212-0.056*look.x)*(Pb.x-0.212-0.056*look.x));
      vec3 enamel = vec3(1.0,0.032,0.018) * (0.055+0.89*shine+0.32*(1.0-bevel));
      vec3 submerged = enamel * trans + behindCol*0.105;
      submerged += vec3(0.36,0.022,0.007) * exp(-depth*55.0);
      // Thin pool at the foot catches a warm reflection at the contact line.
      vec2 base = (Pb - vec2(-0.065,-0.487))*vec2(1.0,6.6);
      float edgeDist = length(base) - 0.39 + 0.028*sin(21.0*Pb.x);
      float roll = exp(-edgeDist*edgeDist*560.0);
      float key = exp(-28.0*(Pb.x+0.338)*(Pb.x+0.338));
      behindCol += landed*vec3(0.33,0.022,0.009)*roll*(0.14+key);
      behindCol += landed*vec3(0.19,0.057,0.038)*key*exp(-abs(Pb.y+0.508)*91.0);
      col = mix(behindCol,mix(dry,submerged,wet),dryAlpha);
      }


      col *= 1.-0.36*smoothstep(0.75,1.,rad)*shot.w;
      col = pow(filmicToneMap(max(col,0.)),vec3(1./2.2));
      float rim = 1.-smoothstep(0.,px*2.5,radius-rad);
      col += vec3(0.18,0.08,0.065)*rim*shot.w;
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
  const u = Object.fromEntries(['view','radius','water','t','shot','hand','look','u_res'].map(k=>[k,uniform(k)]));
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

  let ready=false, film=!reduce.matches, paused=reduce.matches, audible=false;
  let time=film ? 0 : 6, last=0, box, w, h, start=0;
  let mx=0, my=0, lx=0, ly=0, wake=-10, hx=0, hz=0;
  function layout() {
    w=main.clientWidth; h=main.clientHeight;
    box=orb.getBoundingClientRect();
    const {left,top}=main.getBoundingClientRect();
    const width=film?w:box.width, height=film?h:box.height;
    Object.assign(canvas.style,{
      left:(film?0:box.left-left)+'px', top:(film?0:box.top-top)+'px',
      width:width+'px',height:height+'px'
    });
    const scale=Math.min(devicePixelRatio,2,Math.sqrt((film?1300000:485000)/(width*height)));
    canvas.width=Math.round(width*scale);
    canvas.height=Math.round(height*scale);
    gl.viewport(0,0,canvas.width,canvas.height);
    gl.uniform2f(u.u_res,canvas.width,canvas.height);
    if (ready) draw();
  }

  function draw() {
    const t=time;
    const pull = smooth(3.12,5.25,t);
    const age = Math.max(0,t-2.75);
    const energy = smooth(2.74,2.81,t)*Math.exp(-age*1.95);
    const rise = smooth(1.02,3.31,t)+0.13*energy*Math.sin(age*12);
    const fall = Math.max(0,(t-2.26)/0.49);
    const altitude = 1.65*(1-Math.min(1,fall*fall))-0.052*Math.sin(15*age)*Math.exp(-age*5);
    let x=0, y=0, sx=1, sy=1, radius=1;
    if (film) {
      const frame=main.getBoundingClientRect();
      const half=Math.max(0.61,0.54*h/w)+0.15*smooth(0,3.3,t);
      const close=h/(2*half);
      const size=lerp(close,box.width/2,pull);
      sx=w/(2*size); sy=h/(2*size);
      x=-(box.left-frame.left+box.width/2-w/2)*pull/size;
      y=(box.top-frame.top+box.height/2-h/2)*pull/size-0.21*(1-smooth(1.4,2.95,t));
      radius=lerp(Math.hypot(sx+Math.abs(x),sy+Math.abs(y))+0.01,1,smooth(3.18,4.59,t));
    }
    gl.uniform4f(u.view,x,y,sx,sy);
    gl.uniform1f(u.radius,radius);
    gl.uniform1f(u.t,t);
    gl.uniform4f(u.shot,rise,altitude,energy,pull);
    gl.uniform2f(u.look,lx,ly);
    const dt=Math.max(0,t-wake);
    gl.uniform4f(u.hand,hx,hz,Math.exp(-dt*1.75),dt);
    gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
    gl.uniform1i(u.water,0);
    gl.drawArrays(gl.TRIANGLES,0,3);
    gl.uniform1i(u.water,1);
    gl.drawElements(gl.TRIANGLES,faces.length,gl.UNSIGNED_SHORT,0);
  }

  function tick(now) {
    if (failed || document.hidden || !ready || (!film && paused)) return;
    const elapsed=now-last;
    if (elapsed>=1000/(film?60:30)-1) {
      const dt=Math.min(elapsed/1000,0.08);
      time=film?(now-start)/1000:time+dt;
      last=now;
      if (film && time>=5.5) return finish();
      lx=lerp(lx,mx,1-Math.exp(-dt*6));
      ly=lerp(ly,my,1-Math.exp(-dt*6));
      draw();
    }
    raf=requestAnimationFrame(tick);
  }
  function resume() {
    cancelAnimationFrame(raf);
    if (!ready || failed || document.hidden) return;
    last=performance.now();
    start=last-time*1000;
    if (film && audible) playSound();
    if (film || !paused) raf=requestAnimationFrame(tick);
  }
  function finish() {
    audio.pause();
    film=false;
    time=Math.max(time,5.5);
    main.classList.remove('film');
    layout();
    resume();
  }
  function playSound() {
    audio.currentTime=time;
    audio.play().catch(()=>{ if (film && audible && !document.hidden) setSound(false); });
  }
  function setSound(on) {
    audible=on;
    sound.setAttribute('aria-pressed',String(on));
    sound.textContent=on?'Sound on':'Sound off';
    if (on && ready) playSound(); else audio.pause();
  }
  sound.onclick=()=>setSound(!audible);
  skip.onclick=finish;
  window.addEventListener('keydown',e=>{ if (e.key==='Escape' && film) finish(); });
  replay.onclick=()=>{
    film=true; time=0; wake=-10; mx=my=lx=ly=0;
    main.classList.add('film');
    layout(); resume(); skip.focus({preventScroll:true});
  };
  function setPause(value) {
    paused=value;
    pause.textContent=paused?'Resume motion':'Pause motion';
    pause.setAttribute('aria-pressed',String(paused));
    resume();
  }
  pause.onclick=()=>setPause(!paused);
  reduce.addEventListener('change',()=>{
    if (reduce.matches && film) finish();
    setPause(reduce.matches);
  });
  function move(e) {
    if (film || paused) return;
    const r=orb.getBoundingClientRect();
    const x=2*(e.clientX-r.left)/r.width-1, y=2*(e.clientY-r.top)/r.height-1;
    const near=1-smooth(1,1.9,Math.hypot(x,y));
    mx=x*near; my=y*near;
    if (near && Math.abs(x)<1.07 && y>-.2 && y<1.08) {
      hx=x*0.86; hz=Math.max(0.04,Math.min(1.32,(y-0.19)*1.95)); wake=time;
    }
  }
  window.addEventListener('pointermove',move,{passive:true});
  canvas.addEventListener('pointerdown',move);
  document.addEventListener('pointerleave',()=>{mx=my=0;});
  window.addEventListener('pointerup',e=>{ if(e.pointerType==='touch') mx=my=0; });
  document.addEventListener('visibilitychange',()=>{
    if (document.hidden) { cancelAnimationFrame(raf); audio.pause(); }
    else resume();
  });
  window.addEventListener('resize',layout);
  const letter=new Image();
  letter.onerror=fallback;
  letter.onload=()=>{
    if (failed) return;
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,letter);
    ready=true;
    main.classList.add('live');
    main.classList.toggle('film',film);
    layout();
    setPause(paused);
  };
  letter.src='intro/letter.png';
})();
