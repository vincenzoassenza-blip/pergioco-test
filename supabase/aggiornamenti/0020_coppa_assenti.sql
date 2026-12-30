-- 0020_coppa_assenti.sql — v41.31.3
-- Coppa Antero, formato a tavoli: gestione degli assenti nei risultati.
-- Rappresentazione in coppa_tavoli.posizioni (jsonb): come prima {socio: posizione}, ma la posizione 0 significa «Assente».
-- I risultati già salvati (posizioni 1–4) restano validi e danno gli stessi punti di prima.
-- Regole: l'assente prende 0 punti e non conta come primo posto; i presenti hanno posizioni coerenti da 1 al numero dei presenti
-- e prendono i punti della tabella della dimensione originale del tavolo (4: 3/2/1/0, 3: 3/1,5/0), pari merito divisi come prima;
-- un solo presente: 1° e 3 punti, senza partita; tutti assenti = «Tavolo non giocato» (0 a tutti, nessun primo posto), solo lo staff.
-- La partita collegata si crea solo con almeno 2 presenti e contiene solo i presenti.
-- Numerazione: 0020 perché 0007–0019 sono già usati dal modulo Quiz sul database di test. Lo script di aggiornamento
-- applica gli aggiornamenti mancanti anche se nel registro c'è un buco temporaneo (vedi scripts/aggiorna-associazione.py).
-- Generico, nessun dato dell'associazione. Idempotente. Tutto dentro la transazione dello script di aggiornamento.

