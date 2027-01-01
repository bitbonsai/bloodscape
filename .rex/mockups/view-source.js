// Both studies operate on fixed sample HTML. Never parse source into the page.
function viewSource(panel,html,close){
 panel.parentElement.classList.add('sourceOnly');
 panel.innerHTML=`<div class="sourceFind"><input type="search" placeholder="Find in source" aria-label="Find in source"><output aria-live="polite"></output><button aria-label="Previous match">↑</button><button aria-label="Next match">↓</button></div>
 <pre id="codeSample" tabindex="0" aria-label="Page source"></pre>`;
 const bar=panel.firstElementChild,code=panel.querySelector('pre'),input=bar.querySelector('input'),count=bar.querySelector('output');
 const [prev,next]=bar.querySelectorAll('button');
 function control(glyph,label,id){
  const button=bar.appendChild(document.createElement('button'));
  button.ariaLabel=button.title=label;button.innerHTML=icon(glyph);
  if(id){button.id=id;button.ariaPressed=String(id==='pretty')}
  return button;
 }
 const format=control('format','Format','pretty'),wrap=control('wrap','Wrap','wrapCode'),split=control('split','Split View','splitCode');
 if(close)control('close','Close source').onclick=close;
 // Indent block boundaries only. Keep inline text and its whitespace intact.
 let depth=0;
 const formatted=html.split(/(?=<!doctype|<\/?(?:html|head|body|article|section|div|svg|g)\b|<(?:title|meta|img|h1|p|path|circle|rect|defs|filter|feTurbulence)\b)/i).map(line=>{
  if(/^<\//.test(line))depth--;
  const indent='  '.repeat(Math.max(0,depth));
  if(/^<(html|head|body|article|section|div|svg|g)\b/i.test(line))depth++;
  return indent+line;
 }).join('\n');
 let hits=[],current=0;
 function select(index){
  hits[current]?.classList.remove('match');
  current=hits.length?(index+hits.length)%hits.length:0;
  count.textContent=input.value?(hits.length?`${current+1} / ${hits.length}`:'No matches'):'';
  prev.disabled=next.disabled=hits.length<2;
  const hit=hits[current];if(!hit)return;
  hit.classList.add('match');
  const box=code.getBoundingClientRect(),r=hit.getBoundingClientRect();
  if(r.top<box.top||r.bottom>box.bottom)code.scrollTop+=r.top-box.top-box.height/2;
  if(r.left<box.left||r.right>box.right)code.scrollLeft+=r.left-box.left-box.width/2;
 }
 function draw(){
  code.replaceChildren();hits=[];
  const query=input.value.toLowerCase();
  for(const line of (format.ariaPressed==='true'?formatted:html).split('\n')){
   const row=code.appendChild(document.createElement('div'));
   const lower=line.toLowerCase();let start=0,end=0,mark;
   for(const token of line.split(/(<[^>]*>)/)){
    const tag=token.startsWith('<');
    for(const bit of tag?token.split(/("[^"]*")/):[token]){
     const stop=start+bit.length;
     while(start<stop){
      if(start>=end){
       const at=query?lower.indexOf(query,start):-1;
       mark=at===start?row.appendChild(document.createElement('mark')):null;
       if(mark)hits.push(mark);
       end=mark?start+query.length:at<0?line.length:at;
      }
      const parent=mark||row;
      const node=tag?parent.appendChild(document.createElement(bit.startsWith('"')?'i':'b')):parent;
      node.append(line.slice(start,Math.min(end,stop)));start=Math.min(end,stop);
     }
    }
   }
  }
  select(0);
 }
 for(const b of [format,wrap,split])b.onclick=()=>{
  b.ariaPressed=String(b.ariaPressed!=='true');
  if(b===format)draw();
  if(b===wrap)code.style.whiteSpace=b.ariaPressed==='true'?'pre-wrap':'pre';
  if(b===split)panel.parentElement.classList.toggle('sourceOnly',b.ariaPressed!=='true');
 };
 input.oninput=draw;prev.onclick=()=>select(current-1);next.onclick=()=>select(current+1);
 input.onkeydown=e=>{
  if(e.key==='Enter'){e.preventDefault();select(current+(e.shiftKey?-1:1))}
  if(e.key==='Escape'&&input.value){e.preventDefault();e.stopPropagation();input.value='';draw()}
 };
 draw();
}
