(() => {
  'use strict';

  const $ = (s) => document.querySelector(s);
  const main = $('main');
  const sky = $('#sky');
  const orb = $('#orb');
  const badgeEl = $('#badge');
  const canvas = $('#stage');
  const video = $('#clip');
  const fallbackVideo = $('#fallback-clip');
  const filmUi = $('#film-ui');
  const skipBtn = $('#skip');
  const soundBtn = $('#sound');
  const watchBtn = $('#watch');
  const header = $('header');
  const footer = $('footer');

  const DURATION = 4.45;
  const PULL_START = 3.04;
  const PULL_DUR = 1.41;
  const MAX_INTRO_PIXELS = 1100000;
  const MAX_BADGE_PIXELS = 589824; // 768x768 cap at rest
  const INTRO_FPS_CAP = 60;
  const BADGE_IDLE_FPS = 30;
  const BADGE_ACTIVE_FPS = 45;
  const MAX_IMPULSES = 6;

  const params = new URLSearchParams(location.search);
  const reduceQuery = matchMedia('(prefers-reduced-motion: reduce)');

  let reducedMotion = reduceQuery.matches;
  let webglReady = false;
  let gl = null;
  let prog = null;
  let loc = null;
  let vbo = null;
  let textures = {};

  let hasVideo = false;
  let hasBadge = false;
  let hasLetter = false;
  let hasWater = false;
  let videoFailed = false;
  let lastVideoTime = -1;

  let mode = 'badge'; // 'intro' | 'badge'
  let introTime = DURATION;
  let introPaused = false;
  let useClockFallback = false;
  let clockOrigin = 0;
  let livingClock = 0;
  let rafId = 0;
  let lastRafNow = 0;
  let lastDrawNow = 0;
  let userUnmuted = false;

  // Pointer & viscous wave state (in normalized badge UV 0..1)
  const pointer = {
    tx: 0.5,
    ty: 0.68,
    x: 0.5,
    y: 0.68,
    vx: 0,
    vy: 0,
    proxTarget: 0,
    prox: 0,
    lastSpawnX: -10,
    lastSpawnY: -10,
    lastSpawnClock: -10,
    activeUntil: 0,
  };

  // Ring buffer of 6 viscous wave impulses: [x, y, startClock, strength]
  const impulses = new Float32Array(MAX_IMPULSES * 4);
  for (let i = 0; i < MAX_IMPULSES; i++) {
    impulses[i * 4 + 2] = -100;
  }
  let impulseCursor = 0;

  const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
  const clamp01 = (v) => clamp(v, 0, 1);
  const smoothstep = (e0, e1, x) => {
    const t = clamp01((x - e0) / (e1 - e0));
    return t * t * (3 - 2 * t);
  };
  const quintic = (v) => {
    const t = clamp01(v);
    return t * t * t * (10 - 15 * t + 6 * t * t);
  };

  function getLayout() {
    const w = main.clientWidth || innerWidth;
    const h = main.clientHeight || innerHeight;
    const narrow = w <= h;
    const orbX = w * (narrow ? 0.5 : 0.74);
    const orbY = h * (narrow ? 0.36 : 0.48);
    const orbSize = Math.min(w * (narrow ? 0.79 : 0.4), h * (narrow ? 0.48 : 0.73));
    return { w, h, narrow, orbX, orbY, orbSize };
  }

  // --- WebGL Shaders (shared between full-viewport intro & living circular badge) ---
  const VERT_SRC = `
    attribute vec2 a_pos;
    varying vec2 v_uv;
    void main() {
      v_uv = a_pos * 0.5 + 0.5;
      gl_Position = vec4(a_pos, 0.0, 1.0);
    }
  `;

  const FRAG_SRC = `
    #ifdef GL_FRAGMENT_PRECISION_HIGH
    precision highp float;
    #else
    precision mediump float;
    #endif

    varying vec2 v_uv;

    uniform vec2 u_res;
    uniform vec2 u_center;
    uniform float u_size;
    uniform float u_radius;
    uniform float u_pull;
    uniform float u_introTime;
    uniform float u_clock;
    uniform float u_badgeMix;
    uniform float u_hasVideo;
    uniform float u_hasBadge;
    uniform float u_hasLetter;
    uniform float u_hasWater;

    uniform vec2 u_ptr;
    uniform vec2 u_ptrVel;
    uniform float u_ptrProx;
    uniform vec4 u_impulses[6];

    uniform sampler2D u_video;
    uniform sampler2D u_badge;
    uniform sampler2D u_letter;
    uniform sampler2D u_water;

    float domeHorizon(float x) {
      float dx = x - 0.5;
      return 0.612 + 0.35 * dx * dx;
    }

    // Thick translucent ruby candy heightfield: slow viscous ambient swell + pointer response
    float liquidHeight(vec2 q, float t) {
      // Gentle multi-directional viscous swell
      float h = 0.0;
      h += sin(q.x * 7.8 + q.y * 5.2 - t * 0.58) * 0.32;
      h += sin(q.x * -5.9 + q.y * 10.6 + t * 0.44) * 0.24;
      h += cos((q.x - 0.52) * 13.0 - (q.y - 0.69) * 15.0 - t * 0.78) * 0.16;

      // Subtle concentric breathing around the submerged base of the B
      vec2 baseRel = (q - vec2(0.52, 0.71)) * vec2(1.0, 2.55);
      float rB = length(baseRel);
      h += sin(rB * 17.5 - t * 0.88) * exp(-rB * 2.5) * 0.22;

      // Smooth viscous hover depression & directional glide under pointer proximity
      vec2 dp = (q - u_ptr) * vec2(1.0, 1.9);
      float rp2 = dot(dp, dp);
      h += -exp(-rp2 * 13.0) * 0.58 * u_ptrProx;
      h += clamp(dot(dp, u_ptrVel), -0.35, 0.35) * exp(-rp2 * 9.5) * 1.65 * u_ptrProx;

      // Damped circular viscous ripples from pointer/touch movement
      for (int i = 0; i < 6; i++) {
        vec4 imp = u_impulses[i];
        float age = t - imp.z;
        if (imp.w > 0.001 && age > 0.0 && age < 4.6) {
          vec2 d = (q - imp.xy) * vec2(1.0, 2.15);
          float r = length(d);
          float front = age * 0.23;
          float band = exp(-abs(r - front) * 9.2);
          float env = band * exp(-age * 1.02) * exp(-r * 1.75) * smoothstep(0.0, 0.09, age);
          h += sin((r - front) * 32.0) * env * imp.w * 1.2;
        }
      }
      return h;
    }

    // Procedural dark-ruby WebGL intro fallback if bloodscape.mp4 is buffering or unavailable
    vec3 sampleProceduralIntro(vec2 uv, float t, float pull) {
      vec3 bg = vec3(0.043, 0.035, 0.039); // #0b090a
      float warm = smoothstep(0.0, 1.85, t) * (1.0 - 0.35 * pull);
      float radial = length((uv - vec2(0.5, 0.64)) * vec2(0.95, 1.2));
      vec3 col = mix(vec3(0.32, 0.015, 0.045) * (0.35 + 0.85 * warm), bg, smoothstep(0.05, 0.85, radial));

      // Rising ruby swell surface
      float swellLift = smoothstep(1.35, 2.75, t) * 0.095;
      float horizon = domeHorizon(uv.x) + 0.085 - swellLift;
      float poolMask = smoothstep(horizon - 0.025, horizon + 0.035, uv.y);

      if (poolMask > 0.001) {
        vec2 wuv = vec2(fract(uv.x * 0.85 + 0.075), clamp((uv.y - horizon) / 0.36, 0.01, 0.99));
        vec3 poolCol = vec3(0.18, 0.008, 0.025);
        if (u_hasWater > 0.5) {
          vec4 wt = texture2D(u_water, wuv);
          poolCol = mix(poolCol, wt.rgb * vec3(1.05, 0.62, 0.65), wt.a * 0.72);
        }
        // Subtle drop impact ripples (1.05s .. 3.2s)
        float rt = max(0.0, t - 1.05);
        float r = length((uv - vec2(0.5, horizon + 0.07)) * vec2(1.0, 3.2));
        float ring = sin((r - rt * 0.28) * 38.0) * exp(-abs(r - rt * 0.28) * 11.0) * exp(-rt * 0.95) * smoothstep(0.0, 0.08, rt);
        poolCol += vec3(0.65, 0.14, 0.18) * max(0.0, ring) * 0.55;
        col = mix(col, poolCol, poolMask);
      }

      // Falling subtle ruby drop (0.65s .. 1.07s)
      if (t >= 0.62 && t <= 1.08) {
        float dp = clamp((t - 0.62) / 0.44, 0.0, 1.0);
        float dy = 0.06 + dp * dp * (horizon + 0.02 - 0.06);
        vec2 dr = (uv - vec2(0.5, dy)) * vec2(1.35, 0.72 - 0.18 * dp);
        float dMask = smoothstep(0.012, 0.004, length(dr)) * smoothstep(0.0, 0.12, dp) * (1.0 - smoothstep(0.92, 1.0, dp));
        col = mix(col, vec3(0.82, 0.16, 0.22), dMask);
      }

      // Ivory B landing (2.50s .. 2.75s)
      if (t >= 2.50 && u_hasLetter > 0.5) {
        float f = clamp((t - 2.50) * 60.0, 0.0, 15.0);
        float off = f < 5.0 ? (1080.0 - 33.4 * f)
                  : f < 10.0 ? (913.0 - 73.0 * (f - 5.0))
                  : (548.0 - 109.6 * (f - 10.0));
        vec2 luv = vec2(uv.x, uv.y + off / 1254.0);
        if (luv.x >= 0.0 && luv.x <= 1.0 && luv.y >= 0.0 && luv.y <= 1.0) {
          vec4 lt = texture2D(u_letter, luv);
          float sub = smoothstep(horizon, horizon + 0.06, uv.y) * smoothstep(0.43, 0.47, uv.x);
          vec3 bCol = mix(lt.rgb, lt.rgb * vec3(0.68, 0.07, 0.11), sub * 0.85);
          col = mix(col, bCol, lt.a);
        }
      }
      return col;
    }

    vec3 sampleIntroFrame(vec2 uv, vec2 s, float t, float pull) {
      if (u_hasVideo < 0.5) {
        return sampleProceduralIntro(uv, t, pull);
      }

      // Extend only outer liquid shoulders horizontally; keep center B at exact 1:1 proportions.
      float inset = 0.15 * (1.0 - pull);
      float coreHalf = 0.5 - inset;
      float edgeHalf = max(0.5, max(u_center.x, u_res.x - u_center.x) / max(u_size, 1.0));

      float vx = uv.x;
      if (s.x < -coreHalf && inset > 0.0005) {
        float k = clamp((-s.x - coreHalf) / max(edgeHalf - coreHalf, 0.001), 0.0, 1.0);
        vx = inset * (1.0 - k);
      } else if (s.x > coreHalf && inset > 0.0005) {
        float k = clamp((s.x - coreHalf) / max(edgeHalf - coreHalf, 0.001), 0.0, 1.0);
        vx = 1.0 - inset * (1.0 - k);
      }

      vec3 col;
      if (uv.y < 0.0) {
        // Seamless dark ruby sky extension above the 1254x1254 frame
        col = texture2D(u_video, vec2(0.004, 0.004)).rgb;
        // Seamless ivory B descent above the square frame (2.50s .. 2.75s)
        if (t >= 2.50 && t < 2.75 && u_hasLetter > 0.5) {
          float f = (t - 2.50) * 60.0;
          float off = f < 5.0 ? (1080.0 - 33.4 * f)
                    : f < 10.0 ? (913.0 - 73.0 * (f - 5.0))
                    : (548.0 - 109.6 * (f - 10.0));
          vec2 luv = vec2(uv.x, uv.y + off / 1254.0);
          if (luv.x >= 0.0 && luv.x <= 1.0 && luv.y >= 0.0 && luv.y <= 1.0) {
            vec4 lt = texture2D(u_letter, luv);
            col = mix(col, lt.rgb, lt.a);
          }
        }
      } else if (uv.y > 1.0) {
        col = texture2D(u_video, vec2(clamp(vx, 0.002, 0.998), 0.996)).rgb;
      } else {
        col = texture2D(u_video, vec2(clamp(vx, 0.002, 0.998), clamp(uv.y, 0.002, 0.998))).rgb;
      }

      // Soft bottom foreground shadow into #0b090a while full-bleed
      if (pull < 0.995) {
        float shade = smoothstep(0.78, 1.02, uv.y) * (1.0 - pull);
        col = mix(col, vec3(0.043, 0.035, 0.039), shade);
      }
      return col;
    }

    void main() {
      // Top-left CSS pixel coordinates
      vec2 p = vec2(v_uv.x * u_res.x, (1.0 - v_uv.y) * u_res.y);
      vec2 rel = p - u_center;
      float dist = length(rel);
      float clipA = smoothstep(u_radius + 0.85, u_radius - 0.85, dist);
      if (clipA <= 0.001) {
        gl_FragColor = vec4(0.0);
        return;
      }

      vec2 s = rel / max(u_size, 1.0);
      vec2 uv = s + 0.5;

      // Liquid surface gradient (shared across intro & badge)
      float eps = 0.0065;
      float hC = liquidHeight(uv, u_clock);
      float hX = liquidHeight(uv + vec2(eps, 0.0), u_clock);
      float hY = liquidHeight(uv + vec2(0.0, eps), u_clock);
      vec2 grad = vec2(hX - hC, hY - hC) / eps;

      // Base dome curvature normal for thick convex candy meniscus
      float domeY = domeHorizon(uv.x);
      vec3 baseN = normalize(vec3(
        (uv.x - 0.5) * 0.42,
        -0.34 + (uv.y - domeY) * 1.15,
        1.0
      ));
      vec3 N = normalize(baseN + vec3(-grad.x * 0.032, -grad.y * 0.026, 0.0));
      vec3 V = vec3(0.0, 0.0, 1.0);

      // --- Sample & shade badge layer (settled art with live candy liquid) ---
      vec3 badgeCol = vec3(0.098, 0.0, 0.02);
      float dryBMask = 0.0;
      float liquidMask = 0.0;

      if (u_badgeMix > 0.001 && u_hasBadge > 0.5) {
        vec2 buv = clamp(uv, 0.001, 0.999);
        vec3 rawBadge = texture2D(u_badge, buv).rgb;

        // Exact dry ivory B mask: inside letter.png AND bright warm ivory in badge.webp.
        // Submerged lower-right bowl is ruby-tinted (low g,b), so it stays in the liquid!
        float letterA = u_hasLetter > 0.5 ? texture2D(u_letter, buv).a : 0.0;
        float ivoryWhiteness = smoothstep(0.46, 0.70, min(rawBadge.g, rawBadge.b));
        dryBMask = letterA * ivoryWhiteness;

        float inPool = smoothstep(domeY - 0.018, domeY + 0.036, uv.y);
        float bottomFade = 1.0 - smoothstep(0.90, 1.02, uv.y) * 0.55;
        liquidMask = inPool * (1.0 - dryBMask) * bottomFade;

        // Viscous liquid refraction (zero distortion on dry B, guarded against ivory bleed)
        float refractRamp = smoothstep(domeY + 0.002, domeY + 0.055, uv.y) * (1.0 - dryBMask);
        float amp = (0.00155 + 0.00145 * u_ptrProx) * refractRamp;
        vec2 ruv = clamp(buv + grad * amp, 0.002, 0.998);
        vec3 refracted = texture2D(u_badge, ruv).rgb;

        // Guard: if displaced sample lands on dry ivory B, fall back cleanly to rawBadge
        float sampleLetterA = u_hasLetter > 0.5 ? texture2D(u_letter, ruv).a : 0.0;
        float sampleDry = sampleLetterA * smoothstep(0.46, 0.70, min(refracted.g, refracted.b));
        vec3 liqCol = mix(refracted, rawBadge, clamp(sampleDry * 1.4, 0.0, 1.0));

        // Translucent dark ruby candy subsurface depth
        vec2 ptrDelta = u_ptr - uv;
        float ptrGlow = exp(-dot(ptrDelta * vec2(1.0, 1.55), ptrDelta * vec2(1.0, 1.55)) * 6.5) * u_ptrProx;
        float crest = smoothstep(0.0, 0.75, hC * 0.45 + 0.35);
        vec3 rubySSS = vec3(0.44, 0.012, 0.048) * (0.055 * crest + 0.16 * ptrGlow) * liquidMask;
        liqCol += rubySSS;

        // Animated glossy candy specular highlights (dual-lobe)
        vec3 L1 = normalize(vec3(
          -0.28 + sin(u_clock * 0.34) * 0.16 + (u_ptr.x - 0.5) * 0.75 * u_ptrProx,
          -0.66 + cos(u_clock * 0.27) * 0.08 + (u_ptr.y - 0.65) * 0.48 * u_ptrProx,
          0.68
        ));
        vec3 H1 = normalize(L1 + V);
        float specTight = pow(max(dot(N, H1), 0.0), 88.0);
        float specSheen = pow(max(dot(N, H1), 0.0), 20.0);

        // Secondary drifting rim glint along the curved dome crest
        vec3 L2 = normalize(vec3(
          0.42 + cos(u_clock * 0.41) * 0.22 - (u_ptr.x - 0.5) * 0.45 * u_ptrProx,
          -0.54 + sin(u_clock * 0.31) * 0.1,
          0.72
        ));
        vec3 H2 = normalize(L2 + V);
        float specRim = pow(max(dot(N, H2), 0.0), 56.0);
        float crestBand = exp(-pow((uv.y - (domeY + 0.025)) * 15.0, 2.0));

        float fresnel = pow(1.0 - max(dot(N, V), 0.0), 2.6);
        vec3 gloss = vec3(1.0, 0.84, 0.80) * specTight * (0.24 + 0.22 * u_ptrProx)
                   + vec3(0.92, 0.16, 0.24) * specSheen * (0.11 + 0.14 * u_ptrProx)
                   + vec3(1.0, 0.68, 0.64) * specRim * (0.10 + 0.18 * crestBand)
                   + vec3(0.75, 0.08, 0.14) * fresnel * 0.08;

        liqCol += gloss * liquidMask;

        // Keep dry ivory B 100% still and edges razor-clean at rest
        badgeCol = mix(liqCol, rawBadge, dryBMask);
      }

      // --- Sample & shade intro layer ---
      vec3 col = badgeCol;
      if (u_badgeMix < 0.999) {
        vec3 introCol = sampleIntroFrame(uv, s, u_introTime, u_pull);

        // Share subtle real-time glossy candy highlight on the liquid pool during intro
        float introPool = smoothstep(0.56, 0.67, uv.y) * (1.0 - smoothstep(0.95, 1.08, uv.y));
        float introDry = 0.0;
        if (u_introTime > 2.70 && u_hasLetter > 0.5 && uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0) {
          float la = texture2D(u_letter, uv).a;
          introDry = la * smoothstep(0.46, 0.70, min(introCol.g, introCol.b));
        }
        vec3 Li = normalize(vec3(
          -0.25 + sin(u_clock * 0.4) * 0.14 + (u_ptr.x - 0.5) * 0.65 * u_ptrProx,
          -0.64,
          0.72
        ));
        vec3 Hi = normalize(Li + V);
        float iSpec = pow(max(dot(N, Hi), 0.0), 72.0);
        float iSheen = pow(max(dot(N, Hi), 0.0), 18.0);
        introCol += (vec3(1.0, 0.80, 0.76) * iSpec * 0.18 + vec3(0.88, 0.14, 0.22) * iSheen * 0.08)
                  * introPool * (1.0 - introDry) * (0.45 + 0.55 * u_ptrProx);

        col = mix(introCol, badgeCol, u_badgeMix);
      }

      // Subtle circular badge inner rim & bottom shadow matching living.html (#orb:after)
      if (u_pull > 0.55) {
        float rimFade = smoothstep(0.55, 1.0, u_pull);
        float dEdge = u_radius - dist;
        // Soft bottom inner shadow (#0e0002)
        float botShadow = smoothstep(0.35, 1.0, rel.y / max(u_radius, 1.0))
                        * smoothstep(u_radius * 0.22, 0.0, dEdge) * 0.48 * rimFade;
        col = mix(col, vec3(0.055, 0.0, 0.008), botShadow);
        // Crisp 1px #ff967a inner rim
        float rimLine = smoothstep(1.6, 0.35, dEdge) * smoothstep(-0.3, 0.45, dEdge) * 0.46 * rimFade;
        col = mix(col, vec3(1.0, 0.588, 0.478), rimLine);
      }

      gl_FragColor = vec4(col * clipA, clipA);
    }
  `;

  function compileShader(type, src) {
    const sh = gl.createShader(type);
    if (!sh) return null;
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
      gl.deleteShader(sh);
      return null;
    }
    return sh;
  }

  function createTexture(unit) {
    const tex = gl.createTexture();
    gl.activeTexture(gl.TEXTURE0 + unit);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    // 1x1 dark ruby placeholder
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([25, 0, 5, 255]));
    return tex;
  }

  function uploadImageTexture(tex, unit, source) {
    if (!gl || !tex) return;
    gl.activeTexture(gl.TEXTURE0 + unit);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
  }

  function initWebGL() {
    if (params.get('fallback') === '1') return false;
    const opts = { alpha: true, antialias: true, depth: false, stencil: false, premultipliedAlpha: true, powerPreference: 'default' };
    gl = canvas.getContext('webgl', opts) || canvas.getContext('experimental-webgl', opts);
    if (!gl) return false;

    const vs = compileShader(gl.VERTEX_SHADER, VERT_SRC);
    const fs = compileShader(gl.FRAGMENT_SHADER, FRAG_SRC);
    if (!vs || !fs) return false;

    prog = gl.createProgram();
    gl.attachShader(prog, vs);
    gl.attachShader(prog, fs);
    gl.linkProgram(prog);
    gl.deleteShader(vs);
    gl.deleteShader(fs);
    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
      gl.deleteProgram(prog);
      prog = null;
      return false;
    }

    gl.useProgram(prog);
    vbo = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    const aPos = gl.getAttribLocation(prog, 'a_pos');
    gl.enableVertexAttribArray(aPos);
    gl.vertexAttribPointer(aPos, 2, gl.FLOAT, false, 0, 0);

    loc = {
      res: gl.getUniformLocation(prog, 'u_res'),
      center: gl.getUniformLocation(prog, 'u_center'),
      size: gl.getUniformLocation(prog, 'u_size'),
      radius: gl.getUniformLocation(prog, 'u_radius'),
      pull: gl.getUniformLocation(prog, 'u_pull'),
      introTime: gl.getUniformLocation(prog, 'u_introTime'),
      clock: gl.getUniformLocation(prog, 'u_clock'),
      badgeMix: gl.getUniformLocation(prog, 'u_badgeMix'),
      hasVideo: gl.getUniformLocation(prog, 'u_hasVideo'),
      hasBadge: gl.getUniformLocation(prog, 'u_hasBadge'),
      hasLetter: gl.getUniformLocation(prog, 'u_hasLetter'),
      hasWater: gl.getUniformLocation(prog, 'u_hasWater'),
      ptr: gl.getUniformLocation(prog, 'u_ptr'),
      ptrVel: gl.getUniformLocation(prog, 'u_ptrVel'),
      ptrProx: gl.getUniformLocation(prog, 'u_ptrProx'),
      impulses: gl.getUniformLocation(prog, 'u_impulses[0]'),
      uVideo: gl.getUniformLocation(prog, 'u_video'),
      uBadge: gl.getUniformLocation(prog, 'u_badge'),
      uLetter: gl.getUniformLocation(prog, 'u_letter'),
      uWater: gl.getUniformLocation(prog, 'u_water'),
    };

    textures = {
      video: createTexture(0),
      badge: createTexture(1),
      letter: createTexture(2),
      water: createTexture(3),
    };

    gl.uniform1i(loc.uVideo, 0);
    gl.uniform1i(loc.uBadge, 1);
    gl.uniform1i(loc.uLetter, 2);
    gl.uniform1i(loc.uWater, 3);
    gl.clearColor(0, 0, 0, 0);

    // Load art textures
    const loadImg = (src, onLoad) => {
      const img = new Image();
      img.decoding = 'async';
      img.onload = () => onLoad(img);
      img.src = src;
      return img;
    };

    if (badgeEl.complete && badgeEl.naturalWidth) {
      uploadImageTexture(textures.badge, 1, badgeEl);
      hasBadge = true;
    } else {
      badgeEl.addEventListener('load', () => {
        uploadImageTexture(textures.badge, 1, badgeEl);
        hasBadge = true;
        if (webglReady && !rafId) renderFrame();
      }, { once: true });
    }

    loadImg('intro/letter.png', (img) => {
      uploadImageTexture(textures.letter, 2, img);
      hasLetter = true;
      if (webglReady && !rafId) renderFrame();
    });

    loadImg('intro/quiet-water.webp', (img) => {
      uploadImageTexture(textures.water, 3, img);
      hasWater = true;
      if (webglReady && !rafId) renderFrame();
    });

    return true;
  }

  function syncCanvasBudget() {
    if (!webglReady || !gl) return;
    const { w, h, orbX, orbY, orbSize } = getLayout();
    const dpr = Math.min(devicePixelRatio || 1, 2);

    if (mode === 'badge') {
      // Dock canvas tightly to #orb to minimize GPU fillrate at rest
      const cssW = Math.max(1, Math.round(orbSize));
      const cssH = cssW;
      canvas.classList.add('docked');
      canvas.style.left = Math.round(orbX - cssW * 0.5) + 'px';
      canvas.style.top = Math.round(orbY - cssH * 0.5) + 'px';
      canvas.style.width = cssW + 'px';
      canvas.style.height = cssH + 'px';

      const scale = Math.min(dpr, Math.sqrt(MAX_BADGE_PIXELS / (cssW * cssH)));
      const tw = Math.max(1, Math.round(cssW * scale));
      const th = Math.max(1, Math.round(cssH * scale));
      if (canvas.width !== tw || canvas.height !== th) {
        canvas.width = tw;
        canvas.height = th;
      }
      gl.viewport(0, 0, canvas.width, canvas.height);
    } else {
      // Full-viewport borderless film during intro
      canvas.classList.remove('docked');
      canvas.style.left = '0';
      canvas.style.top = '0';
      canvas.style.width = '100%';
      canvas.style.height = '100%';

      const scale = Math.min(dpr, Math.sqrt(MAX_INTRO_PIXELS / Math.max(1, w * h)));
      const tw = Math.max(1, Math.round(w * scale));
      const th = Math.max(1, Math.round(h * scale));
      if (canvas.width !== tw || canvas.height !== th) {
        canvas.width = tw;
        canvas.height = th;
      }
      gl.viewport(0, 0, canvas.width, canvas.height);
    }
  }

  function updateSoundUi() {
    const activeVid = webglReady ? video : fallbackVideo;
    const unmuted = !activeVid.muted;
    soundBtn.textContent = unmuted ? 'Mute' : 'Sound';
    soundBtn.setAttribute('aria-pressed', unmuted ? 'true' : 'false');
    soundBtn.hidden = videoFailed;
  }

  function applyDomForIntro(t) {
    const tNorm = clamp01(t / DURATION);
    const light = smoothstep(0, 0.48, tNorm);
    const pull = smoothstep(0.44, 0.96, tNorm);
    sky.style.opacity = (0.1 + 0.75 * light - 0.57 * pull).toFixed(4);

    // Reveal header & footer smoothly during final camera pullback
    const wordAlpha = smoothstep(3.42, 4.32, t);
    const visible = wordAlpha > 0.005;
    header.style.opacity = wordAlpha.toFixed(4);
    header.style.visibility = visible ? 'visible' : 'hidden';
    footer.style.opacity = wordAlpha.toFixed(4);
    footer.style.visibility = visible ? 'visible' : 'hidden';
  }

  function enterBadgeMode() {
    mode = 'badge';
    introTime = DURATION;
    introPaused = false;
    useClockFallback = false;

    if (!video.paused) video.pause();
    video.muted = true;
    fallbackVideo.hidden = true;
    if (!fallbackVideo.paused) fallbackVideo.pause();

    main.dataset.mode = 'badge';
    filmUi.hidden = true;
    sky.style.opacity = '0.28';
    header.style.opacity = '';
    header.style.visibility = '';
    footer.style.opacity = '';
    footer.style.visibility = '';

    if (webglReady && !reducedMotion) {
      main.dataset.webgl = 'on';
      canvas.hidden = false;
      syncCanvasBudget();
      renderFrame();
      ensureLoop();
    } else {
      main.dataset.webgl = 'off';
      canvas.hidden = true;
      stopLoop();
    }
  }

  function startIntro(opts = {}) {
    const { fromUser = false } = opts;

    if (!webglReady) {
      // Static fallback: if user explicitly clicked "Watch film", play fallback video inline
      if (fromUser && !videoFailed) {
        main.dataset.mode = 'intro';
        filmUi.hidden = false;
        fallbackVideo.hidden = false;
        fallbackVideo.muted = !userUnmuted;
        fallbackVideo.currentTime = 0;
        fallbackVideo.play().catch(() => enterBadgeMode());
        updateSoundUi();
      } else {
        enterBadgeMode();
      }
      return;
    }

    mode = 'intro';
    introTime = 0;
    introPaused = false;
    lastVideoTime = -1;
    main.dataset.mode = 'intro';
    main.dataset.webgl = 'on';
    canvas.hidden = false;
    filmUi.hidden = false;

    syncCanvasBudget();
    applyDomForIntro(0);

    // Muted by default on autoplay; respect user's sound toggle on explicit replay
    video.muted = fromUser ? !userUnmuted : true;
    updateSoundUi();

    useClockFallback = videoFailed;
    clockOrigin = performance.now();

    if (!videoFailed) {
      try {
        video.currentTime = 0;
      } catch (_) {
        // Video metadata not ready yet; clock drives seamlessly until ready
      }
      const p = video.play();
      if (p && typeof p.catch === 'function') {
        p.catch(() => {
          // If unmuted replay was blocked, retry muted
          if (!video.muted) {
            video.muted = true;
            updateSoundUi();
            video.play().catch(() => {
              useClockFallback = true;
              clockOrigin = performance.now() - introTime * 1000;
            });
          } else {
            useClockFallback = true;
            clockOrigin = performance.now() - introTime * 1000;
          }
        });
      }
    }

    renderFrame();
    ensureLoop();
  }

  function spawnImpulse(ux, uy, strength) {
    const idx = impulseCursor * 4;
    impulses[idx] = clamp(ux, 0.05, 0.95);
    impulses[idx + 1] = clamp(uy, 0.56, 0.96);
    impulses[idx + 2] = livingClock;
    impulses[idx + 3] = clamp(strength, 0.12, 1.0);
    impulseCursor = (impulseCursor + 1) % MAX_IMPULSES;
    pointer.activeUntil = livingClock + 4.8;
  }

  function handlePointer(clientX, clientY, isTouch) {
    if (!webglReady || reducedMotion) return;
    const rect = main.getBoundingClientRect();
    const px = clientX - rect.left;
    const py = clientY - rect.top;
    const { w, h, orbX, orbY, orbSize } = getLayout();

    let cx = orbX;
    let cy = orbY;
    let size = orbSize;
    if (mode === 'intro') {
      const pull = quintic((introTime - PULL_START) / PULL_DUR);
      cx = w * 0.5 + (orbX - w * 0.5) * pull;
      cy = h * 0.5 + (orbY - h * 0.5) * pull;
      const startSize = Math.min(h, w * 1.52);
      size = startSize * (1 - pull) + orbSize * pull;
    }

    const ux = (px - cx) / Math.max(size, 1) + 0.5;
    const uy = (py - cy) / Math.max(size, 1) + 0.5;

    // Proximity reacts visibly near and across the badge (within ~1.7x radius)
    const distFromCenter = Math.hypot((ux - 0.5) * 2, (uy - 0.5) * 2);
    const prox = 1 - smoothstep(0.55, 1.85, distFromCenter);

    pointer.tx = clamp(ux, 0.02, 0.98);
    pointer.ty = clamp(uy, 0.48, 0.98);
    pointer.proxTarget = prox;

    if (prox > 0.04) {
      pointer.activeUntil = livingClock + 2.6;
    }

    // Spawn viscous wave impulses on movement over/near the liquid without requiring clicks
    const moved = Math.hypot(ux - pointer.lastSpawnX, uy - pointer.lastSpawnY);
    const minDist = isTouch ? 0.032 : 0.045;
    const minDt = isTouch ? 0.085 : 0.11;
    if (distFromCenter < 1.25 && uy > 0.52 && moved > minDist && livingClock - pointer.lastSpawnClock > minDt) {
      const strength = clamp(moved * 4.5, 0.25, 0.85) * (isTouch ? 1.1 : 0.88);
      spawnImpulse(ux, Math.max(uy, 0.62), strength);
      pointer.lastSpawnX = ux;
      pointer.lastSpawnY = uy;
      pointer.lastSpawnClock = livingClock;
    }
  }

  function stepPointer(dt) {
    const kPos = 1 - Math.exp(-dt * 7.5);
    const kProx = 1 - Math.exp(-dt * 4.5);
    const prevX = pointer.x;
    const prevY = pointer.y;

    pointer.x += (pointer.tx - pointer.x) * kPos;
    pointer.y += (pointer.ty - pointer.y) * kPos;
    pointer.prox += (pointer.proxTarget - pointer.prox) * kProx;

    const invDt = dt > 0.001 ? 1 / dt : 0;
    const instVx = clamp((pointer.x - prevX) * invDt, -2.5, 2.5);
    const instVy = clamp((pointer.y - prevY) * invDt, -2.5, 2.5);
    const kVel = 1 - Math.exp(-dt * 6.0);
    pointer.vx += (instVx - pointer.vx) * kVel;
    pointer.vy += (instVy - pointer.vy) * kVel;
  }

  function uploadVideoIfReady() {
    if (videoFailed || video.readyState < 2 || !video.videoWidth) return;
    if (video.currentTime !== lastVideoTime || !hasVideo) {
      uploadImageTexture(textures.video, 0, video);
      lastVideoTime = video.currentTime;
      hasVideo = true;
    }
  }

  function renderFrame() {
    if (!webglReady || !gl || !prog) return;
    const { w, h, orbX, orbY, orbSize } = getLayout();

    let resW;
    let resH;
    let cx;
    let cy;
    let size;
    let radius;
    let pull;
    let badgeMix;

    if (mode === 'badge') {
      const s = Math.max(1, Math.round(orbSize));
      resW = s;
      resH = s;
      cx = s * 0.5;
      cy = s * 0.5;
      size = s;
      radius = s * 0.5;
      pull = 1;
      badgeMix = 1;
    } else {
      uploadVideoIfReady();
      resW = w;
      resH = h;
      pull = quintic((introTime - PULL_START) / PULL_DUR);
      const startSize = Math.min(h, w * 1.52);
      cx = w * 0.5 + (orbX - w * 0.5) * pull;
      cy = h * 0.5 + (orbY - h * 0.5) * pull;
      size = startSize * (1 - pull) + orbSize * pull;
      const maxR = Math.hypot(Math.max(cx, w - cx), Math.max(cy, h - cy));
      radius = maxR * (1 - pull) + orbSize * 0.5 * pull;
      badgeMix = smoothstep(3.92, DURATION, introTime);
    }

    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.useProgram(prog);
    gl.uniform2f(loc.res, resW, resH);
    gl.uniform2f(loc.center, cx, cy);
    gl.uniform1f(loc.size, size);
    gl.uniform1f(loc.radius, radius);
    gl.uniform1f(loc.pull, pull);
    gl.uniform1f(loc.introTime, introTime);
    gl.uniform1f(loc.clock, livingClock);
    gl.uniform1f(loc.badgeMix, badgeMix);
    gl.uniform1f(loc.hasVideo, hasVideo ? 1 : 0);
    gl.uniform1f(loc.hasBadge, hasBadge ? 1 : 0);
    gl.uniform1f(loc.hasLetter, hasLetter ? 1 : 0);
    gl.uniform1f(loc.hasWater, hasWater ? 1 : 0);
    gl.uniform2f(loc.ptr, pointer.x, pointer.y);
    gl.uniform2f(loc.ptrVel, pointer.vx, pointer.vy);
    gl.uniform1f(loc.ptrProx, pointer.prox);
    gl.uniform4fv(loc.impulses, impulses);

    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  function currentFpsCap() {
    if (mode === 'intro') return INTRO_FPS_CAP;
    return livingClock < pointer.activeUntil ? BADGE_ACTIVE_FPS : BADGE_IDLE_FPS;
  }

  function tick(now) {
    rafId = 0;
    if (document.hidden) return;

    const minFrameMs = 1000 / (currentFpsCap() + 1);
    if (lastDrawNow && now - lastDrawNow < minFrameMs) {
      rafId = requestAnimationFrame(tick);
      return;
    }

    const dt = lastRafNow ? Math.min((now - lastRafNow) / 1000, 0.05) : 1 / 60;
    lastRafNow = now;
    lastDrawNow = now;
    livingClock += dt;

    stepPointer(dt);

    if (mode === 'intro' && !introPaused) {
      if (!useClockFallback && !videoFailed && !video.paused && video.readyState >= 2) {
        introTime = video.currentTime;
      } else {
        introTime = (now - clockOrigin) / 1000;
      }

      if (introTime >= DURATION) {
        enterBadgeMode();
        return;
      }
      applyDomForIntro(introTime);
    }

    renderFrame();

    if (mode === 'intro' || (!reducedMotion && webglReady)) {
      rafId = requestAnimationFrame(tick);
    }
  }

  function ensureLoop() {
    if (rafId || document.hidden) return;
    lastRafNow = performance.now();
    lastDrawNow = 0;
    rafId = requestAnimationFrame(tick);
  }

  function stopLoop() {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
  }

  function fallbackToStatic() {
    webglReady = false;
    stopLoop();
    enterBadgeMode();
  }

  // --- Event wiring ---
  skipBtn.addEventListener('click', () => enterBadgeMode());

  soundBtn.addEventListener('click', () => {
    if (videoFailed) return;
    const activeVid = webglReady ? video : fallbackVideo;
    activeVid.muted = !activeVid.muted;
    userUnmuted = !activeVid.muted;
    if (!activeVid.muted && activeVid.paused && mode === 'intro') {
      activeVid.play().catch(() => {});
    }
    updateSoundUi();
  });

  watchBtn.addEventListener('click', () => {
    startIntro({ fromUser: true });
  });

  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && mode === 'intro') {
      enterBadgeMode();
    }
  });

  // Cursor proximity & touch movement without clicks (no click-to-drop)
  window.addEventListener('pointermove', (e) => {
    handlePointer(e.clientX, e.clientY, e.pointerType === 'touch');
  }, { passive: true });

  main.addEventListener('touchmove', (e) => {
    if (e.touches && e.touches.length) {
      handlePointer(e.touches[0].clientX, e.touches[0].clientY, true);
    }
  }, { passive: true });

  const clearProximity = () => {
    pointer.proxTarget = 0;
  };
  document.addEventListener('pointerleave', clearProximity, { passive: true });
  window.addEventListener('blur', clearProximity, { passive: true });
  window.addEventListener('touchend', clearProximity, { passive: true });
  window.addEventListener('touchcancel', clearProximity, { passive: true });

  video.addEventListener('seeked', () => {
    if (mode === 'intro' && introPaused && webglReady) {
      lastVideoTime = -1;
      renderFrame();
    }
  });

  video.addEventListener('loadeddata', () => {
    if (mode === 'intro' && introPaused && webglReady) {
      try { video.currentTime = introTime; } catch (_) {}
      lastVideoTime = -1;
      renderFrame();
    }
  });

  video.addEventListener('error', () => {
    videoFailed = true;
    useClockFallback = true;
    clockOrigin = performance.now() - introTime * 1000;
    updateSoundUi();
  });

  fallbackVideo.addEventListener('ended', enterBadgeMode);
  fallbackVideo.addEventListener('error', enterBadgeMode);

  canvas.addEventListener('webglcontextlost', (e) => {
    e.preventDefault();
    fallbackToStatic();
  });

  window.addEventListener('resize', () => {
    if (webglReady) {
      syncCanvasBudget();
      renderFrame();
    }
  });

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      stopLoop();
      if (mode === 'intro' && !video.paused) video.pause();
    } else {
      lastRafNow = performance.now();
      if (mode === 'intro' && !introPaused) {
        clockOrigin = performance.now() - introTime * 1000;
        if (!videoFailed && !useClockFallback) {
          video.play().catch(() => { useClockFallback = true; });
        }
        ensureLoop();
      } else if (mode === 'badge' && webglReady && !reducedMotion) {
        ensureLoop();
      }
    }
  });

  const onReducedMotionChange = (e) => {
    reducedMotion = e.matches;
    if (reducedMotion) {
      enterBadgeMode();
    } else if (mode === 'badge' && webglReady) {
      enterBadgeMode();
    }
  };
  if (typeof reduceQuery.addEventListener === 'function') {
    reduceQuery.addEventListener('change', onReducedMotionChange);
  }

  // --- Test hooks (no extra UI) ---
  window.__bloodscapeGlass = {
    getState() {
      return {
        mode,
        time: Number(introTime.toFixed(3)),
        duration: DURATION,
        webgl: webglReady,
        hasVideo,
        hasBadge,
        hasLetter,
        hasWater,
        muted: video.muted,
        reducedMotion,
        fpsCap: currentFpsCap(),
        canvasSize: [canvas.width, canvas.height],
        pointer: {
          x: Number(pointer.x.toFixed(3)),
          y: Number(pointer.y.toFixed(3)),
          prox: Number(pointer.prox.toFixed(3)),
        },
      };
    },
    skip() {
      enterBadgeMode();
    },
    replay(opts) {
      if (opts && typeof opts.muted === 'boolean') {
        userUnmuted = !opts.muted;
      }
      startIntro({ fromUser: true });
    },
    seekIntro(seconds) {
      if (!webglReady) return;
      mode = 'intro';
      introPaused = true;
      introTime = clamp(Number(seconds) || 0, 0, DURATION);
      main.dataset.mode = 'intro';
      main.dataset.webgl = 'on';
      canvas.hidden = false;
      filmUi.hidden = false;
      if (!video.paused) video.pause();
      if (!videoFailed && video.readyState >= 1) {
        try { video.currentTime = introTime; } catch (_) {}
      }
      syncCanvasBudget();
      applyDomForIntro(introTime);
      renderFrame();
    },
    pulse(nx, ny, strength = 0.75) {
      const ux = clamp(0.5 + (Number(nx) || 0) * 0.5, 0.05, 0.95);
      const uy = clamp(0.5 + (Number(ny) || 0) * 0.5, 0.56, 0.96);
      pointer.tx = ux;
      pointer.ty = uy;
      pointer.proxTarget = 0.9;
      spawnImpulse(ux, uy, strength);
    },
    setReducedMotion(flag) {
      reducedMotion = Boolean(flag);
      enterBadgeMode();
    },
    forceFallback() {
      fallbackToStatic();
    },
  };

  // --- Boot ---
  webglReady = initWebGL();

  const seekParam = params.get('t');
  if (!webglReady || reducedMotion || params.get('skip') === '1') {
    enterBadgeMode();
  } else if (seekParam !== null && !Number.isNaN(Number(seekParam))) {
    window.__bloodscapeGlass.seekIntro(Number(seekParam));
  } else {
    startIntro({ fromUser: false });
  }
})();
