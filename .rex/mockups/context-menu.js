const menuItems={
 Tab:'pin Pin Tab,folder Move to|›,split Open in Split View|⌘D,,copy Copy URL|⇧⌘C,layers Duplicate Tab,,close Close Tab|⌘W',
 'Pinned tab':'pin Unpin Tab,folder Move to|›,split Open in Split View|⌘D,,copy Copy URL|⇧⌘C,close Close Page|⌘W',
 '3 tabs':'pin Pin 3 Tabs,folder Move to|›,layers New Folder with 3 Tabs…,,copy Copy 3 Links,close Close 3 Tabs',
 Folder:'plus New Tab,folder New Folder,,pen Rename…,layers Move to|›,,trash Delete Folder…',
 'Empty space':'plus New Tab|⌘T,folder New Folder,rss New Live Folder…,,layers New Space…,back Reopen Closed Tab|⇧⌘T',
 Page:'back Back|⌘[,forward Forward|⌘],refresh Reload|⌘R,,rss Subscribe to Feed…,,code View Page Source|⌥⌘U,inspect Inspect',
 Link:'Peek Open Link in Peek,plus Open Link in New Tab,split Open Link in Split View,,copy Copy Link Address,inspect Inspect',
 Image:'photo Open Image in New Tab,download Save Image As…,copy Copy Image,,inspect Inspect',
 'Selected text':'copy Copy|⌘C,search Search the Web,book Look Up,world Translate…,,inspect Inspect',
 'Text field':'undo Undo|⌘Z,redo Redo|⇧⌘Z,,cut Cut|⌘X,copy Copy|⌘C,paste Paste|⌘V,select Select All|⌘A'
};
const alternatives={
 'Copy URL':'Copy as Markdown','Copy Link Address':'Copy Link as Markdown',
 'Copy 3 Links':'Copy 3 Links as Markdown','Duplicate Tab':'Duplicate in Split View','Copy Image':'Copy Image Address'
};
let optionHeld=false;
function showAlternates(held){
 if(held===optionHeld)return;
 optionHeld=held;
 for(const row of document.querySelectorAll('.menuSample [data-alternate]')){
  row.querySelector('span').textContent=held?row.dataset.alternate:row.dataset.label;
  const key=row.querySelector('small');if(key)key.hidden=held;
 }
}
window.addEventListener('keydown',e=>{if(e.key==='Alt')showAlternates(true)},true);
window.addEventListener('keyup',e=>{if(e.key==='Alt')showAlternates(false)});
window.addEventListener('blur',()=>showAlternates(false));
function renderContextMenu(menu,target,run,dismiss){
 menu.role='menu';
 let prefix='',last=0;
 function render(move=false){
  prefix='';menu.replaceChildren();
  menu.ariaLabel=move?'Move to':target;
  const items=move?'back Back,,star Favorites,folder Field Notes,layers Travel':menuItems[target];
  for(const item of items.split(',')){
   if(!item){menu.append(document.createElement('hr'));continue}
   const [action,key]=item.split('|'),glyph=action.split(' ')[0],label=action.slice(glyph.length+1);
   const row=menu.appendChild(document.createElement('button'));
   row.role='menuitem';row.tabIndex=menu.childElementCount===1?0:-1;
   row.innerHTML=icon(glyph);
   if(alternatives[label]){row.dataset.label=label;row.dataset.alternate=alternatives[label]}
   const title=row.appendChild(document.createElement('span'));
   title.textContent=optionHeld&&alternatives[label]||label;
   if(key){const hint=row.appendChild(document.createElement('small'));hint.textContent=key;hint.hidden=optionHeld&&!!alternatives[label]}
   if(key==='›')row.ariaHasPopup='menu';
   row.onpointermove=()=>{if(menu.matches(':popover-open')&&document.activeElement!==row)row.focus({preventScroll:true})};
   row.onclick=()=>{
    if(key==='›'){render(true);menu.firstElementChild.focus()}
    else if(move&&label==='Back'){render();menu.querySelector('[aria-haspopup]').focus()}
    else run(move?'Move to '+label:title.textContent);
   };
  }
  menu.onkeydown=e=>{
   e.stopPropagation();
   if(e.key==='Tab'){dismiss();return}
   const rows=[...menu.querySelectorAll('button')],i=rows.indexOf(e.target);
   if(i<0||e.ctrlKey||e.metaKey)return;
   if(e.key==='Escape'||e.key==='ArrowLeft'){
    if(move)rows[0].click();else dismiss();e.preventDefault();return;
   }
   if(e.key==='ArrowRight'&&e.target.ariaHasPopup){e.target.click();return}
   if(e.key==='ArrowUp'||e.key==='ArrowDown'){
    e.preventDefault();rows[(i+(e.key==='ArrowUp'?-1:1)+rows.length)%rows.length].focus();return;
   }
   if(e.key.length!==1||e.key===' ')return;
   const letter=e.altKey&&/^Key[A-Z]$/.test(e.code)?e.code.slice(3):e.key;
   prefix=(e.timeStamp-last<700?prefix:'')+letter.toLowerCase();last=e.timeStamp;
   rows.find(b=>b.querySelector('span').textContent.toLowerCase().startsWith(prefix))?.focus();
  };
 }
 render();
}
