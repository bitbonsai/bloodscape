// The page below the hero: the bar, the race, the terminal and DevTools.
(() => {
  'use strict';
  const $ = sel => document.querySelector(sel);
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  function whenSeen(el, run) {
    new IntersectionObserver((entries, seen) => { if (entries[0].isIntersecting) { seen.disconnect(); run(); } }, {threshold:.4}).observe(el);
  }

  // ⌘K belongs to the window in the picture while that is on screen.
  const demo = $('#browser iframe'), dev = $('#devtools iframe');
  // The frame does the blurring for the window in it, so it follows Blur and Roundness in that window's Settings.
  function glass(frame) {
    const inside = frame.contentDocument, win = inside?.querySelector('.window');
    if (!win) return;
    const follow = () => {
      frame.style.setProperty('--blur', getComputedStyle(win).getPropertyValue('--blur'));
      frame.style.borderRadius = getComputedStyle(win).borderRadius;
    };
    const watch = new MutationObserver(follow);
    for (const el of [inside.documentElement, inside.body, win]) watch.observe(el, {attributes:true, attributeFilter:['style','class']});
    follow();
  }
  // DevTools from the UI Lab colours HTML only. This adds JavaScript: the console and what is typed there, responses, and objects.
  // Highlights lie over the text and leave its nodes alone. Browsers without them show it in one colour.
  const token = /(?<note>\/\/.*|\/\*[^]*?\*\/)|(?<text>"(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?|`(?:\\.|[^`\\])*`?)|(?<number>(?<![\w$])\d[\d.]*)|(?<word>(?<![\w$.])(?:async|await|break|case|catch|class|const|continue|default|delete|do|else|export|extends|false|finally|for|from|function|if|import|in|instanceof|let|new|null|of|return|super|switch|this|throw|true|try|typeof|undefined|var|void|while|yield)(?![\w$]))|(?<name>[\w$-]+(?=:)|[\w$]+(?=\())/g;
  const colours = {note:'#b9adb9', text:'#a7e6be', number:'#ffcf80', word:'#dfbaff', name:'#93caff'};
  function colour(frame) {
    const study = frame.contentDocument?.querySelector('#devStudy');
    study?.addEventListener('load', () => {
      const win = study.contentWindow, doc = study.contentDocument, input = doc.querySelector('#prompt input');
      if (!win.Highlight || !input || doc.querySelector('#prompt-copy')) return;
      const style = doc.createElement('style'), typed = doc.createElement('span');
      style.textContent = Object.entries(colours).map(([kind,c]) => `::highlight(js-${kind}){color:${c}}`).join('') + `
        .highlight-box,.preview-dot,.preview-hud{--accent:#b02f48}
        #prompt{position:relative}
        #prompt input{padding:0;-webkit-text-fill-color:transparent;caret-color:var(--text)}
        #prompt input::placeholder{-webkit-text-fill-color:var(--muted)}
        #prompt-copy{position:absolute;overflow:hidden;white-space:pre;pointer-events:none;color:var(--text);font:13px var(--mono)}`;
      doc.head.append(style);
      typed.id = 'prompt-copy';
      typed.ariaHidden = 'true';
      input.after(typed);
      const paint = () => {
        // An input can't hold colours, so its text is clear and this copy lies on it.
        typed.textContent = input.value;
        Object.assign(typed.style, {left:input.offsetLeft+'px', top:input.offsetTop+'px', width:input.offsetWidth+'px', lineHeight:input.offsetHeight+'px'});
        typed.scrollLeft = input.scrollLeft;
        const found = Object.fromEntries(Object.keys(colours).map(kind => [kind, new win.Highlight()]));
        const nodes = [typed.firstChild];
        for (const {firstChild:asked, childNodes:[,answer]} of doc.querySelectorAll('.consoleLine > span')) nodes.push(asked, answer?.nodeType===3 && !isNaN(answer.data) && answer);
        for (const box of doc.querySelectorAll('.jsonTree, .netContent')) {
          const walk = doc.createTreeWalker(box, 4);
          while (walk.nextNode()) if (!walk.currentNode.parentElement.closest('[class^=hl-]')) nodes.push(walk.currentNode);
        }
        for (const node of nodes) for (const m of node ? node.data.matchAll(token) : []) {
          const range = doc.createRange();
          range.setStart(node, m.index);
          range.setEnd(node, m.index+m[0].length);
          found[Object.keys(colours).find(kind => m.groups[kind]!==undefined)].add(range);
        }
        for (const kind in found) win.CSS.highlights.set('js-'+kind, found[kind]);
      };
      const watch = new MutationObserver(paint);
      for (const id of ['#log','#requests']) watch.observe(doc.querySelector(id), {childList:true, subtree:true});
      for (const type of ['input','keydown','scroll','focus']) input.addEventListener(type, () => win.requestAnimationFrame(paint));
      paint();
    });
  }
  for (const frame of [demo,dev]) {
    const ready = () => { glass(frame); colour(frame); };
    frame.addEventListener('load', ready);
    if (frame.contentDocument?.readyState==='complete') ready();
  }
  // The pictures in Features are the same window, each in a state of its own.
  // Each card has a window of its own: favorites, pins and tabs.
  const fill = (favorites,pins,tabs) => `dense.checked = false; dense.onchange(); profiles[0].favorites = ${JSON.stringify(favorites)}; spaces[0].pins = ${JSON.stringify(pins)}; spaces[0].tabs = ${JSON.stringify(tabs)}; switchSpace(0);`;
  const narrow = '.window aside:not([hidden]){width:232px!important}';
  const scenes = {
    split: fill([],[],['Fieldwork','Atlas','Journal'])+`show('split')`,
    tint: fill(['Gmail','Calendar','Maps'],[],['Journal','Music','YouTube']),
    cmd: fill(['Gmail','HEY.com'],['Calendar'],['Atlas','Reddit','Photos'])+`show('palette'); $('#query').value = 're'; $('#query').oninput()`,
    peek: fill([],['Gmail'],['Reader','Wikipedia','Airbnb'])+`presentRoute({url:new URL('https://atlas.example/hebrides'), target:1, mode:'Peek'})`,
    who: `profiles[0].favorites = ['Gmail','Calendar','Maps']; profiles[1].favorites = ['Gmail','Calendar','Slack']; switchSpace(0)`,
  };
  const looks = {
    // The panes are narrower than the lab expects, but the active one keeps its buttons.
    split: narrow+'#favorites{display:none!important}.paneHead{grid-template-columns:1fr minmax(0,1.7fr) 1fr!important}.paneHead :is(.optional,button:disabled){display:inline-flex!important}',
    tint: narrow,
    cmd: narrow+'.window .sheet:not(.compact){width:520px!important;top:62px!important}',
    peek: narrow+'#routePreview.peek{inset:0!important;padding:0 60px!important}',
    nap: `#favorites,.spaceRow,#folders,#pins,.newtab,.lights{display:none!important}.scroll{margin-top:0!important}aside{padding-top:8px!important}
      #today button{transition:color .8s,opacity .8s}.asleep #today button:not(.active){opacity:.42}${[2,3,4,5,6].map(i => `#today button:nth-child(${i}){transition-delay:${(i-2)*.35}s}`).join('')}`,
  };
  function paint(frame) {
    const {value, parentElement:{style}} = $('.tint :checked'), grain = $('.noise input').value, list = value.split(' '), mixed = list.length>1;
    const colors = list.map((color,i) => ({color, x:20+60*i/(list.length-1||1), y:28+44*i/(list.length-1||1)}));
    $('.noise').style.setProperty('--pick', style.getPropertyValue('--g') || style.getPropertyValue('--c'));
    frame.contentWindow.eval(`loadTint({...defaultTint(0), ${mixed ? `colors:${JSON.stringify(colors)},` : ''} gradient:${mixed}, hasGradient:${mixed}, solidColor:{color:'${list[0]}'}, shade:${mixed ? 58 : 46}}, 0);
      $('#grain').value = ${grain}; $('#grain').oninput()`);
  }
  for (const frame of document.querySelectorAll('.lab')) {
    const set = () => {
      const win = frame.contentWindow, doc = frame.contentDocument, scene = frame.dataset.scene;
      if (!doc?.querySelector('.window') || doc.body.dataset.scene) return;
      doc.body.dataset.scene = scene;
      // Nothing in a picture may scroll the page or take the keyboard while it loads.
      win.Element.prototype.scrollIntoView = win.HTMLElement.prototype.focus = () => {};
      const had = document.activeElement;
      glass(frame);
      if (looks[scene]) doc.head.append(Object.assign(doc.createElement('style'), {textContent:looks[scene]}));
      if (scenes[scene]) win.eval(scenes[scene]);
      if (scene==='tint') { paint(frame); $('.tint fieldset').oninput = () => paint(frame); }
      if (scene==='nap') whenSeen(frame.parentElement, () => doc.body.classList.add('asleep'));
      if (scene==='who' && !still) {
        let seen = false, work = false;
        new IntersectionObserver(([e]) => { seen = e.isIntersecting; }).observe(frame.parentElement);
        setInterval(() => { if (seen) win.eval(`switchSpace(${(work = !work) ? 2 : 0})`); }, 2600);
      }
      requestAnimationFrame(() => {
        if (document.activeElement===frame) { frame.blur(); if (had && had!==document.body) had.focus({preventScroll:true}); }
      });
    };
    frame.addEventListener('load', set);
    set();
  }
  addEventListener('keydown', e => {
    if (!(e.metaKey || e.ctrlKey) || e.key.toLowerCase()!=='k') return;
    const frame = [demo,dev].find(f => { const r = f.getBoundingClientRect(); return r.bottom>=200 && r.top<=innerHeight-120; }), inside = frame?.contentDocument;
    if (!inside?.body) return;
    e.preventDefault();
    frame.contentWindow.focus();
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

  // Until the first release both buttons ask for an email address.
  const notify = $('#notify'), form = notify.querySelector('form'), said = $('#notify-text');
  for (const b of document.querySelectorAll('.notify')) b.onclick = () => notify.showModal();
  notify.querySelector('.shut').onclick = () => notify.close();
  notify.onpointerdown = e => { if (e.target===notify) notify.close(); };
  form.onsubmit = async e => {
    e.preventDefault();
    const data = Object.fromEntries(new FormData(form)), button = form.querySelector('.btn');
    button.disabled = true;
    // The service answers only the address that is registered for this form.
    const sent = await fetch(form.action, {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data), signal:AbortSignal.timeout(10000)}).then(r => r.ok, () => false);
    button.disabled = false;
    if (!sent) { said.textContent = 'That didn’t go through. Please try again in a minute.'; return; }
    $('#notify-title').textContent = 'You’re on the list';
    said.textContent = `We’ll write to ${data.email} when you can download Bloodscape.`;
    for (const el of form.querySelectorAll('.field, .fine')) el.hidden = true;
    notify.querySelector('.shut').focus();
  };

  // The same window again, with DevTools open and the headline picked.
  function inspect() {
    const lab = dev.contentWindow, doc = dev.contentDocument, study = doc?.querySelector('#devStudy');
    if (!study || study.src) return;
    // DevTools takes the keyboard when it loads, and picking a node scrolls to it. Neither may move a visitor who is elsewhere on the page.
    const had = document.activeElement;
    dev.inert = true;
    study.addEventListener('load', () => {
      const tools = study.contentWindow, nodes = tools.Element.prototype, scroll = nodes.scrollIntoView;
      nodes.scrollIntoView = () => {};
      tools.document.querySelectorAll('.dt-tab')[2].click();
      tools.selectNode(tools.document.querySelector('#pageRoot h1'));
      requestAnimationFrame(() => requestAnimationFrame(() => { nodes.scrollIntoView = scroll; }));
      dev.inert = false;
      if (document.activeElement===dev) { dev.blur(); if (had && had!==document.body) had.focus({preventScroll:true}); }
    }, {once:true});
    lab.eval(`spaces[0].pins = ['Calendar']; switchSpace(0); show('devtools');`);
  }
  dev.addEventListener('load', inspect);
  if (dev.contentDocument?.readyState==='complete') inspect();
})();
