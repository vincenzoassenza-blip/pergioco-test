// node tests/v41.31.4-coppa-tavoli.test.js — v41.31.4: Coppa Antero tavoli (0021), classifica Assente/Non giocato, nowrap cpass, permessi non-staff.
const {APP_VERSION,swCache,hasAsset,read}=require('./appver');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.log('FAIL',m)};

// 1. Versione, cache e DB_AGG_ATTESO
chk(/^41\.(3[1-9]|[4-9]\d)/.test(APP_VERSION)&&APP_VERSION!=='41.31.3','APP_VERSION >= 41.31.4 ('+APP_VERSION+')');
chk(swCache(),'cache del service worker allineata');
chk(hasAsset('coppa.js')&&hasAsset('styles.css')&&hasAsset('avviso-db.js'),'asset con ?v= in index.html e sw.js');
chk(+(read('avviso-db.js').match(/DB_AGG_ATTESO=(\d+)/)||[])[1]>=8,'DB_AGG_ATTESO >= 8');

// 2. Classifica: distinzione tra Assente (tavolo giocato) e Non giocato (tavolo non giocato)
const C=read('coppa.js');
chk(C.includes('pres(t,t.posizioni).length===0')&&C.includes('pres(t,t.posizioni).length>0'),'classifica: separa tavoli non giocati (ng) da assenze (na)');
chk(C.includes('Assente · ${na}')&&C.includes('Non giocato · ${ng}'),'classifica: mostra etichette distinte per Assente e Non giocato');

// 3. Tabellone: «Assente · 0 pt» non va a capo male a 390px
const CSS=read('styles.css');
chk(CSS.includes('.cpass .muted{white-space:nowrap}'),'styles.css: .cpass .muted ha white-space:nowrap');

// 4. Permesso non-staff su «Tavolo non giocato» (UI + SQL)
const iNg=C.indexOf('data-ng="');
chk(iNg>0&&/\$\{st\?/.test(C.slice(iNg-80,iNg)),'UI: bottone «Tavolo non giocato» nascosto ai non-staff');
chk(C.includes("Object.values(pos).every(x=>x===0)&&!st){toast('Solo lo staff"),'UI: blocco invio tutti-assenti per non-staff');
const M20=read('supabase/aggiornamenti/0020_coppa_assenti.sql');
chk(M20.includes("if np=0 and not st then raise exception 'Solo lo staff può segnare un tavolo non giocato"),'SQL 0020: rifiuta tavolo non giocato ai non-staff');

// 5. Migrazione 0021: algoritmo tavoli, riserva turni futuri, sicurezza
const M21=read('supabase/aggiornamenti/0021_coppa_tavoli.sql');
chk(M21.includes('CREATE OR REPLACE FUNCTION public.cp_bt_t('),'0021 definisce helper cp_bt_t');
chk(M21.includes('CREATE OR REPLACE FUNCTION public.cp_genera_t('),'0021 aggiorna cp_genera_t');
chk(M21.includes('clock_timestamp() > deadline')||M21.includes('clock_timestamp() > p_deadline'),'0021 ha limite di tempo compatibile con timeout');
chk(M21.includes('aggiungi almeno un gioco al pool'),'0021: errore chiaro allo staff con azione da fare');
chk(M21.includes('untouched_mask')&&M21.includes('m = 2'),'0021: riserva giochi intatti per tavoli da 2');
chk(M21.includes('found_aug'),'0021: cammini aumentanti per minimizzare copie contemporanee');
const defs=[...M21.matchAll(/CREATE OR REPLACE FUNCTION public\.(\w+)[\s\S]*?\$function\$/gi)];
chk(defs.length===2&&defs.every(d=>/SECURITY DEFINER/i.test(d[0])&&/SET search_path TO 'public'/i.test(d[0])),'0021: tutte le funzioni SECURITY DEFINER con search_path fisso');
chk(M21.includes('revoke all on function public.cp_bt_t(')&&M21.includes('from public, anon, authenticated, service_role;'),'cp_bt_t: revocata a public, anon, authenticated');
chk(M21.includes('revoke all on function public.cp_genera_t(uuid, integer) from public, anon, authenticated, service_role;'),'cp_genera_t: revocata a public, anon, authenticated');
chk(!/grant[^;]*\bto\b[^;]*\b(anon|public|authenticated)\b/i.test(M21),'0021: nessun grant a anon, public o authenticated (helper interni)');
chk(read('supabase/install/schema.sql').includes('supabase/aggiornamenti/0021_coppa_tavoli.sql'),'schema.sql aggiornato con 0021');
chk(!/\b(club|ludoteca)\b/i.test(C+M21),'nessuna parola vietata');

console.log('v41.31.4-coppa-tavoli: '+ok+'/'+n);
process.exit(ok===n?0:1);
