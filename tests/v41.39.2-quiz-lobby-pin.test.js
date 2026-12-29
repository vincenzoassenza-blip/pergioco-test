// node tests/v41.39.2-quiz-lobby-pin.test.js — v41.39.2: lobby Regia (schede modalità) e immagine del Pin sul telefono
const fs=require('fs');
const read=p=>fs.readFileSync(p,'utf8');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.error('FAIL:',m)};

const br=read('brand.js'),ix=read('index.html'),sw=read('sw.js'),css=read('quiz.css'),q=read('quiz.js'),st=read('styles.css');
const mv=br.match(/APP_VERSION='([^']+)'/);const APP_VERSION=mv?mv[1]:'';
const ge=(a,b)=>{const pa=a.split('.').map(Number),pb=b.split('.').map(Number);for(let i=0;i<3;i++){if((pa[i]||0)!==(pb[i]||0))return (pa[i]||0)>(pb[i]||0)}return true};
chk(ge(APP_VERSION,'41.39.2'),'APP_VERSION >= 41.39.2 ('+APP_VERSION+')');
chk(/const C='pergioco-v/.test(sw)&&ge((sw.match(/const C='pergioco-v([^']+)'/)||[])[1]||'0','41.39.2'),'sw.js: cache >= 41.39.2');
for(const f of ['quiz.css','quiz.js','brand.js']){
 const a=(ix.match(new RegExp(f.replace('.','\\.')+'\\?v=([0-9.]+)'))||[])[1]||'0';
 const b=(sw.match(new RegExp(f.replace('.','\\.')+'\\?v=([0-9.]+)'))||[])[1]||'0';
 chk(ge(a,'41.39.2'),'index.html: '+f+'?v>=41.39.2 ('+a+')');
 chk(ge(b,'41.39.2'),'sw.js: '+f+'?v>=41.39.2 ('+b+')');
}

// causa: la regola globale input{width:100%} vale anche per i radio
chk(/^input,select,textarea\{[^}]*width:100%/m.test(st),'styles.css: regola globale input width 100% (premessa)');
const regola=(sel)=>{const i=css.indexOf(sel+'{');return i<0?'':css.slice(i,css.indexOf('}',i))};
for(const sel of ['.qz-mod-opt input[type=radio]','.qz-sqcalc label input[type=radio]','.qz-cop-op input[type=radio]']){
 const r=regola(sel);
 chk(/width:\d+px/.test(r)&&/flex:0 0 \d+px/.test(r),sel+': larghezza fissa del radio (non 100%)');
}
chk(/\.qz-mod-opt span\{[^}]*min-width:0/.test(css),'.qz-mod-opt span può restringersi dentro la scheda');
chk(q.includes('<label class="qz-mod-opt'),'quiz.js: schede modalità con radio, titolo e descrizione');

// Pin: immagine grande sul telefono, proporzioni mantenute, coordinate sempre relative al riquadro dell'immagine
chk(q.includes("grande:true")&&q.includes("qz-pin-grande"),'quiz.js: il Pin del telefono usa il riquadro grande');
chk(q.includes('function adattaPinGrande')&&q.includes('adattaPinGrande(V.el)'),'quiz.js: adattaPinGrande chiamata dopo il disegno del telefono');
chk(/Math\.min\(aw\/im\.naturalWidth,ah\/im\.naturalHeight\)/.test(q),'adattaPinGrande: scala uniforme (proporzioni mantenute)');
chk(/\.qz-phone \.qz-imgbox\.qz-pin-grande\{[^}]*flex:1 1 0/.test(css),'css: il riquadro del Pin prende lo spazio rimasto');
chk(q.includes("(ev.clientX-r.left)/r.width*100")&&q.includes("(ev.clientY-r.top)/r.height*100"),'pin: coordinate percentuali rispetto al riquadro immagine invariate');
chk(!/object-fit/.test(regola('.qz-phone .qz-imgbox.qz-pin-grande .qzpin img')),'pin: nessun object-fit che sfalserebbe le coordinate');

console.log(ok+'/'+n+' v41.39.2-quiz-lobby-pin');
if(ok!==n)process.exit(1);
