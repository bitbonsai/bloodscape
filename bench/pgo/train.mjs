// Runs an instrumented build over public, generated pages. See README.md. No recordings, no live addresses.
//   LLVM_PROFILE_FILE=DIR/%8m.profraw node bench/pgo/train.mjs INSTRUMENTED [--jobs 7]
//   ... node bench/pgo/train.mjs INSTRUMENTED_PROBE --shell BROWSER     the window of macOS, which the probe runs unseen
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { generate } from '../../tests/corpus/generate.mjs';
import { serve } from '../../tests/lab/server.mjs';

const REPO = path.resolve(import.meta.dirname, '../..'), JS = path.join(REPO, 'bench/js');
const read = (f) => fs.readFileSync(path.join(JS, f), 'utf8');
const [bin] = process.argv.slice(2), at = process.argv.indexOf('--jobs'), jobs = at > 0 ? +process.argv[at + 1] : 7;
const shell = process.argv.indexOf('--shell'), browser = shell > 0 && path.resolve(process.argv[shell + 1]);
if (!bin) throw Error('expected an instrumented executable');

// A stylesheet with the mix large sites ship: utility classes, components, states, media queries, custom properties.
function sheet(n) {
  const out = [':root{--gap:8px;--ink:#223;--card:#fff;--line:rgba(0,0,0,.12)}*,*::before,*::after{box-sizing:border-box}body{margin:0;font:16px/1.5 sans-serif;color:var(--ink)}'];
  const props = ['margin-top', 'padding', 'gap', 'font-size', 'border-radius', 'width', 'line-height', 'letter-spacing'];
  for (let i = 0; i < n; i++) {
    const v = i % 40, p = props[i % props.length];
    switch (i % 10) {
      case 0: case 1: case 2: case 3: out.push(`.u-${i}{${p}:${v / 4}rem}`); break;
      case 4: out.push(`.card-${i}>.title:not(:last-child),.card-${i} .title a:hover{color:hsl(${i % 360} 50% 40%);font-weight:600}`); break;
      case 5: out.push(`.nav-${i} li:nth-child(2n+1) a[href^="/p"]{display:flex;gap:var(--gap);border:1px solid var(--line)}`); break;
      case 6: out.push(`@media (min-width:${400 + (i % 6) * 200}px){.md-${i}{display:grid;grid-template-columns:repeat(${2 + i % 4},1fr);${p}:${v}px}}`); break;
      case 7: out.push(`.btn-${i}::before{content:"";position:absolute;inset:0;background:linear-gradient(90deg,#fff${i % 10},transparent)}`); break;
      case 8: out.push(`[data-state="s${i}"] .item.active~.item,[data-kind=k${i}]{transition:opacity .2s ease,transform .3s;opacity:.${1 + i % 9}}`); break;
      default: out.push(`.list-${i} .row:first-child,.is-open .panel-${i}{box-shadow:0 1px ${v}px var(--line);background:var(--card)}`);
    }
  }
  return out.join('\n');
}
// What page scripts do beside the framework: state, markup, observers, timers, forced reads, storage, text work.
const APP = `
class Store{constructor(){this.items=new Map();this.subs=new Set()}on(f){this.subs.add(f);return()=>this.subs.delete(f)}set(k,v){this.items.set(k,{...this.items.get(k),...v,at:Date.now()});for(const f of this.subs)f(k,this.items.get(k))}get(k){return this.items.get(k)}}
const store=new Store(),log=[],esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
function merge(a,...r){for(const o of r)for(const k in o)if(Object.prototype.hasOwnProperty.call(o,k))a[k]=o[k]&&typeof o[k]==='object'&&!Array.isArray(o[k])?merge(a[k]||{},o[k]):o[k];return a}
function card(i){const c=merge({},{id:i,tags:['a'+i%7,'b'+i%5],price:{value:i*1.25,unit:'EUR'}},{title:'Item '+i});
 return \`<article class="card card-\${i*10+4} u-\${i} u-\${i+20} md-\${i*10+6}" data-kind="k\${i*10+8}" data-id="\${c.id}"><h3 class="title"><a href="/p/\${i}">\${esc(c.title)}</a></h3><p class="u-\${i%40}">\${c.tags.map(esc).join(', ')} <b>\${c.price.value.toFixed(2)}</b></p><button class="btn btn-\${i*10+7}" type="button">Add</button></article>\`}
const host=document.createElement('main');host.className='is-open';document.body.appendChild(host);
host.innerHTML=Array.from({length:120},(_,i)=>card(i)).join('');
const seen=new WeakMap();
new MutationObserver(l=>{for(const m of l)for(const n of m.addedNodes)seen.set(n,(seen.get(n)||0)+1)}).observe(host,{childList:true,subtree:true,attributes:true});
host.addEventListener('click',e=>{const b=e.target.closest('.card');if(b){b.classList.toggle('active');store.set(b.dataset.id,{open:b.classList.contains('active')})}});
store.on((k,v)=>log.push(k+':'+JSON.stringify(v)));
const cards=[...document.querySelectorAll('.card')];
cards.forEach((c,i)=>{if(i%6===0)c.querySelector('button').dispatchEvent(new MouseEvent('click',{bubbles:true}))});
for(let i=0;i<cards.length;i+=8){const r=cards[i].getBoundingClientRect(),s=getComputedStyle(cards[i]);cards[i].style.setProperty('--h',Math.round(r.height)+'px');if(s.display==='none'||cards[i].offsetWidth<0)throw Error('hidden');cards[i].setAttribute('aria-label',cards[i].textContent.trim().slice(0,20))}
let n=0;function tick(t){host.style.transform='translateY('+(n%3)+'px)';for(const c of cards.slice(n*4,n*4+4)){c.classList.toggle('list-'+(n*10+9));c.firstChild.firstChild.textContent+=n}if(++n<20)requestAnimationFrame(tick)}
requestAnimationFrame(tick);
(async()=>{for(let i=0;i<30;i++){await null;await new Promise(r=>setTimeout(r,i%3));store.set('job'+i%5,JSON.parse(JSON.stringify({i,list:cards.slice(0,9).map((c,j)=>({j,id:c.dataset.id}))})))}const words=document.body.innerText.toLowerCase().split(/\\W+/).filter(Boolean),count=words.reduce((m,w)=>(m[w]=(m[w]||0)+1,m),{});document.title=Object.entries(count).sort((a,b)=>b[1]-a[1]||(a[0]<b[0]?-1:1)).slice(0,5).map(x=>x.join('=')).join(' ')})();`;
const LIST = `var root=document.getElementById('root');function list(h){var rows=[];for(var i=0;i<100;i++)rows.push(h('li',{key:i,className:'row u-'+i,'data-i':i},'row '+i));return h('ul',null,rows)}
function checkList(){if(root.firstChild.childNodes.length!==100)throw Error('short list')}\n`;

