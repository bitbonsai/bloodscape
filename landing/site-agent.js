// The agent demo: a booking on a sample site that stops for a one-time code, which the visitor types.
// The names of the tools are those of blood-browser's MCP server.
(() => {
  'use strict';
  const $ = sel => document.querySelector(sel);
  const demo = $('#demo');
  if (!demo) return;
  const site = $('#site'), log = $('#log'), drop = $('#drop'), addr = $('#addr'), sms = $('#sms');
  const form = $('#reply'), field = $('#code'), send = form.querySelector('button');
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const CODE = '417902', STOP = Symbol();
  let run = 0, answer = null, quick = false;

  const el = (tag,name,text) => { const e = document.createElement(tag); if (name) e.className = name; if (text) e.textContent = text; return e; };
  function add(e) { log.append(e); log.scrollTop = log.scrollHeight; return e; }
  const step = name => site.classList.add(name);
  const find = id => site.querySelector('[data-id="'+id+'"]');

  function reset() {
    log.replaceChildren();
    site.className = 'site';
    site.querySelectorAll('.hit').forEach(e => e.classList.remove('hit'));
    site.querySelectorAll('.boxes i').forEach(i => { i.textContent = ''; });
    addr.textContent = 'about:blank';
    drop.style.translate = '';
    sms.hidden = true;
    demo.classList.remove('asking');
    listen(false);
    answer = null;
  }
  function listen(on,over) {
    field.disabled = send.disabled = !on;
    field.value = '';
    field.placeholder = on ? 'Type the code' : over ? 'All done' : 'The agent is working…';
  }

  async function play() {
    const mine = ++run;
    const wait = async ms => { if (!quick) await new Promise(r => setTimeout(r,ms)); if (mine!==run) throw STOP; };
    const say = async (who,text) => {
      const e = add(el('p',who));
      if (quick || who==='me') { e.textContent = text; await wait(500); return e; }
      for (const word of text.split(/(?<= )/)) { e.textContent += word; log.scrollTop = log.scrollHeight; await wait(34); }
      await wait(420);
      return e;
    };
    const tool = async (name,what,work) => {
      const e = add(el('div','tool'));
      e.append(el('i'),el('code','',name),el('span','',what));
      await wait(260);
      await work?.();
      await wait(240);
      e.classList.add('ok');
      await wait(200);
    };
    // The pointer is a drop. It runs to the element, then lands on it.
    const press = async id => {
      const to = find(id), a = site.getBoundingClientRect(), b = to.getBoundingClientRect();
      drop.style.translate = (b.left-a.left+Math.min(b.width*.62,150))+'px '+(b.top-a.top+b.height*.5)+'px';
      await wait(760);
      drop.classList.add('press');
      const ring = el('span','ring');
      ring.style.left = (b.left-a.left+Math.min(b.width*.62,150)+8)+'px';
      ring.style.top = (b.top-a.top+b.height*.5+8)+'px';
      if (!quick) { site.append(ring); setTimeout(() => ring.remove(),700); }
      to.classList.add('hit');
      await wait(200);
      drop.classList.remove('press');
    };
    try {
      reset();
      await wait(500);
      await say('me','Get two of us to Mull on Friday. After breakfast, please.');
      await tool('browser_navigate','ferries.example',async () => { addr.textContent = 'ferries.example'; step('open'); await wait(650); step('there'); });
      await tool('browser_snapshot','12 elements');
      await tool('browser_click','“Fri 19”',async () => { await press('fri'); step('friday'); });
      await say('it','There are three sailings. The 07:30 leaves before breakfast and the 13:20 is full, so I’ll take the 09:55.');
      await tool('browser_click','“09:55”',async () => { await press('nine'); step('chosen'); await wait(500); });
      await tool('browser_click','“Hold 2 seats”',async () => { await press('hold'); await wait(150); step('asked'); });
      const hand = add(el('div','tool hand'));
      hand.append(el('i'),el('code','','browser_handoff'),el('span','','2fa'));
      await wait(500);
      await say('it','They sent you a code. What does it say?');
      demo.classList.add('asking');
      sms.hidden = false;
      log.scrollTop = log.scrollHeight; // the message has just taken some of its room
      listen(true);
      // A visitor who only watches sees it answered after a while.
      const typed = quick ? CODE : await new Promise((ok,no) => {
        answer = ok;
        const idle = setInterval(() => {
          if (mine!==run) { clearInterval(idle); no(STOP); }
          else if (!field.value && document.activeElement!==field && --left<=0) { clearInterval(idle); ok(CODE); }
        },500);
        let left = 24;
      });
      answer = null;
      if (mine!==run) throw STOP;
      demo.classList.remove('asking');
      sms.hidden = true;
      listen(false);
      await say('me',typed);
      hand.classList.add('ok');
      await tool('browser_type','the code',async () => { for (const [i,box] of [...site.querySelectorAll('.boxes i')].entries()) { box.textContent = CODE[i]; await wait(90); } });
      await tool('browser_click','“Confirm”',async () => { await wait(200); step('held'); });
      step('sail');
      await say('it','I’m holding two seats on the 09:55 until Thursday. Nothing is paid yet.');
      listen(false,true);
    } catch (e) { if (e!==STOP) throw e; }
  }

  form.onsubmit = e => {
    e.preventDefault();
    const code = field.value.replace(/\D/g,'');
    if (!answer || !code) return;
    if (code===CODE) return answer(CODE);
    field.value = '';
    add(el('p','it','That one didn’t work. It’s in the message below.'));
  };
  sms.onclick = () => { if (answer) answer(CODE); };
  $('#rerun').onclick = play;
  reset();
  if (still) { quick = true; play().then(() => { quick = false; }); }
  else new IntersectionObserver((entries,seen) => { if (entries[0].isIntersecting) { seen.disconnect(); play(); } },{threshold:.35}).observe(demo);
})();
