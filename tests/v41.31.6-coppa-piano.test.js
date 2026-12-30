// node tests/v41.31.6-coppa-piano.test.js — v41.31.6: 0023 piano salvato garantito (0 blocchi) + RLS coppa_piani.
const {APP_VERSION,swCache,hasAsset,read}=require('./appver');
let ok=0,n=0;const chk=(c,m)=>{n++;if(c)ok++;else console.log('FAIL',m)};

chk(/^41\.(3[1-9]|[4-9]\d)/.test(APP_VERSION)&&APP_VERSION!=='41.31.5'&&APP_VERSION!=='41.39.8','APP_VERSION >= 41.31.6 / 41.39.9 ('+APP_VERSION+')');
chk(swCache(),'cache del service worker allineata');
chk(hasAsset('coppa.js')&&hasAsset('avviso-db.js'),'coppa.js e avviso-db.js con ?v= in index.html e sw.js');
chk(+(read('avviso-db.js').match(/DB_AGG_ATTESO=(\d+)/)||[])[1]>=10,'DB_AGG_ATTESO >= 10');

const M23=read('supabase/aggiornamenti/0023_coppa_piano_garanzia.sql');
chk(M23.includes('CREATE TABLE IF NOT EXISTS public.coppa_piani'),'0023 crea tabella coppa_piani');
chk(M23.includes('REFERENCES public.coppe(id) ON DELETE CASCADE'),'coppa_piani ha ON DELETE CASCADE su coppe');
chk(M23.includes('ALTER TABLE public.coppa_piani ENABLE ROW LEVEL SECURITY'),'coppa_piani ha RLS attiva');
chk(M23.includes('REVOKE ALL ON TABLE public.coppa_piani FROM public, anon, authenticated'),'coppa_piani non leggibile da anon/authenticated');
chk(M23.includes('CREATE OR REPLACE FUNCTION public.cp_piano_base('),'0023 definisce cp_piano_base costruttivo');
chk(M23.includes('CREATE OR REPLACE FUNCTION public.cp_piano_cerca('),'0023 definisce cp_piano_cerca');
chk(M23.includes('CREATE OR REPLACE FUNCTION public.cp_genera_t('),'0023 aggiorna cp_genera_t con piano salvato');
chk(M23.includes('app.coppa_budget_ms'),'0023 supporta budget configurabile (incluso 0)');
const defs=[...M23.matchAll(/CREATE OR REPLACE FUNCTION public\.(\w+)[\s\S]*?\$function\$/gi)];
chk(defs.length===3&&defs.every(d=>/SECURITY DEFINER/i.test(d[0])&&/SET search_path TO 'public'/i.test(d[0])),'0023: tutte le 3 funzioni SECURITY DEFINER con search_path fisso');
chk(!/grant[^;]*\bto\b[^;]*\b(anon|public|authenticated)\b/i.test(M23),'0023: nessun grant a anon, public o authenticated');
chk(read('supabase/install/schema.sql').includes('supabase/aggiornamenti/0023_coppa_piano_garanzia.sql'),'schema.sql aggiornato con 0023');
chk(!/\b(club|ludoteca)\b/i.test(M23),'nessuna parola vietata');
console.log('v41.31.6-coppa-piano: '+ok+'/'+n);
process.exit(ok===n?0:1);
