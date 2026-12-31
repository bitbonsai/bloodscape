(() => {
  'use strict';

  const canvas = document.getElementById('badge');
  if (!canvas) return;

  const gl = canvas.getContext('webgl', {
    alpha: true,
    antialias: true,
    depth: false,
    stencil: false,
    premultipliedAlpha: true,
    powerPreference: 'default',
  });
  if (!gl) return;

  const MAX_CANVAS_DIM = 1152;

  const VERT_SRC = `
    attribute vec2 a_pos;
    varying vec2 v_ndc;
    void main() {
      v_ndc = a_pos;
      gl_Position = vec4(a_pos, 0.0, 1.0);
    }
  `;

  const FRAG_SRC = `
    #ifdef GL_FRAGMENT_PRECISION_HIGH
    precision highp float;
    #else
    precision mediump float;
    #endif

    varying vec2 v_ndc;

    uniform vec2 u_res;
    uniform float u_hasLetter;
    uniform sampler2D u_letter;

    const float IOR = 1.38;
    const float F0 = 0.0255;
    const float CAM_FL = 4.20;
    const vec3 CAM_POS = vec3(0.0, 0.52, 4.20);
    const vec3 CAM_TGT = vec3(0.0, 0.0, 0.0);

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
      if (u_hasLetter < 0.5) return vec4(0.0);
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
      if (u_hasLetter < 0.5) return 0.0;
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

    // The front lip of the swell rolls into a shallow elliptical wave train.
    float liquidHeight(vec2 p) {
      float x = p.x, z = p.y;
      float d = z + 0.12;
      float dome = -0.307 - 0.137*x*x - 0.095*d*d;
      dome += 0.048*smoothstep(0.0, 0.85, z);
      float r = length(vec2(x + 0.017*sin(7.0*z), 0.83*z + 0.04*sin(5.0*x)));
      float wave = r - 0.565 + 0.018*cos(12.0*x + 3.0*z) + 0.005*sin(35.0*x+9.0*z);
      float ripple = 0.009 * exp(-wave*wave*62.0) * sin(39.0*wave + 0.2*sin(23.0*x));
      float foot = length((p - vec2(-0.2,0.11))*vec2(1.0,0.73));
      float lip = 0.007*exp(-155.0*(foot-0.18)*(foot-0.18));
      return dome + smoothstep(-0.1,0.33,z)*(ripple + lip);
    }

    vec3 calcNormal(vec2 p) {
      float e = 0.0022;
      float hx = liquidHeight(p + vec2(e, 0.0)) - liquidHeight(p - vec2(e, 0.0));
      float hz = liquidHeight(p + vec2(0.0, e)) - liquidHeight(p - vec2(0.0, e));
      return normalize(vec3(-hx, 2.0 * e, -hz));
    }

    // Surface curvature (Laplacian) for subtle optical caustic focusing
    float calcCurvature(vec2 p) {
      float e = 0.014;
      float hc = liquidHeight(p);
      float lap = liquidHeight(p + vec2(e, 0.0))
                + liquidHeight(p - vec2(e, 0.0))
                + liquidHeight(p + vec2(0.0, e))
                + liquidHeight(p - vec2(0.0, e))
                - 4.0 * hc;
      return lap / (e * e);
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
    vec3 shadeLiquid(vec3 P, vec3 rd, float pxWorld) {
      vec3 N = calcNormal(P.xz);
      float NdotV = clamp(dot(N, -rd), 0.001, 1.0);
      float fresnel = F0 + (1.0 - F0) * pow(1.0 - NdotV, 5.0);

      // --- 1. Reflection (studio softboxes + real reflection of dry ivory B) ---
      vec3 R = reflect(rd, N);
      vec3 reflCol = evalStudioEnv(R);

      // Intersect reflected ray with upright ivory B at z = 0
      if (R.z < -0.02 && P.z > 0.005) {
        float tRef = -P.z / R.z;
        if (tRef > 0.0 && tRef < 2.2) {
          vec3 Pr = P + R * tRef;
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
      float focus = clamp(-calcCurvature(P.xz)*0.115,0.,1.);
      vec2 caustic = (P.xz-vec2(0.18,0.8))*vec2(4.5,6.0);
      float pool = exp(-dot(caustic,caustic));
      float light = 0.028 + 0.032*max(0.,-T.z) + 0.24*focus + pool*(1.15 + 3.2*focus);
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
      // Crisp circular badge clip with sub-pixel anti-aliasing
      float rPix = length(v_ndc);
      float aaRad = 2.0 / max(min(u_res.x, u_res.y), 1.0);
      float badgeMask = 1.0 - smoothstep(1.0 - aaRad * 1.15, 1.0 + aaRad * 0.35, rPix);
      if (badgeMask <= 0.001) {
        gl_FragColor = vec4(0.0);
        return;
      }

      // Low macro telephoto camera just above the liquid surface
      vec3 fw = normalize(CAM_TGT - CAM_POS);
      vec3 rt = normalize(cross(fw, vec3(0.0, 1.0, 0.0)));
      vec3 up = cross(rt, fw);
      vec3 rd = normalize(fw * CAM_FL + rt * v_ndc.x + up * v_ndc.y);

      float pxWorldBase = 2.0 / (CAM_FL * max(u_res.y, 1.0));

      // --- Intersect 3D upright letter plane (z = 0) ---
      // Front-facing lockup uses orthographic projection to preserve the original aspect ratio.
      vec2 Pb = v_ndc;
      vec4 letterSample = sampleLetterAA(Pb, aaRad);
      float dryAlpha = letterSample.a;

      // --- Ray-march 3D liquid heightfield H(x, z) ---
      bool hitLiq = false;
      float tLiq = 0.0;
      float minGap = 1e6;
      float tClosest = 0.0;

      if (rd.y < -0.001) {
        float tEnter = (-0.291 - CAM_POS.y) / rd.y;
        float tExit = (-0.98 - CAM_POS.y) / rd.y;
        tEnter = max(tEnter, 1.4);
        tExit = min(tExit, 7.6);

        if (tExit > tEnter) {
          const int STEPS = 72;
          float dt = (tExit - tEnter) / float(STEPS);
          float prevT = tEnter;
          

          for (int i = 1; i <= STEPS; i++) {
            float t = tEnter + dt * float(i);
            vec3 p = CAM_POS + rd * t;
            float gap = p.y - liquidHeight(p.xz);

            if (gap < minGap) {
              minGap = gap;
              tClosest = t;
            }

            if (gap <= 0.0) {
              // Refine the hit before computing the narrow specular reflections.
              float lo = prevT;
              float hi = t;
              for (int j = 0; j < 12; j++) {
                float mid = 0.5 * (lo + hi);
                vec3 pm = CAM_POS + rd * mid;
                if (pm.y - liquidHeight(pm.xz) <= 0.0) {
                  hi = mid;
                } else {
                  lo = mid;
                }
              }
              tLiq = 0.5 * (lo + hi);
              hitLiq = true;
              break;
            }
            prevT = t;
          }
        }
      }

      // --- Composite backdrop, 3D liquid surface, and dry upright ivory B ---
      vec3 bgCol = evalBackdrop(v_ndc);
      vec3 behindCol = bgCol;

      if (hitLiq) {
        vec3 Pl = CAM_POS + rd * tLiq;
        behindCol = shadeLiquid(Pl, rd, pxWorldBase * tLiq);
      } else if (tClosest > 0.0) {
        // Analytic sub-pixel AA along the grazing curved swell horizon
        float pxH = pxWorldBase * tClosest;
        if (minGap < 1.5 * pxH) {
          vec3 Pc = CAM_POS + rd * tClosest;
          Pc.y = liquidHeight(Pc.xz);
          vec3 edgeCol = shadeLiquid(Pc, rd, pxH);
          float cov = 1.0 - smoothstep(0.0, 1.45 * pxH, minGap);
          behindCol = mix(bgCol, edgeCol, cov);
        }
      }

      vec3 col = behindCol;

      // Keep the face of the gilded letter in its original silhouette. The thin film
      // over the bowl tints the ivory while the stem remains above the waterline.
      float contact = -0.232 - 0.118 * Pb.x * Pb.x + 0.004*cos(31.0*Pb.x);
      float depth = max(0.0, contact - v_ndc.y);
      float edge = -0.102 + 0.030 * smoothstep(0.420,0.493,-Pb.y);
      float wet = smoothstep(edge-0.017,edge+0.009,Pb.x) * smoothstep(0.,0.005,depth);
      vec3 dry = shadeDryLetter(Pb, -0.515) * vec3(4.0,2.4,1.55);
      vec3 trans = exp(-SIGMA_A * (0.46 + 2.95*depth));
      float bevel = sampleLetterSoft(Pb+vec2(-0.023,0.018),0.015);
      float shine = exp(-95.0*(Pb.x-0.212)*(Pb.x-0.212));
      vec3 enamel = vec3(1.0,0.032,0.018) * (0.055+0.89*shine+0.32*(1.0-bevel));
      vec3 submerged = enamel * trans + behindCol*0.105;
      submerged += vec3(0.36,0.022,0.007) * exp(-depth*55.0);
      // Thin pool at the foot catches a warm reflection at the contact line.
      vec2 base = (Pb - vec2(-0.065,-0.487))*vec2(1.0,6.6);
      float edgeDist = length(base) - 0.39 + 0.028*sin(21.0*Pb.x);
      float roll = exp(-edgeDist*edgeDist*560.0);
      float key = exp(-28.0*(Pb.x+0.338)*(Pb.x+0.338));
      behindCol += vec3(0.33,0.022,0.009)*roll*(0.14+key);
      behindCol += vec3(0.19,0.057,0.038)*key*exp(-abs(Pb.y+0.508)*91.0);
      col = mix(behindCol,mix(dry,submerged,wet),dryAlpha);

      // Subtle circular medallion edge shadow & warm hair-thin inner rim
      float edgeVignette = smoothstep(0.76, 1.0, rPix);
      float botShadow = smoothstep(0.25, 1.0, -v_ndc.y) * smoothstep(0.70, 1.0, rPix);
      col *= (1.0 - 0.34 * edgeVignette);
      col = mix(col, vec3(0.0015, 0.0, 0.0002), botShadow * 0.62);

      // Tone map linear HDR -> sRGB with gentle anti-banding dither
      col = filmicToneMap(max(col, 0.0));
      col = pow(col, vec3(1.0 / 2.2));

      // Whisper-thin warm inner medallion rim (matches site badge aesthetic)
      float dEdge = 1.0 - rPix;
      float rimLine = (1.0 - smoothstep(aaRad * 0.5, aaRad * 2.2, dEdge))
                    * smoothstep(-aaRad * 0.3, aaRad * 0.5, dEdge) * 0.28;
      col = mix(col, vec3(1.0, 0.59, 0.48), rimLine);

      col = clamp(col + ditherHash(gl_FragCoord.xy) / 255.0, 0.0, 1.0);
      gl_FragColor = vec4(col * badgeMask, badgeMask);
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
  if (!vs || !fs) return;

  const prog = gl.createProgram();
  gl.attachShader(prog, vs);
  gl.attachShader(prog, fs);
  gl.linkProgram(prog);
  gl.deleteShader(vs);
  gl.deleteShader(fs);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
    console.error(gl.getProgramInfoLog(prog));
    gl.deleteProgram(prog);
    return;
  }

  gl.useProgram(prog);

  const vbo = gl.createBuffer();
  gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const aPos = gl.getAttribLocation(prog, 'a_pos');
  gl.enableVertexAttribArray(aPos);
  gl.vertexAttribPointer(aPos, 2, gl.FLOAT, false, 0, 0);

  const locRes = gl.getUniformLocation(prog, 'u_res');
  const locHasLetter = gl.getUniformLocation(prog, 'u_hasLetter');
  const locLetter = gl.getUniformLocation(prog, 'u_letter');

  const letterTex = gl.createTexture();
  gl.activeTexture(gl.TEXTURE0);
  gl.bindTexture(gl.TEXTURE_2D, letterTex);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([0, 0, 0, 0]));
  gl.uniform1i(locLetter, 0);
  gl.clearColor(0, 0, 0, 0);

  let hasLetter = false;

  function syncSize() {
    const rect = canvas.getBoundingClientRect();
    const cssSize = Math.max(1, Math.round(Math.min(rect.width || 600, rect.height || 600)));
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const px = Math.min(MAX_CANVAS_DIM, Math.max(1, Math.round(cssSize * dpr)));
    if (canvas.width !== px || canvas.height !== px) {
      canvas.width = px;
      canvas.height = px;
    }
    gl.viewport(0, 0, canvas.width, canvas.height);
  }

  function render() {
    syncSize();
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.useProgram(prog);
    gl.uniform2f(locRes, canvas.width, canvas.height);
    gl.uniform1f(locHasLetter, hasLetter ? 1.0 : 0.0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  const letterImg = new Image();
  letterImg.decoding = 'async';
  letterImg.onload = () => {
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, letterTex);
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, letterImg);
    hasLetter = true;
    render();
  };
  letterImg.src = 'intro/letter.png';

  window.addEventListener('resize', render);
  render();
})();
