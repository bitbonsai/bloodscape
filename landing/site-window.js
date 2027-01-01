// The film as a page in the browser. On the third beat the whole scene shrinks into the window's page area while
// the window forms around it. From then on the scene is a tab there: its two canvases are copied frame by frame,
// so the window's own menus, blur and tabs work over it.
(() => {
  'use strict';
  const {film} = window, frame = document.querySelector('.desk iframe');
  const body = document.body;
  // The film always plays. A link to a section waits for its end.
  const arrive = () => { if (window.goal) { location.hash = window.goal; window.goal = ''; } };
  if (!film) {
    // Without WebGL there is no film, and the hero would cover the page for good.
    document.querySelector('#hero').classList.add('landed');
    body.classList.add('formed');
    arrive();
    return;
  }
  const {hero, orb, view} = film;
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  let pane, tab, scene, inkCopy, badgeCopy, hello, scale = 1, ox = 0, oy = 0, on = true;
  let landed = hero.classList.contains('landed'), moving = 0;

  // ---- The tab ----
  const loaded = new Promise(ok => {
    if (frame.contentDocument?.readyState==='complete' && frame.contentDocument.querySelector('.website')) ok();
    else frame.addEventListener('load', ok, {once:true});
  }).then(() => {
    const doc = frame.contentDocument, win = frame.contentWindow;
    const style = doc.createElement('style');
    style.textContent = `
      #favorites{grid-template-columns:repeat(auto-fit,minmax(52px,1fr))}
      @font-face{font-family:'Cormorant Garamond';font-weight:300;src:url(${new URL('site/cormorant-light.woff2',document.baseURI)}) format('woff2')}
      #film{position:absolute;inset:0;overflow:hidden;border-radius:inherit;background:#140206;color:#faefdc;text-align:center}
      #film .scene{position:absolute;left:0;top:0;transform-origin:0 0}
      #film canvas,#film img{position:absolute;display:block;border-radius:0}
      #film .hello{position:absolute;margin:0}
      #film h1{margin:0;font-family:'Cormorant Garamond',Baskerville,serif;font-weight:300;line-height:.95;letter-spacing:-.045em;color:#faefdc}
      #film p{position:relative;width:max-content;margin:.9em auto 0;line-height:1.5;font-family:-apple-system,BlinkMacSystemFont,sans-serif;color:#faefdc}
      #film em{position:relative;font-style:normal;color:#ff5c67}
      #film u{text-decoration:none}
      #film svg{position:absolute;left:-12%;top:82%;width:126%;height:auto;overflow:visible;transform:rotate(-2deg);fill:#ff5c67;stroke:none}
      #film .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}`;
    doc.head.append(style);
    pane = doc.querySelector('.website');
    tab = doc.createElement('div');
    tab.id = 'film';
    scene = doc.createElement('div');
    scene.className = 'scene';
    inkCopy = doc.createElement('canvas');
    badgeCopy = doc.createElement('canvas');
    hello = doc.createElement('div');
    hello.className = 'hello';
    for (const node of document.querySelector('#hello').children) hello.append(doc.importNode(node,true));
    hello.querySelector('#caret')?.remove();
    scene.append(inkCopy,badgeCopy,hello);
    if (film.failed) { const img = doc.createElement('img'); img.src = new URL('intro/badge.webp',document.baseURI); img.alt = ''; badgeCopy.replaceWith(img); badgeCopy = img; }
    tab.append(scene);
    pane.append(tab);

    // The demo keeps its own list of tabs. Ours goes first in it.
    win.filmPage = name => {
      on = name==='Bloodscape';
      tab.hidden = !on;
      if (landed) film.away(!on);
      if (on) fit();
    };
    win.eval(`(() => {
      logos.Bloodscape = 'bloodscape';
      hosts.Bloodscape = 'bloodscape.org';
      samples.Bloodscape = ['article','Bloodscape',''];
      spaces[0].pins = ['Journal'];
      spaces[0].tabs = ['Bloodscape','Fieldwork','Atlas'];
      spaces[0].active = 'Bloodscape';
      const page = renderPage;
      renderPage = function(name, where) { const out = page.apply(this, arguments); if (!where) filmPage(name); return out; };
      window.openFilm = () => { spaces[0].active = 'Bloodscape'; spaces[0].activeGroup = 'today'; switchSpace(0); };
      openFilm();
    })()`);
    // DevTools (⌘K) shows a copy of the page. A copied canvas is empty, so it gets the picture of that moment.
    const study = doc.querySelector('#devStudy');
    study.addEventListener('load',() => {
      const there = study.contentDocument;
      there.head.append(there.importNode(style,true));
      there.querySelectorAll('#film canvas').forEach((c,i) => { const from = [inkCopy,badgeCopy][i]; if (from.getContext) c.getContext('2d').drawImage(from,0,0); });
    });
    new ResizeObserver(fit).observe(pane);
    const there = e => {
      const p = pane.getBoundingClientRect(), h = hero.getBoundingClientRect();
      return {clientX:h.left+(e.clientX-p.left-ox)/scale, clientY:h.top+(e.clientY-p.top-oy)/scale};
    };
    tab.addEventListener('pointermove',e=>film.look(there(e)),{passive:true});
    doc.addEventListener('pointerup',()=>film.wake());
    tab.addEventListener('pointerleave',()=>film.release());
    tab.addEventListener('click',e=>film.tap(there(e)));
    fit();
  });

  // The scene covers the page area, as large as it has to be and centred.
  function room(w,h) {
    const W = hero.clientWidth, H = hero.clientHeight, s = Math.max(w/W,h/H);
    return {s, x:(w-W*s)/2, y:(h-H*s)/2, W, H};
  }
  function fit() {
    if (!pane || !pane.clientWidth || moving) return;
    const r = room(pane.clientWidth,pane.clientHeight), from = hero.getBoundingClientRect();
    scale = r.s; ox = r.x; oy = r.y;
    Object.assign(scene.style,{width:r.W+'px',height:r.H+'px',transform:`translate(${ox}px,${oy}px) scale(${scale})`});
    Object.assign(inkCopy.style,{left:0,top:0,width:r.W+'px',height:r.H+'px'});
    const put = (el,box) => Object.assign(el.style,{left:box.left-from.left+'px',top:box.top-from.top+'px',width:box.width+'px',height:box.height+'px'});
    put(badgeCopy,orb.getBoundingClientRect());
    const words = document.querySelector('#hello');
    put(hello,words.getBoundingClientRect());
    for (const tag of ['h1','p']) hello.querySelector(tag).style.fontSize = getComputedStyle(words.querySelector(tag)).fontSize;
  }
  function copy(from,to) {
    if (!to || !on || !to.getContext) return;
    if (to.width!==from.width || to.height!==from.height) { to.width=from.width; to.height=from.height; }
    const c = to.getContext('2d');
    c.clearRect(0,0,to.width,to.height);
    c.drawImage(from,0,0);
  }
  view.ink = c => copy(c,inkCopy);
  view.badge = c => copy(c,badgeCopy);

  // ---- Into the window ----
  function settle() {
    landed = true; moving = 0;
    hero.classList.add('landed');
    body.classList.remove('forming');
    body.classList.add('formed');
    hero.removeAttribute('style');
    film.remote(true);
    film.away(!on);
    fit();
    arrive();
  }
  function shrink(ms) {
    const mine = moving = performance.now();
    fit0();
    body.style.setProperty('--form',ms+'ms');
    body.classList.add('forming');
    requestAnimationFrame(function step(now) {
      if (moving!==mine) return;
      const t = Math.min(1,Math.max(0,(now-mine)/ms)), e = t<.5 ? 4*t*t*t : 1-(2-2*t)**3/2;
      const f = frame.getBoundingClientRect(), p = pane.getBoundingClientRect(), W = hero.clientWidth, H = hero.clientHeight;
      const mix = (a,b) => a+(b-a)*e;
      const box = {x:mix(0,f.left+p.left), y:mix(0,f.top+p.top), w:mix(W,p.width), h:mix(H,p.height)};
      const s = mix(1,Math.max(p.width/W,p.height/H)), x = box.x+(box.w-W*s)/2, y = box.y+(box.h-H*s)/2;
      hero.style.transform = `translate(${x}px,${y}px) scale(${s})`;
      hero.style.clipPath = `inset(${(H*s-box.h)/2/s}px ${(W*s-box.w)/2/s}px round ${mix(0,parseFloat(getComputedStyle(pane).borderTopLeftRadius)||10)/s}px)`;
      if (t<1) return requestAnimationFrame(step);
      // The same picture is in the tab by now, so this fade can't be seen.
      hero.animate([{opacity:1},{opacity:0}],{duration:160}).onfinish = () => { if (moving===mine) settle(); };
    });
  }
  // Places the copy before the scene moves. After that its own boxes are scaled.
  function fit0() { const m = moving; moving = 0; fit(); moving = m; }

  let hurry = false;
  view.third = () => loaded.then(() => {
    if (landed) return fit();
    if (moving) return;
    still ? settle() : shrink(hurry ? 800 : 2400);
    hurry = false;
  });
  view.replay = () => {
    moving = 0; landed = false; hurry = false;
    frame.contentWindow.openFilm?.();
    hero.classList.remove('landed');
    hero.removeAttribute('style');
    body.classList.remove('forming','formed');
    scrollTo({top:0,behavior:'instant'});
    hero.animate([{opacity:0},{opacity:1}],{duration:450});
  };
  // Scrolling on means the visitor wants the page.
  addEventListener('scroll',()=>{ if (!landed && !moving && scrollY>24) { hurry = true; film.skip(); } },{passive:true});
  addEventListener('resize',()=>{ if (moving && pane) settle(); else fit(); });
  if (landed) { arrive(); body.classList.add('formed'); film.remote(true); loaded.then(() => { fit(); film.redraw(); }); }
  else if (film.done) view.third();
})();