-- ---- risultato di un tavolo ----
CREATE OR REPLACE FUNCTION public.coppa_risultato_t(p_tavolo uuid, p_pos jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare t coppa_tavoli; c coppe; st boolean:=public.is_staff(); me text:=public.cp_me(); pid text; pj jsonb; m text; q int; s int; np int; pres text[];
begin
  perform public.require_privacy_ok();
 if auth.uid() is null then raise exception 'Accedi'; end if;
 select * into t from coppa_tavoli where id=p_tavolo for update; if not found then raise exception 'Tavolo inesistente'; end if;
 select * into c from coppe where id=t.coppa_id for update;
 if c.stato<>'in_corso' or t.turno<>c.turno then raise exception 'Il turno è chiuso'; end if;
 s:=cardinality(t.membri); if s<2 then raise exception 'Turno di riposo'; end if;
 if c.formato='1v1' then raise exception 'Questa Coppa è 1 contro 1'; end if;
 if not st and (me is null or not me=any(t.membri)) then raise exception 'Solo i giocatori del tavolo o lo staff'; end if;
 if t.posizioni is not null and not st then raise exception 'Risultato già inserito: per correggerlo chiedi allo staff'; end if;
 if p_pos is null or jsonb_typeof(p_pos)<>'object' or octet_length(p_pos::text)>600 then raise exception 'Posizioni non valide'; end if;
 if (select count(*) from jsonb_object_keys(p_pos))<>s or exists(select 1 from jsonb_object_keys(p_pos) k where not k=any(t.membri)) then raise exception 'Servono le posizioni di tutti e soli i giocatori del tavolo'; end if;
 foreach m in array t.membri loop
  if jsonb_typeof(p_pos->m)<>'number' or (p_pos->>m)!~'^[0-4]$' then raise exception 'Posizione non valida'; end if;
 end loop;
 pres:=array(select x from unnest(t.membri) x where (p_pos->>x)::int>0);
 np:=coalesce(cardinality(pres),0);
 foreach m in array coalesce(pres,'{}') loop
  q:=(p_pos->>m)::int; if q>np then raise exception 'Posizione oltre il numero di giocatori presenti'; end if;
  if q<>1+(select count(*) from unnest(pres) o where (p_pos->>o)::int<q) then raise exception 'Posizioni incoerenti (pari merito: es. 1,1,3)'; end if;
 end loop;
 if np=0 and not st then raise exception 'Solo lo staff può segnare un tavolo non giocato (tutti assenti)'; end if;
 pid:=coalesce(t.play_id,'cpt'||substr(md5(t.id::text),1,10));
 if np>=2 then
  pj:=(select jsonb_agg(jsonb_build_object('memberId',x,'winner',(p_pos->>x)::int=1,'score',null) order by (p_pos->>x)::int,x) from unnest(pres) x);
  if exists(select 1 from plays where id=pid) then update plays set players=pj,updated_at=now() where id=pid;
  else insert into plays(id,game_id,date,coop,players,note) values(pid,t.game_id,(now() at time zone 'Europe/Rome')::date,false,pj,
    public.mod_nome('coppa','Coppa Antero')||' '||public.cp_roman(c.edizione)||' · turno '||t.turno); end if;
 else
  -- meno di 2 presenti: nessuna partita (se una correzione porta i presenti sotto 2, si toglie quella creata dalla Coppa)
  if t.play_id is not null then delete from plays where id=t.play_id; end if;
  pid:=null;
 end if;
 update coppa_tavoli set posizioni=p_pos,play_id=pid,inserito_da=auth.uid(),aggiornato_at=now() where id=t.id; end $function$;

revoke all on function public.coppa_risultato_t(uuid, jsonb) from public, anon;
grant execute on function public.coppa_risultato_t(uuid, jsonb) to authenticated, service_role;

-- ---- righe per giocatore: gli assenti (posizione 0) non compaiono ----
CREATE OR REPLACE FUNCTION public.cp_righe(p uuid)
 RETURNS TABLE(tid uuid, turno integer, m text, s integer, q integer, k integer, pt numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 with r as (select t.id,t.turno,x m,cardinality(t.membri) s,case when cardinality(t.membri)=1 then 1 else (t.posizioni->>x)::int end q,t.posizioni
            from coppa_tavoli t cross join lateral unnest(t.membri) x where t.coppa_id=p and (cardinality(t.membri)=1 or t.posizioni is not null))
 select r.id,r.turno,r.m,r.s,r.q,(select count(*) from r r2 where r2.id=r.id and r2.q=r.q)::int,null::numeric from r where r.s=1 or r.q>0 $function$;

-- ---- classifica a tavoli: ranking e forza avversari solo fra i presenti; un solo presente non muove il ranking ----
CREATE OR REPLACE FUNCTION public.cp_stand_t(p uuid)
 RETURNS TABLE(member_id text, punti numeric, primi integer, tavoli integer, elo integer, buch numeric, xp integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare t record; a record; b record; e jsonb:='{}'; d jsonb; ea float8; eb float8; sa float8; kk float8;
begin
 for t in select r0.tid,count(*)::int n from public.cp_righe(p) r0 where r0.s>=2 group by r0.tid,r0.turno having count(*)>=2 order by r0.turno,r0.tid loop
  d:='{}'; kk:=32.0/(t.n-1);
  for a in select * from public.cp_righe(p) where tid=t.tid loop
   for b in select * from public.cp_righe(p) where tid=t.tid and m<>a.m loop
    ea:=coalesce((e->>a.m)::float8,1000); eb:=coalesce((e->>b.m)::float8,1000);
    sa:=case when a.q<b.q then 1 when a.q=b.q then .5 else 0 end;
    d:=d||jsonb_build_object(a.m,coalesce((d->>a.m)::float8,0)+kk*(sa-1/(1+power(10,(eb-ea)/400))));
   end loop; end loop;
  for a in select key k,value::float8 v from jsonb_each_text(d) loop e:=e||jsonb_build_object(a.k,coalesce((e->>a.k)::float8,1000)+a.v); end loop;
 end loop;
 return query
 with s as (select i.member_id mm from coppa_iscritti i where i.coppa_id=p),
 r as (select x.*,public.cp_pt(x.s,x.q,x.k) pp from public.cp_righe(p) x),
 v as (select s.mm,coalesce(sum(r.pp),0) pu,(count(r.tid) filter(where r.s>=2 and r.q=1))::int pr,(count(r.tid) filter(where r.s>=2))::int tv from s left join r on r.m=s.mm group by s.mm),
 bu as (select s.mm,coalesce(sum(v2.pu),0) bb from s left join r on r.m=s.mm and r.s>=2 left join r o on o.tid=r.tid and o.m<>s.mm left join v v2 on v2.mm=o.m group by s.mm)
 select v.mm,v.pu,v.pr,v.tv,round(coalesce((e->>v.mm)::numeric,1000))::int,bu.bb,coalesce(x.xp,0)::int
 from v join bu on bu.mm=v.mm left join public.member_xp_base() x on x.member_id=v.mm;
end $function$;

-- ---- elenco Coppe (badge lato app): anche i membri del tavolo e i turni di riposo, per sapere chi ha davvero giocato ----
CREATE OR REPLACE FUNCTION public.coppa_lista()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 select case when auth.uid() is null then null else jsonb_build_object(
  'coppe',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'edizione',c.edizione,'stato',c.stato,'turni',c.turni,'turno',c.turno,'formato',c.formato,'campione',c.campione,'concluso_at',c.concluso_at,
     'data_inizio',c.data_inizio,'data_fine',c.data_fine,'iscritti',(select count(*) from coppa_iscritti i where i.coppa_id=c.id)) order by c.edizione desc) from coppe c where c.stato<>'bozza' or public.is_staff()),'[]'),
  'finali',coalesce((select jsonb_agg(jsonb_build_object('c',f.coppa_id,'m',f.member_id,'pos',f.pos,'v',f.vinte,'p',f.perse,'r',f.ranking,'b',f.buchholz,'pt',f.punti)) from coppa_finale f),'[]'),
  'incontri',coalesce((select jsonb_agg(jsonb_build_object('c',i.coppa_id,'t',i.turno,'a',i.a,'b',i.b,'w',i.vincitore)) from coppa_incontri i join coppe c on c.id=i.coppa_id and c.stato='concluso'),'[]'),
  'tavoli',coalesce((select jsonb_agg(jsonb_build_object('c',t.coppa_id,'t',t.turno,'pos',t.posizioni,'membri',to_jsonb(t.membri))) from coppa_tavoli t join coppe c on c.id=t.coppa_id and c.stato='concluso'),'[]'),
  'me',public.cp_me(),'staff',public.is_staff()) end $function$;