// What a scene made with three.js does for each frame: classes of vectors and matrices, particles in typed arrays, and points and
// triangles drawn with them, both on the canvas and into a texture that a second pass reads. It throws when a pixel is missing.
const SCENE = `
class Vector3{constructor(x=0,y=0,z=0){this.x=x;this.y=y;this.z=z}
 set(x,y,z){this.x=x;this.y=y;this.z=z;return this}copy(v){this.x=v.x;this.y=v.y;this.z=v.z;return this}clone(){return new Vector3(this.x,this.y,this.z)}
 add(v){this.x+=v.x;this.y+=v.y;this.z+=v.z;return this}sub(v){this.x-=v.x;this.y-=v.y;this.z-=v.z;return this}
 subVectors(a,b){this.x=a.x-b.x;this.y=a.y-b.y;this.z=a.z-b.z;return this}addScaledVector(v,s){this.x+=v.x*s;this.y+=v.y*s;this.z+=v.z*s;return this}
 multiplyScalar(s){this.x*=s;this.y*=s;this.z*=s;return this}divideScalar(s){return this.multiplyScalar(1/s)}lerp(v,t){this.x+=(v.x-this.x)*t;this.y+=(v.y-this.y)*t;this.z+=(v.z-this.z)*t;return this}
 dot(v){return this.x*v.x+this.y*v.y+this.z*v.z}lengthSq(){return this.x*this.x+this.y*this.y+this.z*this.z}length(){return Math.sqrt(this.lengthSq())}normalize(){return this.divideScalar(this.length()||1)}
 cross(v){return this.crossVectors(this,v)}crossVectors(a,b){const ax=a.x,ay=a.y,az=a.z,bx=b.x,by=b.y,bz=b.z;this.x=ay*bz-az*by;this.y=az*bx-ax*bz;this.z=ax*by-ay*bx;return this}
 distanceToSquared(v){const dx=this.x-v.x,dy=this.y-v.y,dz=this.z-v.z;return dx*dx+dy*dy+dz*dz}distanceTo(v){return Math.sqrt(this.distanceToSquared(v))}
 fromArray(a,i=0){this.x=a[i];this.y=a[i+1];this.z=a[i+2];return this}toArray(a,i=0){a[i]=this.x;a[i+1]=this.y;a[i+2]=this.z;return a}
 applyMatrix4(m){const x=this.x,y=this.y,z=this.z,e=m.elements,w=1/(e[3]*x+e[7]*y+e[11]*z+e[15]);this.x=(e[0]*x+e[4]*y+e[8]*z+e[12])*w;this.y=(e[1]*x+e[5]*y+e[9]*z+e[13])*w;this.z=(e[2]*x+e[6]*y+e[10]*z+e[14])*w;return this}}
class Matrix4{constructor(){this.elements=[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]}
 multiplyMatrices(a,b){const p=a.elements,q=b.elements,t=this.elements;for(let c=0;c<4;c++)for(let r=0;r<4;r++)t[c*4+r]=p[r]*q[c*4]+p[r+4]*q[c*4+1]+p[r+8]*q[c*4+2]+p[r+12]*q[c*4+3];return this}
 turn(a){const c=Math.cos(a),s=Math.sin(a);this.elements=[c,0,-s,0,0,1,0,0,s,0,c,0,0,0,0,1];return this}
 view(f,near,far){this.elements=[f,0,0,0,0,f,0,0,0,0,(far+near)/(near-far),-1,0,0,2*far*near/(near-far),0];return this}move(x,y,z){const e=this.elements;e[12]=x;e[13]=y;e[14]=z;return this}}
let seed=7;const random=()=>(seed=seed*16807%2147483647)/2147483647;
const N=6000,at=new Float32Array(N*3),speed=new Float32Array(N*3),tint=new Uint8Array(N*4),size=new Float32Array(N),order=new Uint16Array(N);
for(let i=0;i<N;i++){const v=new Vector3(random()-.5,random()-.5,random()-.5).normalize().multiplyScalar(1+random());v.toArray(at,i*3);speed[i*3]=random()*.01;speed[i*3+1]=-random()*.01;size[i]=2+random()*6;order[i]=i;for(let k=0;k<3;k++)tint[i*4+k]=100+random()*155;tint[i*4+3]=255}
const branches=Array.from({length:120},()=>new Vector3(random()*2-1,random()*2-1,random()*2-1)),p=new Vector3(),q=new Vector3(),n=new Vector3();
// The nearest of many, as for leaves on a tree.
function nearest(step){let sum=0;for(let i=0;i<N;i+=step){p.fromArray(at,i*3);let best=Infinity,who=0;for(let j=0;j<branches.length;j++){const d=p.distanceToSquared(branches[j]);if(d<best){best=d;who=j}}sum+=Math.sqrt(best);q.copy(branches[who]).sub(p).lerp(branches[(who+1)%branches.length],.1);q.toArray(speed,i*3);speed[i*3]*=.01;speed[i*3+1]*=.01;speed[i*3+2]*=.01}return sum}
function wave(t){for(let i=0,l=at.length;i<l;i+=3){at[i]+=speed[i];at[i+1]+=speed[i+1]+Math.sin(at[i]*3+t)*.002;at[i+2]+=speed[i+2];if(at[i]*at[i]+at[i+1]*at[i+1]>9){at[i]*=.5;at[i+1]*=.5}}}
// A grid with its normals.
const G=40,grid=new Float32Array(G*G*3),normals=new Float32Array(G*G*3),faces=new Uint16Array((G-1)*(G-1)*6);
for(let y=0,k=0;y<G-1;y++)for(let x=0;x<G-1;x++){const a=y*G+x;faces.set([a,a+1,a+G,a+1,a+G+1,a+G],k);k+=6}
function surface(t){for(let y=0;y<G;y++)for(let x=0;x<G;x++){const i=(y*G+x)*3;grid[i]=x/G*3-1.5;grid[i+1]=y/G*3-1.5;grid[i+2]=Math.sin(x*.3+t)*Math.cos(y*.3)*.3-.5}normals.fill(0);const a=new Vector3(),b=new Vector3(),c=new Vector3();
 for(let f=0;f<faces.length;f+=3){a.fromArray(grid,faces[f]*3);b.fromArray(grid,faces[f+1]*3);c.fromArray(grid,faces[f+2]*3);n.crossVectors(p.subVectors(b,a),q.subVectors(c,a));for(let k=0;k<3;k++){const i=faces[f+k]*3;normals[i]+=n.x;normals[i+1]+=n.y;normals[i+2]+=n.z}}
 for(let i=0;i<normals.length;i+=3)n.fromArray(normals,i).normalize().toArray(normals,i)}
const canvas=document.body.appendChild(document.createElement('canvas'));canvas.width=320;canvas.height=200;const gl=canvas.getContext('webgl2');if(!gl)throw Error('no WebGL');
function program(vs,fs){const o=gl.createProgram();for(const[kind,s]of[[gl.VERTEX_SHADER,vs],[gl.FRAGMENT_SHADER,fs]]){const h=gl.createShader(kind);gl.shaderSource(h,'#version 300 es\\nprecision highp float;'+s);gl.compileShader(h);if(!gl.getShaderParameter(h,gl.COMPILE_STATUS))throw Error(gl.getShaderInfoLog(h));gl.attachShader(o,h)}gl.linkProgram(o);if(!gl.getProgramParameter(o,gl.LINK_STATUS))throw Error(gl.getProgramInfoLog(o));return o}
const dots=program('uniform mat4 view;in vec3 at;in vec4 tint;in float size;out vec4 ink;void main(){vec4 p=view*vec4(at,1.);gl_Position=p;gl_PointSize=size/p.w*3.;ink=tint;}','in vec4 ink;out vec4 o;void main(){vec2 d=gl_PointCoord-.5;float a=smoothstep(.5,.2,length(d));if(a<.01)discard;o=vec4(ink.rgb*a,a);}');
const mesh=program('uniform mat4 view;in vec3 at;in vec3 normal;out vec3 n;out vec2 uv;void main(){gl_Position=view*vec4(at,1.);n=normal;uv=at.xy*.3+.5;}','uniform sampler2D skin;in vec3 n;in vec2 uv;out vec4 o;void main(){vec3 l=normalize(vec3(.4,.6,1.));float d=max(dot(normalize(n),l),0.);o=vec4(texture(skin,uv).rgb*(.3+.7*d)+pow(d,16.)*.3,1.);}');
const glow=program('out vec2 uv;void main(){uv=vec2(gl_VertexID&1,gl_VertexID>>1)*2.;gl_Position=vec4(uv*2.-1.,0.,1.);}','uniform sampler2D seen;uniform vec2 step_;in vec2 uv;out vec4 o;void main(){vec4 c=texture(seen,uv)*.4;for(int i=1;i<4;i++){float w=.3/float(i+1);c+=(texture(seen,uv+step_*float(i))+texture(seen,uv-step_*float(i)))*w;}o=vec4(c.rgb/(1.+c.rgb*.3),1.);}');
function attribute(o,name,data,n,type=gl.FLOAT,norm=false){const b=gl.createBuffer(),l=gl.getAttribLocation(o,name);gl.bindBuffer(gl.ARRAY_BUFFER,b);gl.bufferData(gl.ARRAY_BUFFER,data,gl.DYNAMIC_DRAW);gl.enableVertexAttribArray(l);gl.vertexAttribPointer(l,n,type,norm,0,0);return b}
const cloud=gl.createVertexArray();gl.bindVertexArray(cloud);const places=attribute(dots,'at',at,3);attribute(dots,'tint',tint,4,gl.UNSIGNED_BYTE,true);attribute(dots,'size',size,1);
const sheet=gl.createVertexArray();gl.bindVertexArray(sheet);const heights=attribute(mesh,'at',grid,3),sides=attribute(mesh,'normal',normals,3);gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER,gl.createBuffer());gl.bufferData(gl.ELEMENT_ARRAY_BUFFER,faces,gl.STATIC_DRAW);const none=gl.createVertexArray();
function texture(w,h,pixels){const t=gl.createTexture();gl.bindTexture(gl.TEXTURE_2D,t);gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA8,w,h,0,gl.RGBA,gl.UNSIGNED_BYTE,pixels);for(const k of[gl.TEXTURE_MIN_FILTER,gl.TEXTURE_MAG_FILTER])gl.texParameteri(gl.TEXTURE_2D,k,gl.LINEAR);for(const k of[gl.TEXTURE_WRAP_S,gl.TEXTURE_WRAP_T])gl.texParameteri(gl.TEXTURE_2D,k,gl.CLAMP_TO_EDGE);return t}
const pixels=new Uint8Array(64*64*4);for(let i=0;i<pixels.length;i+=4){pixels[i]=i>>4;pixels[i+1]=120;pixels[i+2]=(i>>8)&255;pixels[i+3]=255}const skin=texture(64,64,pixels),seen=texture(320,200,null);
const frame=gl.createFramebuffer();gl.bindFramebuffer(gl.FRAMEBUFFER,frame);gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,seen,0);const depth=gl.createRenderbuffer();gl.bindRenderbuffer(gl.RENDERBUFFER,depth);gl.renderbufferStorage(gl.RENDERBUFFER,gl.DEPTH_COMPONENT16,320,200);gl.framebufferRenderbuffer(gl.FRAMEBUFFER,gl.DEPTH_ATTACHMENT,gl.RENDERBUFFER,depth);
if(gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE)throw Error('incomplete frame');
const lens=new Matrix4().view(1.6,.1,20),turn=new Matrix4(),all=new Matrix4(),flat=new Float32Array(16);
function upload(b,data){gl.bindBuffer(gl.ARRAY_BUFFER,b);gl.bufferSubData(gl.ARRAY_BUFFER,0,data)}
function draw(t){turn.turn(t*.3).move(0,0,-4);all.multiplyMatrices(lens,turn);flat.set(all.elements);surface(t);wave(t);upload(places,at);upload(heights,grid);upload(sides,normals);
 for(const target of[frame,null]){gl.bindFramebuffer(gl.FRAMEBUFFER,target);gl.viewport(0,0,320,200);gl.clearColor(.02,.02,.05,1);gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
  gl.enable(gl.DEPTH_TEST);gl.disable(gl.BLEND);gl.useProgram(mesh);gl.uniformMatrix4fv(gl.getUniformLocation(mesh,'view'),false,flat);gl.bindTexture(gl.TEXTURE_2D,skin);gl.bindVertexArray(sheet);gl.drawElements(gl.TRIANGLES,faces.length,gl.UNSIGNED_SHORT,0);
  gl.enable(gl.BLEND);gl.blendFunc(gl.ONE,gl.ONE_MINUS_SRC_ALPHA);gl.useProgram(dots);gl.uniformMatrix4fv(gl.getUniformLocation(dots,'view'),false,flat);gl.bindVertexArray(cloud);gl.drawArrays(gl.POINTS,0,N)}
 gl.disable(gl.DEPTH_TEST);gl.blendFunc(gl.ONE,gl.ONE);gl.useProgram(glow);gl.uniform2f(gl.getUniformLocation(glow,'step_'),1/320,1/200);gl.bindTexture(gl.TEXTURE_2D,seen);gl.bindVertexArray(none);gl.drawArrays(gl.TRIANGLES,0,3)}
if(!(nearest(4)>0))throw Error('no distances');
let drawn=0;while(drawn<4)draw(drawn++*.2);const c=new Uint8Array(4);gl.readPixels(160,100,1,1,gl.RGBA,gl.UNSIGNED_BYTE,c);const error=gl.getError();if(error||c[0]+c[1]+c[2]<40)throw Error('nothing drawn: '+error+' '+c);document.title='drawn';
(function next(){draw(drawn++*.2);if(drawn<8)requestAnimationFrame(next)})();`;

