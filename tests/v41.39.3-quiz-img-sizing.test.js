// node tests/v41.39.3-quiz-img-sizing.test.js — v41.39.3: immagini delle domande (scelta, stima, ordinamento…) ingrandite sul telefono e sul computer senza spingere fuori il resto
const fs=require('fs');
const read=p=>fs.readFileSync(p,'utf8');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.error('FAIL:',m)};
const br=read('brand.js'),ix=read('index.html'),sw=read('sw.js'),css=read('quiz.css'),q=read('quiz.js');
const ge=(a,b)=>{const pa=a.split('.').map(Number),pb=b.split('.').map(Number);for(let i=0;i<3;i++){if((pa[i]||0)!==(pb[i]||0))return (pa[i]||0)>(pb[i]||0)}return true};
const APP_VERSION=(br.match(/APP_VERSION='([^']+)'/)||[])[1]||'';
chk(ge(APP_VERSION,'41.39.3'),'APP_VERSION >= 41.39.3 ('+APP_VERSION+')');
chk(ge((sw.match(/const C='pergioco-v([^']+)'/)||[])[1]||'0','41.39.3'),'sw.js: cache >= 41.39.3');
for(const f of ['quiz.css','quiz.js']){
 chk(ge((ix.match(new RegExp(f.replace('.','\\.')+'\\?v=([0-9.]+)'))||[])[1]||'0','41.39.3'),'index.html: '+f+'?v>=41.39.3');
 chk(ge((sw.match(new RegExp(f.replace('.','\\.')+'\\?v=([0-9.]+)'))||[])[1]||'0','41.39.3'),'sw.js: '+f+'?v>=41.39.3');
}
// telefono: l'immagine delle domande (non Pin) usa il riquadro grande e viene adattata da adattaPinGrande
chk(/await imgHtml\(d,true\)/.test(q),'quiz.js: domanda aperta sul telefono chiede l\'immagine grande');
chk(/qz-imgbox'\+\(grande\?' qz-img-grande':''\)/.test(q),'quiz.js: imgHtml aggiunge qz-img-grande solo se richiesto');
chk(/querySelectorAll\('\.qz-imgbox\.qz-pin-grande,\.qz-imgbox\.qz-img-grande'\)/.test(q),'quiz.js: adattaPinGrande gestisce anche qz-img-grande');
chk(/qzpin img, :scope > img/.test(q),'quiz.js: adattaPinGrande trova l\'immagine diretta del riquadro');
chk(/Math\.min\(aw\/im\.naturalWidth,ah\/im\.naturalHeight\)/.test(q),'proporzioni mantenute (scala uniforme)');
chk(/qz-img-vert/.test(q),'quiz.js: segna le immagini verticali (qz-img-vert)');
chk(/\.qz-phone \.qz-imgbox\.qz-img-grande\{[^}]*flex:1 1 0/.test(css),'css: il riquadro immagine prende lo spazio rimasto');
chk(/\.qz-phone \.qz-imgbox\.qz-img-grande>img\{[^}]*max-height:100%/.test(css),'css: l\'immagine non supera il riquadro');
chk(/\.qz-phone:has\(\.qz-img-grande\) \.qz-body\{[^}]*overflow:hidden/.test(css),'css: niente scroll quando c\'è l\'immagine grande');
chk(/@media \(max-height:700px\)/.test(css)&&/qz-img-grande\) > \.qz-opts .qz-opt\{min-height:58px/.test(css),'css: telefoni bassi con opzioni più compatte');
chk(/qz-img-grande\.qz-img-vert\):has\(> \.qz-stima\)\{display:grid/.test(css),'css: Stima con immagine verticale su telefono basso, immagine a sinistra');
chk(!/qz-img-grande\):has\(> \.qz-stima\)\{display:grid/.test(css),'css: Stima con immagine orizzontale resta in colonna');
// proiettore: Ordinamento con immagine, i 4 elementi restano visibili a 1280×720
chk(/\.qz-proj:has\(\.qz-ord\) \.qz-mid \.qz-imgbox img\{max-height:min\(34vh,330px\)\}/.test(css),'css: proiettore Ordinamento con immagine limitata');
chk(/@media \(max-height:800px\)\{\.qz-proj:has\(\.qz-ord\)/.test(css),'css: proiettore basso Ordinamento con immagine più bassa');
// il Pin non cambia
chk(/\.qz-phone \.qz-imgbox\.qz-pin-grande\{[^}]*flex:1 1 0/.test(css),'css: Pin grande invariato');
console.log(ok+'/'+n+' v41.39.3-quiz-img-sizing');
if(ok!==n)process.exit(1);