-- ---- stato aggiornamenti: numero di aggiornamenti applicati (uguale all'ultimo numero se non ci sono buchi) ----
create or replace function public.aggiornamenti_stato() returns jsonb
 language plpgsql stable security definer set search_path = public as $function$
begin
  if not public.is_staff() then raise exception 'Solo admin o moderatori'; end if;
  return jsonb_build_object('ultimo', coalesce((select count(*) from public.aggiornamenti_applicati), 0),
                            'massimo', coalesce((select max(numero) from public.aggiornamenti_applicati), 0));
end $function$;
revoke all on function public.aggiornamenti_stato() from public, anon;
grant execute on function public.aggiornamenti_stato() to authenticated, service_role;

-- ---- EXP e badge della Coppa: l'assente non è «Imbattibile», nessuno è «Ammazzagiganti» per aver battuto un assente,
-- chi non ha giocato nemmeno un turno (e non ha mai riposato) non prende EXP né badge di partecipazione ----
CREATE OR REPLACE FUNCTION public.member_xp_cp()
 RETURNS TABLE(member_id text, xp integer, level integer, dettaglio jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
with b as (select * from public.member_xp_base()),
f as (select f.member_id mid,f.pos,c.turni,
   (select count(*) from coppa_incontri i where i.coppa_id=f.coppa_id and i.b is not null and f.member_id in (i.a,i.b) and i.vincitore<>f.member_id)
   +(select count(*) from coppa_tavoli t where t.coppa_id=f.coppa_id and cardinality(t.membri)>=2 and f.member_id=any(t.membri) and (t.posizioni->>f.member_id)::int>1) perse,
   exists(select 1 from coppa_tavoli t where t.coppa_id=f.coppa_id and cardinality(t.membri)>=2 and f.member_id=any(t.membri) and (t.posizioni->>f.member_id)::int=0) assente,
   (exists(select 1 from coppa_tavoli t where t.coppa_id=f.coppa_id and f.member_id=any(t.membri) and (cardinality(t.membri)=1 or (t.posizioni is not null and coalesce((t.posizioni->>f.member_id)::int,0)>0)))
    or exists(select 1 from coppa_incontri i where i.coppa_id=f.coppa_id and f.member_id in (i.a,i.b))) giocato,
   exists(select 1 from coppa_incontri i where i.coppa_id=f.coppa_id and i.turno=1 and i.b is not null and f.member_id in (i.a,i.b) and i.vincitore<>f.member_id)
   or exists(select 1 from coppa_tavoli t where t.coppa_id=f.coppa_id and t.turno=1 and cardinality(t.membri)>=2 and f.member_id=any(t.membri) and (t.posizioni->>f.member_id)::int>1) r1,
   exists(select 1 from coppa_incontri i join coppa_finale w on w.coppa_id=i.coppa_id and w.pos=1 where i.coppa_id=f.coppa_id and i.b is not null
          and i.vincitore=f.member_id and w.member_id in (i.a,i.b) and w.member_id<>f.member_id)
   or exists(select 1 from coppa_tavoli t join coppa_finale w on w.coppa_id=t.coppa_id and w.pos=1 where t.coppa_id=f.coppa_id and cardinality(t.membri)>=2
          and f.member_id=any(t.membri) and w.member_id=any(t.membri) and w.member_id<>f.member_id and (t.posizioni->>f.member_id)::int>=1 and (t.posizioni->>w.member_id)::int>=1 and (t.posizioni->>f.member_id)::int<(t.posizioni->>w.member_id)::int) giant
  from coppa_finale f join coppe c on c.id=f.coppa_id and c.stato='concluso'),
k as (select mid,count(*)::int n,(count(*) filter(where pos=1))::int camp,
   (1+bool_or(pos<=3)::int+bool_or(pos=1)::int+bool_or(perse=0 and not assente and turni>=3)::int+bool_or(giant)::int+bool_or(r1 and pos<=3)::int+(count(*)>=3)::int) bad
  from f where giocato group by mid),
x as (select b.*,k.mid,k.n,k.camp,k.bad,(b.xp+coalesce(50*k.n+150*k.camp+100*k.bad,0))::int tot from b left join k on k.mid=b.member_id)
select member_id,tot,case when mid is null then level else public.level_for_xp(tot) end,
 case when mid is null then dettaglio else dettaglio||jsonb_build_object('coppa',jsonb_build_array(n,50*n),'coppa_campione',jsonb_build_array(camp,150*camp),
   'badge',jsonb_build_array((dettaglio->'badge'->>0)::int+bad,(dettaglio->'badge'->>1)::int+100*bad)) end
from x $function$;