const files = new Map([['/app.css', ['text/css', sheet(3000)]], ['/app.js', ['text/javascript', APP]]]);
for (const lib of ['react', 'react-dom', 'vue', 'jquery', 'lodash']) files.set(`/${lib}.js`, ['text/javascript', read(`fixtures/${lib}.js`)]);
const page = (scripts, extra = '') => ['text/html; charset=utf-8', `<!doctype html><meta charset=utf-8><title>Training</title><link rel=stylesheet href=/app.css><body class="u-3 nav-15"><div id=root></div>${scripts.map((s) => `<script src="${s}"></script>`).join('')}${extra}`];
for (const lib of ['react', 'vue', 'jquery', 'lodash']) {
  files.set(`/mount-${lib}.js`, ['text/javascript', LIST + read(`render/${lib}.js`)]);
  files.set(`/${lib}.html`, page([`/${lib}.js`, ...(lib === 'react' ? ['/react-dom.js'] : []), `/mount-${lib}.js`, '/app.js']));
}
files.set('/rows.html', ['text/html; charset=utf-8', fs.readFileSync(path.join(REPO, 'tests/bench/rows.html'), 'utf8')]);
const octane = 'function BenchmarkSuite(){}function Benchmark(){}function alert(m){throw Error(m)}\n';
files.set('/kernels.html', page([], fs.readdirSync(path.join(JS, 'kernels')).map((f) => `<script>(0,eval)(${JSON.stringify(read('kernels/' + f)).replaceAll('</', '<\\/')})</script>`).join('')
  + `<script>${octane}${read('fixtures/richards.js')};runRichards()</script><script>${octane}${read('fixtures/deltablue.js')};deltaBlue()</script>`));
