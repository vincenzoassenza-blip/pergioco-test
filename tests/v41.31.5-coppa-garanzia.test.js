// node tests/v41.31.5-coppa-garanzia.test.js — v41.31.5: 0022 garanzia costruttiva turni futuri (lookahead + ripiego).
const {APP_VERSION,swCache,hasAsset,read}=require('./appver');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.log('FAIL',m)};

chk(/^41\.(3[1-9]|[4-9]\d)/.test(APP_VERSION)&&APP_VERSION!=='41.31.4','APP_VERSION >= 41.31.5 ('+APP_VERSION+')');
chk(swCache(),'cache del service worker allineata');
chk(hasAsset('coppa.js')&&hasAsset('avviso-db.js'),'coppa.js e avviso-db.js con ?v= in index.html e sw.js');
chk(+(read('avviso-db.js').match(/DB_AGG_ATTESO=(\d+)/)||[])[1]>=9,'DB_AGG_ATTESO >= 9');

const M22=read('supabase/aggiornamenti/0022_coppa_tavoli_garanzia.sql');
chk(M22.includes('CREATE OR REPLACE FUNCTION public.cp_futuro_ok('),'0022 definisce helper cp_futuro_ok');
chk(M22.includes('CREATE OR REPLACE FUNCTION public.cp_bt_t('),'0022 aggiorna helper cp_bt_t (controllo p_old incondizionato)');
chk(M22.includes('CREATE OR REPLACE FUNCTION public.cp_genera_t('),'0022 aggiorna cp_genera_t con garanzia futura');
chk(M22.includes('public.cp_futuro_ok('),'cp_genera_t verifica concretamente i turni futuri');
chk(M22.includes('clock_timestamp() > look_dead')||M22.includes('clock_timestamp() > p_deadline'),'0022 rispetta limite di tempo');
const defs=[...M22.matchAll(/CREATE OR REPLACE FUNCTION public\.(\w+)[\s\S]*?\$function\$/gi)];
chk(defs.length===3&&defs.every(d=>/SECURITY DEFINER/i.test(d[0])&&/SET search_path TO 'public'/i.test(d[0])),'0022: tutte le 3 funzioni SECURITY DEFINER con search_path fisso');
chk(!/grant[^;]*to[^;]*(anon|public|authenticated)/i.test(M22),'0022: nessun grant a anon, public o authenticated');
chk(M22.includes('revoke all on function public.cp_futuro_ok('),'cp_futuro_ok revocata a public, anon, authenticated');
chk(read('supabase/install/schema.sql').includes('supabase/aggiornamenti/0022_coppa_tavoli_garanzia.sql'),'schema.sql aggiornato con 0022');
chk(!/(club|ludoteca)/i.test(M22),'nessuna parola vietata');
console.log('v41.31.5-coppa-garanzia: '+ok+'/'+n);
process.exit(ok===n?0:1);
