// The page below the hero: the bar, the race, the terminal and the page to edit.
(() => {
  'use strict';
  const $ = sel => document.querySelector(sel);
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  function whenSeen(el, run) {
    new IntersectionObserver((entries, seen) => { if (entries[0].isIntersecting) { seen.disconnect(); run(); } }, {threshold:.4}).observe(el);
  }

  // ⌘K belongs to the window in the picture while that is on screen.
  const demo = $('#browser iframe');
  // The frame does the blurring for the window in it, so it follows Blur and Roundness in that window's Settings.
  function glass() {
    const inside = demo.contentDocument, win = inside?.querySelector('.window');
    if (!win) return;
    const follow = () => {
      demo.style.setProperty('--blur', getComputedStyle(win).getPropertyValue('--blur'));
      demo.style.borderRadius = getComputedStyle(win).borderRadius;
    };
    const watch = new MutationObserver(follow);
    for (const el of [inside.documentElement, inside.body, win]) watch.observe(el, {attributes:true, attributeFilter:['style','class']});
    follow();
  }
  demo.addEventListener('load', glass);
  if (demo.contentDocument?.readyState==='complete') glass();
  addEventListener('keydown', e => {
    if (!(e.metaKey || e.ctrlKey) || e.key.toLowerCase()!=='k') return;
    const r = demo.getBoundingClientRect(), inside = demo.contentDocument;
    if (r.bottom<200 || r.top>innerHeight-120 || !inside?.body) return;
    e.preventDefault();
    demo.contentWindow.focus();
    inside.body.dispatchEvent(new KeyboardEvent('keydown', {key:'k', metaKey:true, bubbles:true}));
  });

  const race = $('.race');
  // Runs numbers up together. Each entry: element, last value, and how long it takes in ms.
  const runs = new WeakMap();
  function count(key, list) {
    const mine = {}, from = performance.now();
    runs.set(key, mine);
    (function step(now) {
      if (runs.get(key)!==mine) return;
      let busy = false;
      for (const [el,to,ms] of list) {
        const p = Math.min(1, Math.max(0, (now-from)/ms));
        el.textContent = Math.round(to*p);
        el.classList.toggle('in', p===1);
        if (p<1) busy = true;
      }
      if (busy) requestAnimationFrame(step);
    })(from);
  }
  function restart(el) { el.classList.remove('play'); void el.offsetWidth; el.classList.add('play'); }
  const times = [...race.querySelectorAll('strong')].map(el => [el, +el.textContent, el.textContent*10]);
  function go() { restart(race); if (!still) count(race, times); }
  // With WebGL the race is liquid, and site-liquid.js runs it.
  if (!race.classList.contains('wet')) {
    $('#again').onclick = go;
    whenSeen(race, go);
  }

  // Every bar takes as long as its page did, times eight. So the first to stop is the first that loaded.
  const loads = $('.loads'), bars = [...loads.querySelectorAll('.pair i')];
  const loadTimes = bars.map(i => { const b = i.nextElementSibling, ms = b.textContent*8; i.style.setProperty('--ms', ms+'ms'); return [b, +b.textContent, ms]; });
  function load() { restart(loads); if (!still) count(loads, loadTimes); }
  $('#reload').onclick = load;
  whenSeen(loads, load);

  // The window takes as long to open as the app did. Closing it first is only for the show.
  const app = $('.launch'), took = $('.app h3 b');
  let opening;
  function open() {
    clearTimeout(opening);
    app.classList.remove('up');
    opening = setTimeout(() => { app.classList.add('up'); if (!still) count(app, [[took,125,125]]); }, 450);
  }
  app.querySelector('button').onclick = open;
  if (!still) {
    whenSeen(app, open);
    const beat = $('.beat');
    new IntersectionObserver(([e]) => beat.classList.toggle('on', e.isIntersecting)).observe(beat);
  }

  // Types what a real run printed. Without motion, or before it is seen, all of it is there.
  const term = $('#term'), stage = $('.stage2'), lines = [...term.querySelectorAll('span')], text = lines.map(l => l.textContent);
  const wait = ms => new Promise(r => setTimeout(r, ms));
  let turn = 0;
  async function type() {
    const mine = ++turn;
    term.style.minHeight = term.offsetHeight+'px';
    lines.forEach(l => { l.textContent = ''; l.classList.add('hide'); });
    stage.classList.add('wait');
    for (let i=0; i<lines.length; i++) {
      lines[i].classList.remove('hide');
      if (lines[i].className==='cmd') for (const ch of text[i]) {
        lines[i].textContent += ch;
        await wait(17);
        if (mine!==turn) return;
      } else lines[i].textContent = text[i];
      await wait(320);
      if (mine!==turn) return;
      if (!i) { stage.classList.remove('wait'); await wait(700); }
    }
  }
  $('#retype').onclick = type;
  if (!still) whenSeen(term, type);

  for (const b of document.querySelectorAll('[data-copy]')) b.onclick = async () => {
    const label = b.querySelector('span');
    try { await navigator.clipboard.writeText(b.dataset.copy); label.textContent = 'Copied'; }
    catch { label.textContent = 'Select and copy'; }
    setTimeout(() => label.textContent = 'Copy', 1600);
  };

  const head = $('#head'), diff = $('#diff'), first = head.textContent;
  const bold = $('#bold'), red = $('#red');
  function show() {
    const now = head.textContent.replace(/\s+/g,' ').trim(), rows = [];
    if (now!==first) rows.push(['','h1'],['del','- '+first],['add','+ '+now]);
    const css = [];
    if (head.classList.contains('bold')) css.push(['del','- font-weight: 400;'],['add','+ font-weight: 700;']);
    if (head.classList.contains('red')) css.push(['del','- color: #2a1b1c;'],['add','+ color: #a80f2b;']);
    if (css.length) rows.push(['','.story h1 {'],...css,['','}']);
    if (!rows.length) rows.push(['','Nothing changed yet.']);
    diff.replaceChildren(...rows.map(([kind,line]) => { const s = document.createElement('span'); s.className = kind; s.textContent = line; return s; }));
  }
  head.oninput = show;
  head.onkeydown = e => { if (e.key==='Enter') { e.preventDefault(); head.blur(); } };
  for (const [b,name] of [[bold,'bold'],[red,'red']]) b.onclick = () => { b.setAttribute('aria-pressed', String(head.classList.toggle(name))); show(); };
  bold.click();
})();