files.set('/scene.js', ['text/javascript', SCENE]);
files.set('/scene.html', page([], '<script src=/scene.js></script>'));
const own = http.createServer((q, r) => { const f = files.get(q.url); r.writeHead(f ? 200 : 404, { 'content-type': f ? f[0] : 'text/plain' }); r.end(f ? f[1] : ''); });
await new Promise((ok) => own.listen(0, '127.0.0.1', ok));

const site = await serve(), base = `http://127.0.0.1:${own.address().port}`, work = [];
for (const name of ['react', 'vue', 'jquery', 'lodash']) for (let i = 0; i < 4; i++) work.push([`${base}/${name}.html`, '--width', String([390, 768, 1280, 1920][i])]);
work.push([`${base}/rows.html`], [`${base}/kernels.html`]);
for (const p of generate().pages.filter((_, i) => i % 3 === 0)) work.push([site.url(p), '--width', String(p.width), '--height', String(p.height)]);
work.push([`${base}/scene.html`], [`${base}/scene.html`, '--width', '800']);
let next = 0, failed = 0;
if (browser) {
  // The window: pages shown, scrolled and resized by its bars, tabs, Spaces, the Command Bar, Settings and DevTools.
  const at = (x) => `${base}/${x}.html`, wait = (ms) => ['wait', String(ms)], stream = ['stream', '120', '1500', '-12', 'stream', '120', '700', '20'];
  const runs = [
    [at('vue'), ...wait(1500), ...stream, 'move', '300', '300', 'click', '300', '300', 'newtab', at('react'), ...wait(1200), ...stream, 'tab', '1', ...wait(300), 'tab', '2', ...wait(300), 'pace', 'sidebar', 'sidebar', '0', ...wait(300), 'closetab', '0', ...wait(300)],
    [at('rows'), ...wait(1500), ...stream, 'devtools', '0', ...wait(1200), 'dock', 'right', ...wait(300), 'devtools', '0', 'split', at('jquery'), ...wait(1200), ...stream],
    [at('scene'), ...wait(2000), 'newspace', at('lodash'), ...wait(1200), ...stream, 'space', '1', ...wait(500), 'settings', 'appearance', ...wait(500), 'tint', '40', 'blur', '20', 'settings', 'search', ...wait(300), 'settings', 'routing', ...wait(300)],
  ];
  for (const [i, [url, ...steps]] of runs.entries()) await new Promise((ok) => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'bloodscape-train-'));
    execFile(bin, ['--browser', browser, url, path.join(home, 'x.png'), ...steps], { timeout: 120000, env: { ...process.env, HOME: home, TMPDIR: home, BLOODSCAPE_TABS: 'none', BLOODSCAPE_SIDEBAR: '1' } }, (e, _, said) => {
      if (e || !/launch: first frame/.test(said)) { failed++; console.error('window', i, String(e?.message ?? said).slice(0, 600)); }
      fs.rmSync(home, { recursive: true, force: true }); ok();
    });
  });
  console.log(`${runs.length} windows, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}
await Promise.all(Array.from({ length: jobs }, async () => {
  while (next < work.length) {
    const [url, ...rest] = work[next++];
    await new Promise((ok) => execFile(bin, ['render', url, '--json', '--outputs', 'screenshot,markdown,html,text', '--timeout', '20000', ...rest], { maxBuffer: 256 << 20 }, (e, out) => {
      // A page of ours whose script threw didn't train anything. The corpus has pages that throw on purpose.
      const notes = e ? [e.message] : url.startsWith(base) ? JSON.parse(out).notes || [] : [];
      if (notes.length) { failed++; console.error(url, notes.join(' ').slice(0, 300)); }
      ok();
    }));
  }
}));
console.log(`${work.length} pages, ${failed} failed`);
process.exit(failed ? 1 : 0);
