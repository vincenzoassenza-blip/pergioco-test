// node tests/v41.39.4-quiz-timer-centrato.test.js — Timer del Quiz: solo i secondi centrati nell'anello
const fs=require('fs'),path=require('path');
const {chromium}=require('playwright-core');
const {APP_VERSION,swCache}=require('./appver');
const read=p=>fs.readFileSync(path.join(__dirname,'..',p),'utf8');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.error('FAIL:',m)};
const ge=(a,b)=>{const pa=a.split('.').map(Number),pb=b.split('.').map(Number);for(let i=0;i<3;i++){if((pa[i]||0)!==(pb[i]||0))return (pa[i]||0)>(pb[i]||0)}return true};

(async()=>{
 chk(ge(APP_VERSION,'41.39.4'),'APP_VERSION >= 41.39.4');
 chk(swCache(),'cache del service worker allineata');
 for(const file of ['index.html','sw.js'])for(const f of ['quiz.css','quiz.js'])
   chk(ge((read(file).match(new RegExp(f.replace('.','\\.')+'\\?v=([0-9.]+)'))||[])[1]||'0','41.39.4'),file+': '+f+' aggiornato');
 const timer=(read('quiz.js').match(/const timerHtml=\(\)=>'([^']+)'/)||[])[1];
 chk(!!timer,'quiz.js: markup del timer presente');
 chk(!!timer&&!timer.includes('<small')&&!/tempo guida/i.test(timer),'quiz.js: nessuna scritta sotto i secondi');
 chk(!!timer&&/aria-label="[^"]+"/.test(timer),'quiz.js: etichetta accessibile del timer');
 chk(!/\.qz(?:\.[\w-]+)*[^\n{}]*\.qz-timer\s+small|\.qz-timer\s+small/.test(read('quiz.css')),'quiz.css: nessuno stile orfano della scritta');
 const css=['styles.css','copertina.css','quiz.css'].map(read).join('\n');
 const exe=['/usr/bin/google-chrome-stable','/usr/bin/google-chrome'].find(p=>fs.existsSync(p));
 const browser=await chromium.launch({executablePath:exe,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 try{
  const page=await browser.newPage();
  for(const [width,height,roles] of [[390,844,['phone','staff']],[360,640,['phone','staff']],[1280,720,['proj']],[1920,1080,['phone','proj','staff']]]){
   await page.setViewportSize({width,height});
   await page.setContent('<html><head><style>'+css+'</style></head><body></body></html>');
   const results=await page.evaluate(({roles,timer})=>{
    const out=[],ctx=document.createElement('canvas').getContext('2d');
    for(const role of roles){
     const variants=role==='phone'?['dhead','image','stima','center']:role==='proj'?['mid']:['center'];
     for(const variant of variants){
      let body='';
      if(variant==='dhead'||variant==='image'||variant==='stima'){
       body='<div class="qz-dhead">'+timer+'<div class="qz-dhead-t">Domanda 1/6</div></div>';
       if(variant!=='dhead')body+='<div class="qz-imgbox qz-img-grande qz-img-vert"></div>';
       if(variant==='stima')body+='<div class="qz-stima"></div>';
      }else body='<div class="qz-'+variant+'">'+timer+'</div>';
      document.body.innerHTML='<div class="qz qz-'+role+'"><div class="qz-body">'+body+'</div></div>';
      const t=document.querySelector('.qz-timer'),b=t.querySelector('b');
      const glyphs=e=>{
       const cs=getComputedStyle(e);ctx.font=cs.fontStyle+' '+cs.fontWeight+' '+cs.fontSize+' '+cs.fontFamily;
       const lines=[],node=e.firstChild,re=/\S+/g;let m;
       while((m=re.exec(node.textContent))){
        const rg=document.createRange();rg.setStart(node,m.index);rg.setEnd(node,m.index+m[0].length);
        const r=rg.getBoundingClientRect(),mt=ctx.measureText(m[0]);
        const base=r.top+mt.fontBoundingBoxAscent;
        const g={left:r.left-mt.actualBoundingBoxLeft,right:r.left+mt.actualBoundingBoxRight,top:base-mt.actualBoundingBoxAscent,bottom:base+mt.actualBoundingBoxDescent,line:r.top};
        const last=lines[lines.length-1];
        if(last&&Math.abs(last.line-g.line)<2){last.right=g.right;last.top=Math.min(last.top,g.top);last.bottom=Math.max(last.bottom,g.bottom);}
        else lines.push(g);
       }
       return lines;
      };
      for(const value of [0,5,57,88,120]){
       b.textContent=String(value);
       const a=t.getBoundingClientRect(),cx=a.left+a.width/2,cy=a.top+a.height/2;
       const all=[...glyphs(b)];
       const dx=Math.max(...all.map(g=>Math.abs((g.left+g.right)/2-cx)));
       const dy=Math.abs((Math.min(...all.map(g=>g.top))+Math.max(...all.map(g=>g.bottom)))/2-cy);
       // controlla ogni carattere rispetto all'interno dell'anello (il cui spessore è il 10%)
       const radius=a.width*.4;
       let farthest=0;
       for(const e of [b]){
        const cs=getComputedStyle(e);ctx.font=cs.fontStyle+' '+cs.fontWeight+' '+cs.fontSize+' '+cs.fontFamily;
        const node=e.firstChild;
        for(let i=0;i<node.textContent.length;i++){
         const ch=node.textContent[i];if(ch===' ')continue;
         const rg=document.createRange();rg.setStart(node,i);rg.setEnd(node,i+1);
         const r=rg.getBoundingClientRect(),mt=ctx.measureText(ch);
         const base=r.top+mt.fontBoundingBoxAscent;
         for(const x of [r.left-mt.actualBoundingBoxLeft,r.left+mt.actualBoundingBoxRight])
          for(const y of [base-mt.actualBoundingBoxAscent,base+mt.actualBoundingBoxDescent])
           farthest=Math.max(farthest,Math.hypot(x-cx,y-cy)-radius);
        }
       }
       const inside=farthest<=1;
       out.push({name:role+'/'+variant+'/'+value,dx:+dx.toFixed(2),dy:+dy.toFixed(2),inside,size:+(parseFloat(getComputedStyle(b).fontSize)/a.width).toFixed(3),circle:Math.abs(a.width-a.height)<=1});
      }
     }
    }
    return out;
   },{roles,timer});
   for(const r of results)chk(r.dx<=2&&r.dy<=2&&r.inside&&r.size>=.4&&r.circle,width+'×'+height+' '+JSON.stringify(r));
  }
 }finally{await browser.close();}
 console.log(ok+'/'+n+' v41.39.4-quiz-timer-centrato');
 if(ok!==n)process.exit(1);
})().catch(e=>{console.error(e);process.exit(1)});
