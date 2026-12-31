(() => {
  const $ = (s) => document.querySelector(s);
  const main = $('main');
  const sky = $('#sky');
  const orb = $('#orb');
  const badgeImg = orb.querySelector('img');
  const canvas = $('#stage');
  const ctx = canvas.getContext('2d', { alpha: true });
  const video = $('#clip');
  const words = $('header');
  const slider = $('input');
  const playBtn = $('#play');
  const stops = document.querySelectorAll('[data-at]');

  const letterImg = new Image();
  letterImg.src = 'intro/letter.png';
  const waterImg = new Image();
  waterImg.src = 'intro/quiet-water.webp';

  const DURATION = 4.45; // Seconds matching bloodscape.mp4 pullback settlement into badge.webp
  const PULL_START = 3.04;
  const PULL_DUR = 1.41;
  const BG = '#0b090a';
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;

  let pos = 1000;
  let rafId = null;
  let playing = false;
  let useClockFallback = false;
  let clockStart = 0;
  let pendingSeek = null;
  let videoFailed = false;
  let cw = 0;
  let ch = 0;
  let cdpr = 1;

  const clamp01 = (v) => (v <= 0 ? 0 : v >= 1 ? 1 : v);
  const smooth = (v) => {
    const t = clamp01(v);
    return t * t * (3 - 2 * t);
  };
  const quintic = (v) => {
    const t = clamp01(v);
    return t * t * t * (10 - 15 * t + 6 * t * t);
  };

  function layoutMetrics() {
    const w = main.clientWidth || innerWidth;
    const h = main.clientHeight || innerHeight;
    const narrow = w <= h;
    const orbX = w * (narrow ? 0.5 : 0.74);
    const orbY = h * (narrow ? 0.36 : 0.48);
    const orbSize = Math.min(w * (narrow ? 0.79 : 0.4), h * (narrow ? 0.48 : 0.73));
    return { w, h, narrow, orbX, orbY, orbSize };
  }

  function syncCanvasSize(w, h) {
    const dpr = Math.min(devicePixelRatio || 1, 2);
    const tw = Math.round(w * dpr);
    const th = Math.round(h * dpr);
    if (canvas.width !== tw || canvas.height !== th) {
      canvas.width = tw;
      canvas.height = th;
    }
    cw = w;
    ch = h;
    cdpr = dpr;
  }

  function applyDom(value) {
    const tNorm = clamp01(value / 1000);
    const light = smooth(tNorm / 0.48);
    const pull = smooth((tNorm - 0.44) / 0.52);
    const { narrow, orbSize } = layoutMetrics();

    slider.value = Math.round(value);
    sky.style.opacity = (0.1 + 0.75 * light - 0.57 * pull).toFixed(4);

    // Final approved badge geometry matches preview.html exactly.
    orb.style.left = (50 + (narrow ? 0 : 24)) + '%';
    orb.style.top = (48 - (narrow ? 12 : 0)) + '%';
    orb.style.width = orbSize + 'px';
    orb.style.opacity = value >= 955 ? '1' : '0';

    const wordAlpha = smooth((tNorm - 0.68) / 0.31);
    words.style.opacity = wordAlpha.toFixed(4);
    words.style.visibility = tNorm <= 0.68 ? 'hidden' : 'visible';

    stops.forEach((b) => {
      b.setAttribute('aria-current', Math.abs(value - Number(b.dataset.at)) < 8 ? 'true' : 'false');
    });
  }

  function drawProceduralFallback(t, cx, cy, size, pull, w, h) {
    // Lightweight restrained dark-ruby fallback when video is buffering or unavailable.
    const grad = ctx.createRadialGradient(0, size * 0.16, size * 0.04, 0, size * 0.12, size * 0.78);
    const warm = smooth(t / 1.8) * (1 - 0.45 * pull);
    grad.addColorStop(0, `rgba(98, 6, 18, ${(0.22 + 0.42 * warm).toFixed(3)})`);
    grad.addColorStop(0.55, `rgba(38, 2, 8, ${(0.35 + 0.35 * warm).toFixed(3)})`);
    grad.addColorStop(1, BG);
    ctx.fillStyle = grad;
    ctx.fillRect(-w, -h, w * 2, h * 2);

    // Quiet water surface shimmer
    if (waterImg.complete && waterImg.naturalWidth) {
      ctx.save();
      ctx.globalAlpha = (0.32 + 0.52 * smooth(t / 1.6)) * (1 - 0.85 * pull);
      const ww = Math.max(w * 1.15, size * 1.1);
      const wh = size * 0.34;
      ctx.drawImage(waterImg, -ww / 2, size * 0.12 - smooth(t / 2.2) * size * 0.06, ww, wh);
      ctx.restore();
    }

    // Subtle single drop descending (0.76s .. 1.07s)
    if (t >= 0.74 && t <= 1.08) {
      const dp = clamp01((t - 0.74) / 0.34);
      const dy = -size * 0.42 + dp * dp * size * 0.62;
      const r = size * 0.009 * (1 - 0.25 * dp);
      ctx.save();
      ctx.fillStyle = 'rgba(210, 48, 64, 0.78)';
      ctx.beginPath();
      ctx.ellipse(0, dy, r * 0.75, r * (1.25 + dp * 0.5), 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }

    // Concentric dark-ruby ripples after drop contact (1.07s .. 3.4s)
    if (t >= 1.07 && pull < 0.9) {
      const rt = t - 1.07;
      for (let i = 0; i < 3; i++) {
        const age = rt - i * 0.26;
        if (age <= 0 || age > 2.2) continue;
        const p = age / 2.2;
        const rx = size * (0.04 + 0.52 * Math.pow(p, 0.72));
        const ry = rx * 0.24;
        const alpha = (1 - p) * (1 - p) * (1 - pull) * (i === 0 ? 0.5 : 0.28);
        ctx.save();
        ctx.strokeStyle = `rgba(255, 118, 108, ${alpha.toFixed(3)})`;
        ctx.lineWidth = Math.max(1, size * 0.0022 * (1 - p * 0.5));
        ctx.beginPath();
        ctx.ellipse(0, size * 0.22, rx, ry, 0, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      }
    }

    // Ivory B drop (2.50s .. 2.75s) and crossfade into exact badge.webp
    const badgeMix = smooth((t - 2.72) / 0.55);
    if (t >= 2.5 && badgeMix < 1 && letterImg.complete && letterImg.naturalWidth) {
      const dp = clamp01((t - 2.5) / 0.25);
      const easeIn = dp * dp * dp;
      const yOff = -(1 - easeIn) * size * 0.9;
      ctx.save();
      ctx.globalAlpha = 1 - badgeMix;
      ctx.drawImage(letterImg, -size * 0.36, -size * 0.36 + yOff, size * 0.72, size * 0.72);
      ctx.restore();
    }
    if (badgeMix > 0 && badgeImg.complete && badgeImg.naturalWidth) {
      ctx.save();
      ctx.globalAlpha = badgeMix;
      ctx.drawImage(badgeImg, -size / 2, -size / 2, size, size);
      ctx.restore();
    }
  }

  function drawStage(value) {
    if (value >= 1000) {
      canvas.hidden = true;
      return;
    }

    const { w, h, orbX, orbY, orbSize } = layoutMetrics();
    syncCanvasSize(w, h);
    canvas.hidden = false;

    const t = clamp01(value / 1000) * DURATION;
    const pull = quintic((t - PULL_START) / PULL_DUR);

    const startX = w * 0.5;
    const startY = h * 0.5;
    const startSize = Math.min(h, w * 1.52);

    const cx = startX + (orbX - startX) * pull;
    const cy = startY + (orbY - startY) * pull;
    const size = startSize * (1 - pull) + orbSize * pull;

    // Crossfade out smoothly over the final 4% into the exact #orb badge.webp element.
    const handoffAlpha = value > 960 ? clamp01((1000 - value) / 40) : 1;

    ctx.setTransform(cdpr, 0, 0, cdpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    ctx.save();
    ctx.globalAlpha = handoffAlpha;
    ctx.translate(cx, cy);

    const maxR = Math.hypot(Math.max(cx, w - cx), Math.max(cy, h - cy));
    const radius = maxR * (1 - pull) + (orbSize * 0.5) * pull;
    ctx.beginPath();
    ctx.arc(0, 0, radius, 0, Math.PI * 2);
    ctx.clip();

    if (!videoFailed && video.readyState >= 2 && video.videoWidth > 0) {
      const n = video.videoWidth;
      const inset = 0.15 * (1 - pull);
      const half = size * (0.5 - inset);
      const edge = Math.max(size * 0.5, cx, w - cx);

      // Top sky extension
      ctx.drawImage(video, 0, 0, 4, 4, -edge, -h, edge * 2, h - size * 0.5 + 1);

      // Seamless ivory B descent above the square video frame (2.50s .. 2.75s)
      if (t >= 2.5 && t < 2.75 && letterImg.complete && letterImg.naturalWidth) {
        const f = (t - 2.5) * 60;
        const offset =
          f < 5 ? 1080 - 33.4 * f : f < 10 ? 913 - 73 * (f - 5) : 548 - 109.6 * (f - 10);
        ctx.save();
        ctx.beginPath();
        ctx.rect(-edge, -h, edge * 2, h - size * 0.5);
        ctx.clip();
        ctx.drawImage(letterImg, -size * 0.5, -size * 0.5 - (offset * size) / n, size, size);
        ctx.restore();
      }

      // Bottom foreground extension & core square frame
      ctx.drawImage(video, 0, n - 2, n, 2, -edge, size * 0.5 - 1, edge * 2, h);
      ctx.drawImage(video, n * inset, 0, n * (1 - 2 * inset), n, -half, -size * 0.5, half * 2, size);

      // Stretch only outer liquid shoulders horizontally; keep letter proportions rigid.
      if (inset > 0.001) {
        ctx.drawImage(video, 0, 0, n * inset, n, -edge, -size * 0.5, edge - half + 0.5, size);
        ctx.drawImage(video, n * (1 - inset), 0, n * inset, n, half - 0.5, -size * 0.5, edge - half + 0.5, size);
      }

      // Soft top & bottom vignette into #0b090a while full-bleed
      if (pull < 0.99) {
        const shadeBot = ctx.createLinearGradient(0, size * 0.28, 0, size * 0.52);
        shadeBot.addColorStop(0, 'transparent');
        shadeBot.addColorStop(1, BG);
        ctx.save();
        ctx.globalAlpha = handoffAlpha * (1 - pull);
        ctx.fillStyle = shadeBot;
        ctx.fillRect(-edge, size * 0.28, edge * 2, h);
        ctx.restore();
      }
    } else {
      drawProceduralFallback(t, cx, cy, size, pull, w, h);
    }

    // Subtle rim sheen fading in near final circular badge to match #orb:after
    if (pull > 0.55) {
      const rim = smooth((pull - 0.55) / 0.45);
      ctx.save();
      ctx.strokeStyle = `rgba(255, 150, 122, ${(0.38 * rim).toFixed(3)})`;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.arc(0, 0, Math.max(1, radius - 0.5), 0, Math.PI * 2);
      ctx.stroke();
      ctx.restore();
    }

    ctx.restore();
  }

  function render(value) {
    pos = Math.max(0, Math.min(1000, value));
    applyDom(pos);
    drawStage(pos);
  }

  function updatePlayLabel() {
    if (playing) playBtn.textContent = 'Pause';
    else playBtn.textContent = pos >= 999 ? 'Replay' : 'Play';
  }

  function stop() {
    if (rafId !== null) {
      cancelAnimationFrame(rafId);
      rafId = null;
    }
    playing = false;
    useClockFallback = false;
    if (!video.paused) video.pause();
    updatePlayLabel();
  }

  function syncVideoTime(targetTime) {
    if (videoFailed) return;
    if (video.readyState === 0) {
      pendingSeek = targetTime;
      video.load();
      return;
    }
    const clamped = Math.max(0, Math.min(DURATION, targetTime));
    if (Math.abs(video.currentTime - clamped) < 0.008) return;
    if (video.seeking) {
      pendingSeek = clamped;
    } else {
      pendingSeek = null;
      try {
        video.currentTime = clamped;
      } catch (_) {
        // Ignore seek before metadata ready
      }
    }
  }

  function seek(value) {
    stop();
    render(value);
    if (value < 1000) {
      syncVideoTime((value / 1000) * DURATION);
    }
  }

  function tick(now) {
    if (!playing) return;
    let nextPos;
    if (useClockFallback || videoFailed || video.paused) {
      nextPos = ((now - clockStart) / (DURATION * 1000)) * 1000;
    } else {
      nextPos = (video.currentTime / DURATION) * 1000;
    }

    if (nextPos >= 1000) {
      render(1000);
      stop();
      return;
    }

    render(nextPos);
    rafId = requestAnimationFrame(tick);
  }

  function startPlayback() {
    if (playing) {
      stop();
      return;
    }
    const startPos = pos >= 999 ? 0 : pos;
    const startTime = (startPos / 1000) * DURATION;
    pos = startPos;
    playing = true;
    useClockFallback = videoFailed;
    clockStart = performance.now() - startTime * 1000;
    updatePlayLabel();
    render(startPos);

    if (!videoFailed) {
      video.muted = true;
      try {
        if (Math.abs(video.currentTime - startTime) > 0.02) {
          video.currentTime = startTime;
        }
      } catch (_) {
        // Fallback will drive until video is ready
      }
      const p = video.play();
      if (p && typeof p.catch === 'function') {
        p.catch(() => {
          useClockFallback = true;
          clockStart = performance.now() - (pos / 1000) * DURATION * 1000;
        });
      }
    }

    rafId = requestAnimationFrame(tick);
  }

  video.addEventListener('seeked', () => {
    if (pendingSeek !== null && !playing) {
      const target = pendingSeek;
      pendingSeek = null;
      syncVideoTime(target);
      return;
    }
    if (!playing && pos < 1000) {
      drawStage(pos);
    }
  });

  video.addEventListener('loadeddata', () => {
    if (pendingSeek !== null && !playing) {
      const target = pendingSeek;
      pendingSeek = null;
      syncVideoTime(target);
    } else if (!playing && pos < 1000) {
      drawStage(pos);
    }
  });

  video.addEventListener('error', () => {
    videoFailed = true;
    if (playing) {
      useClockFallback = true;
      clockStart = performance.now() - (pos / 1000) * DURATION * 1000;
    } else if (pos < 1000) {
      drawStage(pos);
    }
  });

  slider.addEventListener('input', () => seek(Number(slider.value)));
  stops.forEach((b) => b.addEventListener('click', () => seek(Number(b.dataset.at))));
  playBtn.addEventListener('click', startPlayback);

  window.addEventListener('resize', () => {
    applyDom(pos);
    if (pos < 1000) drawStage(pos);
  });

  document.addEventListener('visibilitychange', () => {
    if (document.hidden && playing) stop();
  });

  // Initial state: respect reduced motion; otherwise run muted intro once and settle at rest.
  if (reducedMotion) {
    seek(1000);
  } else {
    pos = 0;
    startPlayback();
  }
})();
