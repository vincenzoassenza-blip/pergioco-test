// node tests/v41.31.3-coppa-assenti.test.js — v41.31.3: Coppa Antero a tavoli, gestione degli assenti (posizione 0 = Assente, 0 punti).
const vm=require('vm');
const {APP_VERSION,swCache,hasAsset,read}=require('./appver');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.log('FAIL',m)};

// 1. Versione e cache
chk(/^41\.(3[1-9]|[4-9]\d)/.test(APP_VERSION)&&APP_VERSION!=='41.31.2','APP_VERSION >= 41.31.3 ('+APP_VERSION+')');
chk(swCache(),'cache del service worker allineata');
chk(hasAsset('coppa.js'),'coppa.js con ?v= in index.html e sw.js');
chk(+(read('avviso-db.js').match(/DB_AGG_ATTESO=(\d+)/)||[])[1]===20,'DB_AGG_ATTESO = 20 (0001–0019 + 0020)');

const C=read('coppa.js');
// 2. Modulo risultato: voce «Assente», «Tavolo non giocato» solo staff
chk(C.includes('<option value="0"')&&C.includes('>Assente</option>'),'nel modulo c\'è la voce «Assente» (valore 0)');
chk(C.includes('aria-label="Posizione o assente"'),'etichetta accessibile del selettore');
const iNg=C.indexOf('data-ng="');
chk(iNg>0&&/\$\{st\?/.test(C.slice(iNg-80,iNg))&&C.includes('>Tavolo non giocato</button>'),'bottone «Tavolo non giocato» mostrato solo allo staff');
chk(C.includes("if(!st||!confirm('Segnare questo tavolo come non giocato? Tutti prendono 0 punti.'))return;"),'click «Tavolo non giocato»: controllo staff + conferma');
chk(C.includes("Object.values(pos).every(x=>x===0)&&!st){toast('Solo lo staff può segnare un tavolo non giocato"),'tutti «Assente» dal modulo: solo lo staff');
chk(C.includes('pos[x]=0'),'«Tavolo non giocato» manda posizione 0 per tutti');

// 3. Etichette nel tabellone e in classifica
chk(C.includes('Assente · 0 pt'),'tabellone: «Assente · 0 pt»');
chk(C.includes('Tavolo non giocato: 0 punti per tutti')&&C.includes('<b>Non giocato</b>'),'tabellone: tavolo non giocato');
chk(C.includes("present\$\{np===1?'e':'i'\}"),'tabellone: numero dei presenti');
chk(C.includes('cpass')&&C.includes('Non giocato'),'classifica: note «Assente» / «Non giocato»');
chk(C.split('Chi è assente prende 0 punti.').length-1>=2,'classifica e regole: «Chi è assente prende 0 punti.»');
// 4. Frase nelle regole
chk(C.includes("esc(TXT.g('coppa_regole_tavoli'))+' Chi è assente prende 0 punti. '"),'regole dei tavoli: «Chi è assente prende 0 punti.»');

// 5. Punti e badge lato app (sandbox)
const ctx={console,BADGES:[],MOD:{on:()=>true},Badges:{list(){return[]},stats(){return{}}},XP:{load:async()=>{}},DB:{},window:{},PGICO:{m:e=>e,i:e=>e}};
ctx.window=ctx;vm.createContext(ctx);
const i0=C.indexOf(' pt(s,q,k){'),i1=C.indexOf('return z}};')+'return z}};'.length;vm.runInContext('var CP={'+C.slice(i0,i1)+';this.CP=CP;',ctx);
const CP=ctx.CP;
chk(CP.pt(4,1,1)===3&&CP.pt(4,2,1)===2&&CP.pt(4,3,1)===1&&CP.pt(4,4,1)===0,'punti tavolo da 4: 3/2/1/0');
chk(CP.pt(3,1,1)===3&&CP.pt(3,2,1)===1.5&&CP.pt(3,3,1)===0,'punti tavolo da 3: 3/1,5/0');
chk(C.includes('CP.pt(m.length,+P[x]'),'punti mostrati sulla dimensione originale del tavolo');
chk(C.includes('pr=done?pres(t,P):m')&&C.includes('const ass=x=>+x===0'),'gli assenti non contano fra i presenti (pari merito)');
const A='ca';
const base=(tavoli,finali)=>({coppe:[{id:A,stato:'concluso',formato:'tavoli',turni:3}],tavoli,finali});
CP.d=base([
 {c:A,t:1,membri:['m1','m3','m4'],pos:{m1:1,m3:2,m4:3}},
 {c:A,t:2,membri:['m1','m3','m4'],pos:{m1:0,m3:1,m4:2}},
 {c:A,t:3,membri:['m2','m3','m4'],pos:{m2:0,m3:1,m4:2}},
 {c:A,t:3,membri:['m1'],pos:null}],
 [{c:A,m:'m3',pos:1},{c:A,m:'m4',pos:2},{c:A,m:'m1',pos:3},{c:A,m:'m2',pos:4}]);
const b=id=>CP.bstats('m:'+id);
chk(b('m1').cpN===1&&b('m1').cpImb===false,'badge: chi è stato assente non è Imbattibile');
chk(b('m2').cpN===0,'badge: sempre assente e mai a riposo = non partecipante');
chk(b('m1').cpPod===true,'badge: podio invariato per chi ha giocato');
chk(b('m3').cpCamp===1&&b('m3').cpN===1,'badge: campione invariato');
CP.d=base([{c:A,t:1,membri:['m5','m3','m4'],pos:{m5:1,m3:0,m4:2}}],[{c:A,m:'m3',pos:1},{c:A,m:'m5',pos:2},{c:A,m:'m4',pos:3}]);
chk(b('m5').cpGiant===false,'badge: stare davanti a un campione assente non dà Ammazzagiganti');
CP.d=base([{c:A,t:1,membri:['m5','m3','m4'],pos:{m5:1,m3:2,m4:3}}],[{c:A,m:'m3',pos:1},{c:A,m:'m5',pos:2},{c:A,m:'m4',pos:3}]);
chk(b('m5').cpGiant===true,'badge: battere il campione presente dà Ammazzagiganti');
CP.d=base([{c:A,t:1,pos:{m6:1,m7:2}}],[{c:A,m:'m6',pos:1},{c:A,m:'m7',pos:2}]);
chk(b('m6').cpN===1&&b('m7').cpN===1,'badge: dati vecchi senza «membri» contati come prima');

// 6. Migrazione 0020
const M=read('supabase/aggiornamenti/0020_coppa_assenti.sql');
const fn=(M.match(/function public\.coppa_risultato_t[\s\S]*?\$function\$;/i)||[''])[0];
chk(/perform public\.require_privacy_ok\(\);/.test(fn),'coppa_risultato_t: require_privacy_ok()');
chk(/SECURITY DEFINER/.test(fn)&&/SET search_path TO 'public'/.test(fn),'coppa_risultato_t: SECURITY DEFINER con search_path fisso');
chk(fn.includes("if np=0 and not st then raise exception 'Solo lo staff può segnare un tavolo non giocato"),'server: tavolo non giocato solo staff');
chk(M.includes('revoke all on function public.coppa_risultato_t(uuid, jsonb) from public, anon;'),'coppa_risultato_t: revoke da public e anon');
chk(M.includes('grant execute on function public.coppa_risultato_t(uuid, jsonb) to authenticated, service_role;'),'coppa_risultato_t: grant solo authenticated e service_role');
chk(!/grant[^;]*\bto\b[^;]*\b(anon|public)\b/i.test(M),'nessun grant ad anon o public');
const defs=[...M.matchAll(/function public\.(\w+)[\s\S]*?\$function\$/gi)];
chk(defs.length>=5&&defs.every(d=>/security definer/i.test(d[0])&&/set search_path/i.test(d[0])),'tutte le funzioni SECURITY DEFINER con search_path fisso ('+defs.length+')');
chk(M.includes('r.s=1 or r.q>0'),'cp_righe: gli assenti (posizione 0) non compaiono');
chk(M.includes('where giocato')&&M.includes('not assente'),'EXP/badge server: giocato e assente considerati');
chk(/membri/.test((M.match(/function public\.coppa_lista[\s\S]*?\$function\$;/i)||[''])[0]),'coppa_lista: membri del tavolo per i badge');
chk(read('supabase/install/schema.sql').includes('supabase/aggiornamenti/0020_coppa_assenti.sql'),'schema di installazione contiene 0020');
chk(!/\b(club|ludoteca)\b/i.test(C+M),'nessuna parola vietata');
console.log('v41.31.3-coppa-assenti: '+ok+'/'+n);
process.exit(ok===n?0:1);
