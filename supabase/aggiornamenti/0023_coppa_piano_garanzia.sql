-- 0023_coppa_piano_garanzia.sql — v41.31.6
-- Coppa Antero, formato a tavoli: piano salvato garantito per induzione (0 blocchi).
-- 1. Tabella privata coppa_piani (RLS attiva, nessuna policy, nessun privilegio a anon/authenticated;
--    ON DELETE CASCADE da coppe) che conserva il completamento concreto di tutti i turni restanti.
-- 2. Al turno 1 costruisce subito un piano deterministico senza ricerca a tempo (1 gioco comune per turno
--    o coppia solo-3 + solo-4, partizioni distinte per ogni N 5..64, riposi distinti per N=5).
--    Se il pool non lo consente, l'avvio si ferma prima di iniziare indicando quanti e quali giochi mancano.
-- 3. A ogni turno prova una composizione più varia (preferendo giochi già usati a parità di copie per
--    conservare la riserva e non peggiorare mai le copie con più giochi), ma la accetta SOLO se trova
--    un nuovo piano concreto completo entro il tempo; altrimenti esegue il turno del piano salvato.
--    Il tempo scaduto riduce solo la varietà e non può mai bloccare.
-- Vincoli rigidi invariati. Helper interni non eseguibili da utenti. Idempotente.

CREATE TABLE IF NOT EXISTS public.coppa_piani (
  coppa_id uuid PRIMARY KEY REFERENCES public.coppe(id) ON DELETE CASCADE,
  piano jsonb NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.coppa_piani ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.coppa_piani FROM public, anon, authenticated;
GRANT ALL ON TABLE public.coppa_piani TO service_role;

-- Costruttore deterministico di partizioni distinte + piano base (senza ricerca a tempo)
CREATE OR REPLACE FUNCTION public.cp_piano_base(
  p_ord text[],
  p_t_start integer,
  p_turni integer,
  p_gids text[],
  p_size_ok bigint[],
  p_av bigint[],
  p_old_keys text[],
  p_used_byes text[],
  p_raise boolean DEFAULT true
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n int := coalesce(cardinality(p_ord), 0);
  ng int := coalesce(cardinality(p_gids), 0);
  rem int := p_turni - p_t_start + 1;
  n3 int; n4 int; m int;
  sz int[] := '{}';
  off int[] := '{}';
  k int := 1;
  i int; r int; ti int; g int; sh int; step int;
  gbit bigint;
  u_all bigint := 0;
  g34 int[] := '{}';
  g3o int[] := '{}';
  g4o int[] := '{}';
  c34 int; c3o int; c4o int;
  pairs int;
  miss int; miss3 int; miss4 int;
  u34_idx int := 1; u3o_idx int := 1; u4o_idx int := 1;
  seen text[] := coalesce(p_old_keys, '{}');
  ubyes text[] := coalesce(p_used_byes, '{}');
  plan jsonb := '{}'::jsonb;
  r_tabs jsonb;
  bye_m text;
  rem_m text[];
  arr_m text[];
  tkey text;
  perm int[];
  ok_part boolean;
  g_r3 int; g_r4 int; g_rc int;
  n6_parts constant int[][] := array[
    array[1,2,3,4,5,6], array[1,2,4,3,5,6], array[1,2,5,3,4,6], array[1,2,6,3,4,5], array[1,3,4,2,5,6],
    array[1,3,5,2,4,6], array[1,3,6,2,4,5], array[1,4,5,2,3,6], array[1,4,6,2,3,5], array[1,5,6,2,3,4]
  ];
  strides constant int[] := array[1,2,3,5,7,11,13,17,19,23,29,31,37,41,43,47,53,59,61];
  a_gcd int; b_gcd int; tmp_g int;
begin
  if rem <= 0 then return '{}'::jsonb; end if;
  if n < 3 then
    if p_raise then raise exception 'Servono almeno 3 iscritti per i tavoli'; end if;
    return null;
  end if;

  -- Calcola giochi intatti (disponibili per TUTTI gli n giocatori)
  for g in 1..ng loop u_all := u_all | (1::bigint << (g - 1)); end loop;
  for i in 1..n loop u_all := u_all & p_av[i]; end loop;

  -- Caso N = 3 o 4 (ammesso solo con 1 turno)
  if n <= 4 then
    if rem > 1 then
      if p_raise then raise exception 'Con % iscritti c''è un solo tavolo possibile: imposta 1 turno', n; end if;
      return null;
    end if;
    g_rc := 0;
    for g in 1..ng loop
      gbit := (1::bigint << (g - 1));
      if (u_all & p_size_ok[n] & gbit) <> 0 then g_rc := g; exit; end if;
    end loop;
    if g_rc = 0 then
      if p_raise then raise exception 'Pool insufficiente per % iscritti: manca 1 gioco da % giocatori', n, n; end if;
      return null;
    end if;
    select array_agg(x order by x) into arr_m from unnest(p_ord) x;
    if array_to_string(arr_m, '|') = any(seen) then
      if p_raise then raise exception 'Impossibile formare un tavolo nuovo con % iscritti', n; end if;
      return null;
    end if;
    return jsonb_build_object(p_t_start::text, jsonb_build_array(jsonb_build_object('m', to_jsonb(p_ord), 'g', p_gids[g_rc])));
  end if;

  -- Classifica giochi intatti per compatibilità 3 / 4
  for g in 1..ng loop
    gbit := (1::bigint << (g - 1));
    if (u_all & gbit) = 0 then continue; end if;
    if (p_size_ok[3] & gbit) <> 0 and (p_size_ok[4] & gbit) <> 0 then g34 := g34 || g;
    elsif (p_size_ok[3] & gbit) <> 0 then g3o := g3o || g;
    elsif (p_size_ok[4] & gbit) <> 0 then g4o := g4o || g;
    end if;
  end loop;
  c34 := cardinality(g34); c3o := cardinality(g3o); c4o := cardinality(g4o);

  -- Caso N = 5: 1 riposo + 1 tavolo da 4 per ogni turno (riposi tutti diversi)
  if n = 5 then
    if c34 + c4o < rem then
      miss := rem - (c34 + c4o);
      if p_raise then
        raise exception 'Pool insufficiente per % turni con 5 iscritti (tavolo da 4): % % da 4 giocatori',
          p_turni, case when miss = 1 then 'manca' else 'mancano' end, miss::text || case when miss = 1 then ' gioco' else ' giochi' end;
      end if;
      return null;
    end if;
    for r in p_t_start..p_turni loop
      bye_m := null;
      for i in 1..5 loop
        if not (p_ord[i] = any(ubyes)) then
          rem_m := array(select p_ord[j] from generate_series(1, 5) j where j <> i);
          select array_agg(x order by x) into arr_m from unnest(rem_m) x;
          tkey := array_to_string(arr_m, '|');
          if not (tkey = any(seen)) then
            bye_m := p_ord[i];
            ubyes := ubyes || bye_m;
            seen := seen || tkey;
            exit;
          end if;
        end if;
      end loop;
      if bye_m is null then
        if p_raise then raise exception 'Impossibile trovare un riposo e tavolo nuovo per il turno % con 5 iscritti', r; end if;
        return null;
      end if;
      if u4o_idx <= c4o then g_rc := g4o[u4o_idx]; u4o_idx := u4o_idx + 1;
      else g_rc := g34[u34_idx]; u34_idx := u34_idx + 1;
      end if;
      r_tabs := jsonb_build_array(
        jsonb_build_object('m', jsonb_build_array(bye_m), 'g', null),
        jsonb_build_object('m', to_jsonb(rem_m), 'g', p_gids[g_rc])
      );
      plan := plan || jsonb_build_object(r::text, r_tabs);
    end loop;
    return plan;
  end if;

  -- Caso N >= 6: taglie tavoli da 3 e 4
  n3 := (4 - (n % 4)) % 4;
  n4 := (n - 3 * n3) / 4;
  m := n4 + n3;
  for i in 1..n4 loop sz := sz || 4; end loop;
  for i in 1..n3 loop sz := sz || 3; end loop;
  foreach i in array sz loop off := off || k; k := k + i; end loop;
  off := off || k;

  -- Verifica giochi intatti sufficienti per le taglie reali
  if n3 = 0 then
    if c34 + c4o < rem then
      miss := rem - (c34 + c4o);
      if p_raise then
        raise exception 'Pool insufficiente per % turni con % iscritti (tavoli da 4): % % da 4 giocatori',
          p_turni, n, case when miss = 1 then 'manca' else 'mancano' end, miss::text || case when miss = 1 then ' gioco' else ' giochi' end;
      end if;
      return null;
    end if;
  elsif n4 = 0 then
    if c34 + c3o < rem then
      miss := rem - (c34 + c3o);
      if p_raise then
        raise exception 'Pool insufficiente per % turni con % iscritti (tavoli da 3): % % da 3 giocatori',
          p_turni, n, case when miss = 1 then 'manca' else 'mancano' end, miss::text || case when miss = 1 then ' gioco' else ' giochi' end;
      end if;
      return null;
    end if;
  else
    pairs := least(c3o, c4o);
    if c34 + pairs < rem then
      miss := rem - (c34 + pairs);
      miss3 := greatest(0, rem - (c34 + c3o));
      miss4 := greatest(0, rem - (c34 + c4o));
      if p_raise then
        if miss3 > 0 and miss4 > 0 then
          raise exception 'Pool insufficiente per % turni con % iscritti (tavoli da 3 e 4): servono ancora % giochi da 3-4 giocatori (oppure % da 3 e % da 4)',
            p_turni, n, miss, miss3, miss4;
        elsif miss4 > 0 then
          raise exception 'Pool insufficiente per % turni con % iscritti (tavoli da 3 e 4): % % da 4 giocatori (o da 3-4)',
            p_turni, n, case when miss4 = 1 then 'manca' else 'mancano' end, miss4::text || case when miss4 = 1 then ' gioco' else ' giochi' end;
        else
          raise exception 'Pool insufficiente per % turni con % iscritti (tavoli da 3 e 4): % % da 3 giocatori (o da 3-4)',
            p_turni, n, case when miss3 = 1 then 'manca' else 'mancano' end, miss3::text || case when miss3 = 1 then ' gioco' else ' giochi' end;
        end if;
      end if;
      return null;
    end if;
  end if;

  -- Costruzione deterministica di rem turni con partizioni tutte distinte
  for r in p_t_start..p_turni loop
    -- Scegli gioco/i intatto/i per il turno r
    if n3 = 0 then
      if u4o_idx <= c4o then g_r4 := g4o[u4o_idx]; u4o_idx := u4o_idx + 1;
      else g_r4 := g34[u34_idx]; u34_idx := u34_idx + 1;
      end if;
      g_r3 := g_r4;
    elsif n4 = 0 then
      if u3o_idx <= c3o then g_r3 := g3o[u3o_idx]; u3o_idx := u3o_idx + 1;
      else g_r3 := g34[u34_idx]; u34_idx := u34_idx + 1;
      end if;
      g_r4 := g_r3;
    else
      if u3o_idx <= c3o and u4o_idx <= c4o then
        g_r3 := g3o[u3o_idx]; u3o_idx := u3o_idx + 1;
        g_r4 := g4o[u4o_idx]; u4o_idx := u4o_idx + 1;
      else
        g_r3 := g34[u34_idx]; g_r4 := g_r3; u34_idx := u34_idx + 1;
      end if;
    end if;

    ok_part := false;
    if n = 6 then
      for sh in 1..10 loop
        perm := array[n6_parts[sh][1], n6_parts[sh][2], n6_parts[sh][3], n6_parts[sh][4], n6_parts[sh][5], n6_parts[sh][6]];
        ok_part := true;
        for ti in 1..m loop
          select array_agg(p_ord[x] order by p_ord[x]) into arr_m from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
          if array_to_string(arr_m, '|') = any(seen) then ok_part := false; exit; end if;
        end loop;
        if ok_part then exit; end if;
      end loop;
    else
      -- 1) Stride coprimi con N (costruzione algebrica immediata)
      foreach step in array strides loop
        exit when step >= n;
        a_gcd := step; b_gcd := n;
        while b_gcd <> 0 loop tmp_g := a_gcd % b_gcd; a_gcd := b_gcd; b_gcd := tmp_g; end loop;
        if a_gcd <> 1 then continue; end if;
        for sh in 0..least(n - 1, 7) loop
          perm := array(select (((gs.x - 1) * step + sh) % n) + 1 from generate_series(1, n) gs(x));
          ok_part := true;
          for ti in 1..m loop
            select array_agg(p_ord[x] order by p_ord[x]) into arr_m from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
            if array_to_string(arr_m, '|') = any(seen) then ok_part := false; exit; end if;
          end loop;
          if ok_part then exit; end if;
        end loop;
        if ok_part then exit; end if;
      end loop;

      -- 2) Fallback deterministico con permutazioni hash
      if not ok_part then
        for sh in 1..64 loop
          perm := array(select gs.x from generate_series(1, n) gs(x) order by md5('pb:' || r::text || ':' || sh::text || ':' || gs.x::text));
          ok_part := true;
          for ti in 1..m loop
            select array_agg(p_ord[x] order by p_ord[x]) into arr_m from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
            if array_to_string(arr_m, '|') = any(seen) then ok_part := false; exit; end if;
          end loop;
          if ok_part then exit; end if;
        end loop;
      end if;
    end if;

    if not ok_part then
      if p_raise then raise exception 'Impossibile trovare partizioni distinte per il turno % con % iscritti', r, n; end if;
      return null;
    end if;

    r_tabs := '[]'::jsonb;
    for ti in 1..m loop
      rem_m := array(select p_ord[perm[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
      select array_agg(x order by x) into arr_m from unnest(rem_m) x;
      seen := seen || array_to_string(arr_m, '|');
      r_tabs := r_tabs || jsonb_build_array(jsonb_build_object(
        'm', to_jsonb(rem_m),
        'g', p_gids[case when sz[ti] = 3 then g_r3 else g_r4 end]
      ));
    end loop;
    plan := plan || jsonb_build_object(r::text, r_tabs);
  end loop;

  return plan;
end $function$;

revoke all on function public.cp_piano_base(text[], integer, integer, text[], bigint[], bigint[], text[], text[], boolean) from public, anon, authenticated, service_role;
grant execute on function public.cp_piano_base(text[], integer, integer, text[], bigint[], bigint[], text[], text[], boolean) to service_role;

-- Ricerca di un piano concreto completo per i turni p_t_start..p_turni.
-- Restituisce il piano jsonb verificato oppure NULL se non trovato entro p_deadline.
CREATE OR REPLACE FUNCTION public.cp_piano_cerca(
  p_ord text[],
  p_sz integer[],
  p_t_start integer,
  p_turni integer,
  p_avail bigint[],
  p_size_ok bigint[],
  p_old_keys text[],
  p_used_byes text[],
  p_gids text[],
  p_deadline timestamptz
)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  n int := coalesce(cardinality(p_ord), 0);
  ng int := coalesce(cardinality(p_gids), 0);
  m int := coalesce(cardinality(p_sz), 0);
  rem int := p_turni - p_t_start + 1;
  av bigint[] := p_avail;
  seen text[] := coalesce(p_old_keys, '{}');
  ubyes text[] := coalesce(p_used_byes, '{}');
  off int[] := '{}';
  k int := 1;
  i int; j int; r int; ti int; s int; u int; g int; sh int;
  fast_plan jsonb;
  plan jsonb := '{}'::jsonb;
  r_tabs jsonb;
  opp int[];
  old_idx text[];
  u_all bigint;
  g34 int[]; g3o int[]; g4o int[];
  g_r3 int; g_r4 int;
  gbit bigint;
  perm int[];
  arr_m text[];
  rem_m text[];
  ok_part boolean;
  rem_pl int[];
  used_m bigint;
  ok_g boolean;
  tm bigint;
  g_pick int;
  cands int[];
  tab int[];
  best_free int;
  fc int;
  bt_res int[];
  sub_dead timestamptz;
  assign_g int[];
  best_g int;
  bye_m text;
  tkey text;
  n6_parts constant int[][] := array[
    array[1,2,3,4,5,6], array[1,2,4,3,5,6], array[1,2,5,3,4,6], array[1,2,6,3,4,5], array[1,3,4,2,5,6],
    array[1,3,5,2,4,6], array[1,3,6,2,4,5], array[1,4,5,2,3,6], array[1,4,6,2,3,5], array[1,5,6,2,3,4]
  ];
begin
  if rem <= 0 then return '{}'::jsonb; end if;

  -- Via rapida costruttiva: se ci sono abbastanza giochi intatti, costruisce il piano completo in < 1 ms
  fast_plan := public.cp_piano_base(p_ord, p_t_start, p_turni, p_gids, p_size_ok, av, seen, ubyes, false);
  if fast_plan is not null then return fast_plan; end if;

  -- Caso N = 5 senza giochi intatti sufficienti: prova 1 gioco valido per il tavolo di 4 di ogni turno
  if n = 5 then
    for r in p_t_start..p_turni loop
      if clock_timestamp() > p_deadline then return null; end if;
      ok_part := false;
      for i in 1..5 loop
        if p_ord[i] = any(ubyes) then continue; end if;
        rem_m := array(select p_ord[j] from generate_series(1, 5) j where j <> i);
        select array_agg(x order by x) into arr_m from unnest(rem_m) x;
        tkey := array_to_string(arr_m, '|');
        if tkey = any(seen) then continue; end if;
        tm := p_size_ok[4];
        for j in 1..5 loop if j <> i then tm := tm & av[j]; end if; end loop;
        if tm = 0 then continue; end if;
        best_g := 0;
        for g in 1..ng loop
          if (tm & (1::bigint << (g - 1))) <> 0 then best_g := g; exit; end if;
        end loop;
        if best_g > 0 then
          bye_m := p_ord[i];
          ubyes := ubyes || bye_m;
          seen := seen || tkey;
          gbit := ~(1::bigint << (best_g - 1));
          for j in 1..5 loop if j <> i then av[j] := av[j] & gbit; end if; end loop;
          plan := plan || jsonb_build_object(r::text, jsonb_build_array(
            jsonb_build_object('m', jsonb_build_array(bye_m), 'g', null),
            jsonb_build_object('m', to_jsonb(rem_m), 'g', p_gids[best_g])
          ));
          ok_part := true; exit;
        end if;
      end loop;
      if not ok_part then return null; end if;
    end loop;
    return plan;
  end if;

  if m <= 0 then return null; end if;
  foreach i in array p_sz loop off := off || k; k := k + i; end loop;
  off := off || k;
  opp := array_fill(0, array[n * n]);

  -- Simulazione costruttiva turno per turno (p_t_start..p_turni)
  for r in p_t_start..p_turni loop
    if clock_timestamp() > p_deadline then return null; end if;

    -- Prova di nuovo via rapida per la coda r..p_turni
    fast_plan := public.cp_piano_base(p_ord, r, p_turni, p_gids, p_size_ok, av, seen, ubyes, false);
    if fast_plan is not null then return plan || fast_plan; end if;

    -- Controlla se c'è almeno 1 gioco intatto (o coppia solo-3 + solo-4) per questo turno r
    u_all := 0;
    for g in 1..ng loop u_all := u_all | (1::bigint << (g - 1)); end loop;
    for i in 1..n loop u_all := u_all & av[i]; end loop;
    g34 := '{}'; g3o := '{}'; g4o := '{}';
    for g in 1..ng loop
      gbit := (1::bigint << (g - 1));
      if (u_all & gbit) = 0 then continue; end if;
      if (p_size_ok[3] & gbit) <> 0 and (p_size_ok[4] & gbit) <> 0 then g34 := g34 || g;
      elsif (p_size_ok[3] & gbit) <> 0 then g3o := g3o || g;
      elsif (p_size_ok[4] & gbit) <> 0 then g4o := g4o || g;
      end if;
    end loop;

    g_r3 := 0; g_r4 := 0;
    if not (3 = any(p_sz)) then
      if cardinality(g4o) > 0 then g_r4 := g4o[1]; elsif cardinality(g34) > 0 then g_r4 := g34[1]; end if;
      g_r3 := g_r4;
    elsif not (4 = any(p_sz)) then
      if cardinality(g3o) > 0 then g_r3 := g3o[1]; elsif cardinality(g34) > 0 then g_r3 := g34[1]; end if;
      g_r4 := g_r3;
    else
      if cardinality(g3o) > 0 and cardinality(g4o) > 0 then g_r3 := g3o[1]; g_r4 := g4o[1];
      elsif cardinality(g34) > 0 then g_r3 := g34[1]; g_r4 := g34[1];
      end if;
    end if;

    if g_r3 > 0 and g_r4 > 0 then
      ok_part := false;
      if n = 6 then
        for sh in 1..10 loop
          perm := array[n6_parts[sh][1], n6_parts[sh][2], n6_parts[sh][3], n6_parts[sh][4], n6_parts[sh][5], n6_parts[sh][6]];
          ok_part := true;
          for ti in 1..m loop
            select array_agg(p_ord[x] order by p_ord[x]) into arr_m from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
            if array_to_string(arr_m, '|') = any(seen) then ok_part := false; exit; end if;
          end loop;
          if ok_part then exit; end if;
        end loop;
      else
        for sh in 0..n + 15 loop
          if sh < n then perm := array(select ((gs.x - 1 + sh) % n) + 1 from generate_series(1, n) gs(x));
          else perm := array(select gs.x from generate_series(1, n) gs(x) order by md5('pc:' || r::text || ':' || sh::text || ':' || gs.x::text));
          end if;
          ok_part := true;
          for ti in 1..m loop
            select array_agg(p_ord[x] order by p_ord[x]) into arr_m from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
            if array_to_string(arr_m, '|') = any(seen) then ok_part := false; exit; end if;
          end loop;
          if ok_part then exit; end if;
        end loop;
      end if;
      if not ok_part then return null; end if;
      r_tabs := '[]'::jsonb;
      for ti in 1..m loop
        g_pick := case when p_sz[ti] = 3 then g_r3 else g_r4 end;
        gbit := ~(1::bigint << (g_pick - 1));
        for i in off[ti]..off[ti + 1] - 1 loop av[perm[i]] := av[perm[i]] & gbit; end loop;
        rem_m := array(select p_ord[perm[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
        select array_agg(x order by x) into arr_m from unnest(rem_m) x;
        seen := seen || array_to_string(arr_m, '|');
        r_tabs := r_tabs || jsonb_build_array(jsonb_build_object('m', to_jsonb(rem_m), 'g', p_gids[g_pick]));
      end loop;
      plan := plan || jsonb_build_object(r::text, r_tabs);
      continue;
    end if;

    -- Nessun gioco intatto: costruttore greedy veloce (4 tentativi MRV)
    ok_part := false;
    for sh in 0..3 loop
      rem_pl := array(select gs.x from generate_series(1, n) gs(x) order by length(replace(av[gs.x]::bit(64)::text, '0', '')), md5('gr:' || r::text || ':' || sh::text || ':' || gs.x::text));
      used_m := 0; perm := '{}'; assign_g := array_fill(0, array[m]); ok_g := true;
      for ti in 1..m loop
        s := p_sz[ti];
        u := 0;
        for i in 1..n loop
          if (used_m & (1::bigint << (rem_pl[i] - 1))) = 0 then u := rem_pl[i]; exit; end if;
        end loop;
        if u = 0 then ok_g := false; exit; end if;
        tm := av[u] & p_size_ok[s];
        if tm = 0 then ok_g := false; exit; end if;
        g_pick := 0; tab := null; best_free := -1;
        for g in 1..ng loop
          gbit := (1::bigint << (g - 1));
          if (tm & gbit) = 0 then continue; end if;
          cands := array(
            select rem_pl[gs.idx] from generate_series(1, n) gs(idx)
            where rem_pl[gs.idx] <> u
              and (used_m & (1::bigint << (rem_pl[gs.idx] - 1))) = 0
              and (av[rem_pl[gs.idx]] & gbit) <> 0
          );
          fc := coalesce(cardinality(cands), 0);
          if fc >= s - 1 and fc > best_free then
            arr_m := array(select p_ord[x] from unnest(array[u] || cands[1:s - 1]) x order by p_ord[x]);
            if not (array_to_string(arr_m, '|') = any(seen)) then
              best_free := fc; g_pick := g; tab := array[u] || cands[1:s - 1];
            end if;
          end if;
        end loop;
        if g_pick = 0 then ok_g := false; exit; end if;
        assign_g[ti] := g_pick;
        foreach i in array tab loop used_m := used_m | (1::bigint << (i - 1)); perm := perm || i; end loop;
      end loop;
      if ok_g and cardinality(perm) = n then ok_part := true; exit; end if;
    end loop;

    if ok_part then
      r_tabs := '[]'::jsonb;
      for ti in 1..m loop
        gbit := ~(1::bigint << (assign_g[ti] - 1));
        for i in off[ti]..off[ti + 1] - 1 loop av[perm[i]] := av[perm[i]] & gbit; end loop;
        rem_m := array(select p_ord[perm[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
        select array_agg(x order by x) into arr_m from unnest(rem_m) x;
        seen := seen || array_to_string(arr_m, '|');
        r_tabs := r_tabs || jsonb_build_array(jsonb_build_object('m', to_jsonb(rem_m), 'g', p_gids[assign_g[ti]]));
      end loop;
      plan := plan || jsonb_build_object(r::text, r_tabs);
      continue;
    end if;

    -- Backtracking esatto con budget ridotto
    if clock_timestamp() > p_deadline then return null; end if;
    old_idx := array(
      select array_to_string(array_agg(pos order by pos), '|')
      from (
        select k_old, array_position(p_ord, tok) as pos
        from unnest(seen) k_old, unnest(string_to_array(k_old, '|')) tok
      ) q
      where pos is not null
      group by k_old
    );
    sub_dead := least(p_deadline, clock_timestamp() + interval '160 milliseconds');
    bt_res := public.cp_bt_t(n, p_sz, 1, 0::bigint, av, p_size_ok, opp, coalesce(old_idx, '{}'), sub_dead, 0);
    if bt_res is null or cardinality(bt_res) <> n then return null; end if;

    r_tabs := '[]'::jsonb;
    for ti in 1..m loop
      tm := p_size_ok[p_sz[ti]];
      for i in off[ti]..off[ti + 1] - 1 loop tm := tm & av[bt_res[i]]; end loop;
      if tm = 0 then return null; end if;
      best_g := 0; best_free := -1;
      for g in 1..ng loop
        gbit := (1::bigint << (g - 1));
        if (tm & gbit) = 0 then continue; end if;
        fc := 0;
        for i in 1..n loop if (av[i] & gbit) <> 0 then fc := fc + 1; end if; end loop;
        if fc > best_free then best_free := fc; best_g := g; end if;
      end loop;
      gbit := ~(1::bigint << (best_g - 1));
      for i in off[ti]..off[ti + 1] - 1 loop av[bt_res[i]] := av[bt_res[i]] & gbit; end loop;
      rem_m := array(select p_ord[bt_res[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
      select array_agg(x order by x) into arr_m from unnest(rem_m) x;
      seen := seen || array_to_string(arr_m, '|');
      r_tabs := r_tabs || jsonb_build_array(jsonb_build_object('m', to_jsonb(rem_m), 'g', p_gids[best_g]));
    end loop;
    plan := plan || jsonb_build_object(r::text, r_tabs);
  end loop;

  return plan;
end $function$;

revoke all on function public.cp_piano_cerca(text[], integer[], integer, integer, bigint[], bigint[], text[], text[], text[], timestamptz) from public, anon, authenticated, service_role;
grant execute on function public.cp_piano_cerca(text[], integer[], integer, integer, bigint[], bigint[], text[], text[], text[], timestamptz) to service_role;

-- Generazione turno t con piano salvato: accetta una composizione più varia SOLO se esiste
-- un nuovo piano concreto per tutti i turni restanti; altrimenti usa il turno t del piano salvato.
CREATE OR REPLACE FUNCTION public.cp_genera_t(p uuid, t integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c coppe;
  ord text[];
  all_ord text[];
  v_pt numeric[];
  v_rk numeric[];
  bye text;
  n int; n3 int; n4 int; m int;
  sz int[] := '{}';
  off int[] := '{}';
  k int := 1;
  g_ids text[];
  g_min int[];
  g_max int[];
  ng int;
  avail_g bigint[];
  all_avail bigint[];
  size_ok bigint[] := array[0::bigint, 0::bigint, 0::bigint, 0::bigint];
  opp int[];
  old_keys text[];
  old_mkeys text[];
  used_byes text[];
  i int; j int; u int; v int; ti int; tj int; s int; s1 int; s2 int; g int;
  mask bigint; gbit bigint;
  cur_a int[]; best_a int[];
  t_cost numeric[];
  cur_tot numeric; best_tot numeric := 1e18;
  best_valid boolean := false;
  pass int; improved boolean;
  tmp int; rep int;
  mn_pt numeric; mx_pt numeric; mn_i int; mx_i int;
  c1 numeric; nc1 numeric; nc2 numeric;
  best_match int; mc int;
  arr int[]; arr_m text[];
  max_starts int; st int;
  budget_ms int;
  deadline timestamptz;
  look_dead timestamptz;
  bt_res int[];
  t_mask bigint[];
  eff_mask bigint[];
  sc numeric[];
  t_ord int[];
  assign_g int[];
  best_assign int[];
  g_cnt int[];
  g_ord int[];
  best_g int; best_c int; best_sc numeric;
  found_aug boolean;
  g_src int; g_dst int;
  vis_g boolean[];
  par_t int[]; par_g int[];
  q_tab int[]; q_head int; q_tail int;
  cur_t int; cur_g int; prev_t int;
  row_m text[];
  rem_rounds int;
  untouched_mask bigint;
  u_ord int[];
  u_cnt int;
  attempt int;
  cap int;
  keep_u bigint;
  next_av bigint[];
  next_old_m text[];
  saved_plan jsonb;
  new_tail jsonb;
  best_tail jsonb;
  best_mc int := 999;
  cur_mc int;
  plan_ok boolean := false;
  r_json jsonb;
  elem jsonb;
  t_mem text[];
  t_gid text;
  plan_valid boolean;
  alt_a int[];
  alt_sz int[];
begin
  select * into c from coppe where id = p;
  rem_rounds := greatest(0, c.turni - t);

  -- Budget di ricerca configurabile (default 900 ms; 0 = usa direttamente il piano salvato)
  budget_ms := greatest(0, coalesce(nullif(current_setting('app.coppa_budget_ms', true), '')::int, 900));
  deadline := clock_timestamp() + (budget_ms::text || ' milliseconds')::interval;

  -- Ordine di classifica svizzera di tutti gli iscritti
  select array_agg(member_id order by punti desc, elo desc, xp desc, member_id),
         array_agg(punti order by punti desc, elo desc, xp desc, member_id),
         array_agg(elo order by punti desc, elo desc, xp desc, member_id)
    into all_ord, v_pt, v_rk
    from public.cp_stand_t(p);

  if all_ord is null or cardinality(all_ord) < 3 then
    raise exception 'Servono almeno 3 iscritti per i tavoli';
  end if;

  -- Pool giochi del torneo (max 60 bit)
  select array_agg(g.id order by g.id),
         array_agg(coalesce(g.min_players, 1) order by g.id),
         array_agg(coalesce(g.max_players, 99) order by g.id)
    into g_ids, g_min, g_max
  from games g where g.id = any(c.pool);

  ng := coalesce(cardinality(g_ids), 0);
  if ng = 0 or ng > 60 then
    raise exception 'Pool di giochi non valido (1..60 giochi)';
  end if;

  for g in 1..ng loop
    gbit := (1::bigint << (g - 1));
    for s in 2..4 loop
      if g_min[g] <= s and g_max[g] >= s then size_ok[s] := size_ok[s] | gbit; end if;
    end loop;
  end loop;

  -- Stato reale storico da coppa_tavoli (tutti i turni già giocati)
  select coalesce(array_agg(public.cp_key(x.membri)), '{}') into old_mkeys
  from coppa_tavoli x where x.coppa_id = p and cardinality(x.membri) >= 2;

  select coalesce(array_agg(x.membri[1]), '{}') into used_byes
  from coppa_tavoli x where x.coppa_id = p and cardinality(x.membri) = 1;

  -- Disponibilità giochi di TUTTI gli iscritti (in ordine all_ord)
  all_avail := array_fill(((1::bigint << ng) - 1), array[cardinality(all_ord)]);
  for i in 1..cardinality(all_ord) loop
    mask := 0;
    for g in 1..ng loop
      if exists(select 1 from coppa_tavoli x where x.coppa_id = p and x.game_id = g_ids[g] and all_ord[i] = any(x.membri)) then
        mask := mask | (1::bigint << (g - 1));
      end if;
    end loop;
    all_avail[i] := ((1::bigint << ng) - 1) & ~mask;
  end loop;

  -- Carica il piano salvato (se presente)
  select cp.piano into saved_plan from coppa_piani cp where cp.coppa_id = p;

  -- Verifica validità del piano salvato (se assente o incompleto per i turni t..c.turni, lo costruisce)
  plan_valid := (saved_plan is not null and saved_plan ? t::text and saved_plan ? c.turni::text);
  if plan_valid then
    -- Controlla che il turno t del piano salvato rispetti ancora i vincoli reali
    for elem in select * from jsonb_array_elements(saved_plan -> t::text) loop
      select array_agg(v_txt) into t_mem from jsonb_array_elements_text(elem -> 'm') v_txt;
      t_gid := elem ->> 'g';
      if cardinality(t_mem) = 1 then
        if t_mem[1] = any(used_byes) then plan_valid := false; exit; end if;
      else
        if public.cp_key(t_mem) = any(old_mkeys) then plan_valid := false; exit; end if;
        if t_gid is null or not (t_gid = any(g_ids)) then plan_valid := false; exit; end if;
        if exists(select 1 from coppa_tavoli x where x.coppa_id = p and x.game_id = t_gid and x.membri && t_mem) then
          plan_valid := false; exit;
        end if;
      end if;
    end loop;
  end if;

  if not plan_valid then
    if t = 1 then
      -- Turno 1: piano base costruttivo immediato (senza ricerca a tempo). Se impossibile, ferma l'avvio!
      saved_plan := public.cp_piano_base(all_ord, 1, c.turni, g_ids, size_ok, all_avail, old_mkeys, used_byes, true);
    else
      -- Coppa già in corso senza piano (es. pre-0023 o turni aumentati): calcola il piano da t..c.turni ora
      if cardinality(all_ord) = 5 then alt_sz := array[4];
      else
        n3 := (4 - (cardinality(all_ord) % 4)) % 4;
        n4 := (cardinality(all_ord) - 3 * n3) / 4;
        alt_sz := array_fill(4, array[n4]) || array_fill(3, array[n3]);
      end if;
      saved_plan := public.cp_piano_cerca(all_ord, alt_sz, t, c.turni, all_avail, size_ok, old_mkeys, used_byes, g_ids, clock_timestamp() + interval '3 seconds');
      if saved_plan is null then
        raise exception 'Impossibile formare i tavoli del turno % senza ripetere tavoli o giochi: aggiungi giochi al pool', t;
      end if;
    end if;
    insert into coppa_piani(coppa_id, piano, updated_at) values (p, saved_plan, now())
    on conflict (coppa_id) do update set piano = excluded.piano, updated_at = now();
  end if;

  -- Se budget = 0, usa direttamente il turno t del piano salvato (0 ricerca a tempo)
  if budget_ms = 0 then
    for elem in select * from jsonb_array_elements(saved_plan -> t::text) loop
      select array_agg(v_txt) into t_mem from jsonb_array_elements_text(elem -> 'm') v_txt;
      t_gid := elem ->> 'g';
      if cardinality(t_mem) = 1 then
        insert into coppa_tavoli(coppa_id, turno, membri) values (p, t, t_mem);
      else
        insert into coppa_tavoli(coppa_id, turno, membri, game_id) values (p, t, t_mem, t_gid);
      end if;
    end loop;
    return;
  end if;

  -- ==================== RICERCA DI UNA COMPOSIZIONE MIGLIORE PER IL TURNO t ====================
  -- Sceglie l'eventuale riposo (solo per N=5) secondo classifica svizzera
  ord := all_ord;
  if cardinality(ord) = 5 and c.formato <> 'misto' then
    select q.u into bye
      from unnest(ord) with ordinality q(u, r)
      where not exists (select 1 from coppa_tavoli b where b.coppa_id = p and cardinality(b.membri) = 1 and b.membri[1] = q.u)
      order by r desc limit 1;
    if bye is not null then
      j := array_position(ord, bye);
      ord := ord[1:j-1] || ord[j+1:5];
      v_pt := v_pt[1:j-1] || v_pt[j+1:5];
      v_rk := v_rk[1:j-1] || v_rk[j+1:5];
    end if;
  end if;

  n := coalesce(cardinality(ord), 0);
  if n <= 4 then sz := array[n];
  else
    n3 := (4 - (n % 4)) % 4;
    n4 := (n - 3 * n3) / 4;
    for i in 1..n4 loop sz := sz || 4; end loop;
    for i in 1..n3 loop sz := sz || 3; end loop;
  end if;
  m := cardinality(sz);
  foreach i in array sz loop off := off || k; k := k + i; end loop;
  off := off || k;

  -- Disponibilità giochi dei giocatori attivi in ord
  avail_g := array_fill(((1::bigint << ng) - 1), array[n]);
  for i in 1..n loop
    avail_g[i] := all_avail[array_position(all_ord, ord[i])];
  end loop;

  -- Matrice avversari e chiavi tavoli già fatti (in indici 1..n)
  opp := array_fill(0, array[n * n]);
  for i in 1..n loop
    for j in i + 1..n loop
      select count(*) into rep from coppa_tavoli x
      where x.coppa_id = p and cardinality(x.membri) >= 2 and ord[i] = any(x.membri) and ord[j] = any(x.membri);
      opp[(i - 1) * n + j] := rep;
      opp[(j - 1) * n + i] := rep;
    end loop;
  end loop;

  select coalesce(array_agg(k2), '{}') into old_keys
  from (
    select array_to_string(array_agg(array_position(ord, m_id) order by array_position(ord, m_id)), '|') k2
    from coppa_tavoli x, unnest(x.membri) m_id
    where x.coppa_id = p and cardinality(x.membri) >= 2
      and not exists (select 1 from unnest(x.membri) z where array_position(ord, z) is null)
    group by x.id
  ) q where k2 is not null;

  -- Giochi intatti (non ancora giocati da nessuno tra tutti gli iscritti)
  untouched_mask := ((1::bigint << ng) - 1);
  for i in 1..cardinality(all_ord) loop untouched_mask := untouched_mask & all_avail[i]; end loop;
  u_ord := '{}';
  for g in 1..ng loop
    if (untouched_mask & (1::bigint << (g - 1))) <> 0 then u_ord := u_ord || g; end if;
  end loop;
  if cardinality(u_ord) > 1 then
    u_ord := array(select x from unnest(u_ord) x order by md5(p::text || ':' || t || ':u:' || x::text));
  end if;
  u_cnt := coalesce(cardinality(u_ord), 0);

  -- Fase 1: multi-start ricerca locale 2-opt per la partizione svizzera del turno t
  max_starts := case when m <= 1 then 1 when n <= 16 then 6 when n <= 32 then 4 else 2 end;
  for st in 1..max_starts loop
    exit when st > 1 and (clock_timestamp() > deadline - interval '350 milliseconds');
    if st = 1 then
      cur_a := array(select gs.x from generate_series(1, n) gs(x));
    elsif st = 2 then
      cur_a := array(select gs.x from generate_series(1, n) gs(x) order by length(replace(avail_g[gs.x]::bit(64)::text, '0', '')), gs.x);
    else
      cur_a := array(select gs.x from generate_series(1, n) gs(x) order by md5(p::text || ':' || t::text || ':' || st::text || ':' || gs.x::text));
    end if;

    t_cost := array_fill(0::numeric, array[m]);
    for ti in 1..m loop
      s := sz[ti]; mask := size_ok[s]; rep := 0;
      mn_pt := 1e9; mx_pt := -1e9; mn_i := n + 1; mx_i := 0;
      for i in off[ti]..off[ti + 1] - 1 loop
        u := cur_a[i]; mask := mask & avail_g[u];
        if v_pt[u] < mn_pt then mn_pt := v_pt[u]; end if;
        if v_pt[u] > mx_pt then mx_pt := v_pt[u]; end if;
        if u < mn_i then mn_i := u; end if;
        if u > mx_i then mx_i := u; end if;
        for j in i + 1..off[ti + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[j]]; end loop;
      end loop;
      c1 := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;
      if mask = 0 then
        best_match := 0;
        for g in 0..ng - 1 loop
          gbit := (1::bigint << g);
          if (size_ok[s] & gbit) = 0 then continue; end if;
          mc := 0;
          for i in off[ti]..off[ti + 1] - 1 loop if (avail_g[cur_a[i]] & gbit) <> 0 then mc := mc + 1; end if; end loop;
          if mc > best_match then best_match := mc; end if;
        end loop;
        c1 := c1 + 1e7 + 1e5 * (s - best_match);
      else
        if rep >= (s * (s - 1)) / 2 then
          select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
          if array_to_string(arr, '|') = any(old_keys) then c1 := c1 + 1e7; end if;
        end if;
        if m >= 2 and u_cnt > 0 and u_cnt < m and (mask & ~untouched_mask) = 0 then c1 := c1 + 250; end if;
      end if;
      t_cost[ti] := c1;
    end loop;

    pass := 0;
    loop
      pass := pass + 1; improved := false;
      for ti in 1..m loop
        s1 := sz[ti];
        for tj in ti + 1..m loop
          s2 := sz[tj];
          for i in off[ti]..off[ti + 1] - 1 loop
            for j in off[tj]..off[tj + 1] - 1 loop
              tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp;
              mask := size_ok[s1]; rep := 0;
              mn_pt := 1e9; mx_pt := -1e9; mn_i := n + 1; mx_i := 0;
              for k in off[ti]..off[ti + 1] - 1 loop
                u := cur_a[k]; mask := mask & avail_g[u];
                if v_pt[u] < mn_pt then mn_pt := v_pt[u]; end if;
                if v_pt[u] > mx_pt then mx_pt := v_pt[u]; end if;
                if u < mn_i then mn_i := u; end if;
                if u > mx_i then mx_i := u; end if;
                for v in k + 1..off[ti + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[v]]; end loop;
              end loop;
              nc1 := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;
              if mask = 0 then
                best_match := 0;
                for g in 0..ng - 1 loop
                  gbit := (1::bigint << g);
                  if (size_ok[s1] & gbit) = 0 then continue; end if;
                  mc := 0;
                  for k in off[ti]..off[ti + 1] - 1 loop if (avail_g[cur_a[k]] & gbit) <> 0 then mc := mc + 1; end if; end loop;
                  if mc > best_match then best_match := mc; end if;
                end loop;
                nc1 := nc1 + 1e7 + 1e5 * (s1 - best_match);
              else
                if rep >= (s1 * (s1 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then nc1 := nc1 + 1e7; end if;
                end if;
                if m >= 2 and u_cnt > 0 and u_cnt < m and (mask & ~untouched_mask) = 0 then nc1 := nc1 + 250; end if;
              end if;

              mask := size_ok[s2]; rep := 0;
              mn_pt := 1e9; mx_pt := -1e9; mn_i := n + 1; mx_i := 0;
              for k in off[tj]..off[tj + 1] - 1 loop
                u := cur_a[k]; mask := mask & avail_g[u];
                if v_pt[u] < mn_pt then mn_pt := v_pt[u]; end if;
                if v_pt[u] > mx_pt then mx_pt := v_pt[u]; end if;
                if u < mn_i then mn_i := u; end if;
                if u > mx_i then mx_i := u; end if;
                for v in k + 1..off[tj + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[v]]; end loop;
              end loop;
              nc2 := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;
              if mask = 0 then
                best_match := 0;
                for g in 0..ng - 1 loop
                  gbit := (1::bigint << g);
                  if (size_ok[s2] & gbit) = 0 then continue; end if;
                  mc := 0;
                  for k in off[tj]..off[tj + 1] - 1 loop if (avail_g[cur_a[k]] & gbit) <> 0 then mc := mc + 1; end if; end loop;
                  if mc > best_match then best_match := mc; end if;
                end loop;
                nc2 := nc2 + 1e7 + 1e5 * (s2 - best_match);
              else
                if rep >= (s2 * (s2 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[tj]:off[tj + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then nc2 := nc2 + 1e7; end if;
                end if;
                if m >= 2 and u_cnt > 0 and u_cnt < m and (mask & ~untouched_mask) = 0 then nc2 := nc2 + 250; end if;
              end if;

              if nc1 + nc2 + 1e-9 < t_cost[ti] + t_cost[tj] then
                t_cost[ti] := nc1; t_cost[tj] := nc2; improved := true;
              else
                tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp;
              end if;
            end loop;
          end loop;
        end loop;
      end loop;
      exit when not improved or pass >= 10 or clock_timestamp() > deadline - interval '300 milliseconds';
    end loop;

    cur_tot := 0;
    for ti in 1..m loop cur_tot := cur_tot + t_cost[ti]; end loop;
    if cur_tot < best_tot then
      best_tot := cur_tot; best_a := cur_a; best_valid := (cur_tot < 1e7);
    end if;
  end loop;

  -- Fase 2: backtracking se Fase 1 non ha trovato partizione valida
  if not best_valid and clock_timestamp() < deadline - interval '150 milliseconds' then
    bt_res := public.cp_bt_t(n, sz, 1, 0::bigint, avail_g, size_ok, opp, old_keys, deadline - interval '150 milliseconds', 0);
    if bt_res is not null and cardinality(bt_res) = n then
      best_a := bt_res; best_valid := true;
    end if;
  end if;

  -- Fase 3: assegnazione giochi con minimizzazione copie + conservazione riserva + verifica piano concreto
  if best_valid then
    t_mask := array_fill(0::bigint, array[m]);
    for ti in 1..m loop
      mask := size_ok[sz[ti]];
      for i in off[ti]..off[ti + 1] - 1 loop mask := mask & avail_g[best_a[i]]; end loop;
      t_mask[ti] := mask;
    end loop;

    -- Giochi intatti (non ancora giocati da nessuno tra tutti gli iscritti)
    untouched_mask := ((1::bigint << ng) - 1);
    for i in 1..cardinality(all_ord) loop untouched_mask := untouched_mask & all_avail[i]; end loop;

    -- Punteggio giochi: a parità di copie preferisce giochi GIÀ USATI (+25) così conserva
    -- i giochi intatti per i turni successivi senza mai aumentare le copie!
    sc := array_fill(0::numeric, array[m * ng]);
    for ti in 1..m loop
      for g in 1..ng loop
        if (t_mask[ti] & (1::bigint << (g - 1))) = 0 then continue; end if;
        sc[(ti - 1) * ng + g] :=
          case when (untouched_mask & (1::bigint << (g - 1))) = 0 then 25.0 else 0.0 end
          - 2.0 * (select count(*) from coppa_tavoli x where x.coppa_id = p and x.game_id = g_ids[g])
          + coalesce((select count(*) from plays pl where pl.game_id = g_ids[g]
              and exists (select 1 from jsonb_array_elements(pl.players) e
                          where e->>'memberId' = any(array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx))))), 0) * 0.25
          + (('x' || substr(md5(p::text || ':' || t || ':' || ti || ':' || g_ids[g]), 1, 6))::bit(24)::int / 16777216.0);
      end loop;
    end loop;

    u_ord := '{}';
    for g in 1..ng loop
      if (untouched_mask & (1::bigint << (g - 1))) <> 0 then u_ord := u_ord || g; end if;
    end loop;
    if cardinality(u_ord) > 1 then
      u_ord := array(select x from unnest(u_ord) x order by md5(p::text || ':' || t || ':u:' || x::text));
    end if;
    u_cnt := coalesce(cardinality(u_ord), 0);

    -- Chiavi tavoli dopo il turno t candidato
    next_old_m := old_mkeys;
    for ti in 1..m loop
      row_m := array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
      select array_agg(x order by x) into arr_m from unnest(row_m) x;
      next_old_m := next_old_m || array_to_string(arr_m, '|');
    end loop;

    -- Tentativi:
    -- 0..2: pool completo (BFS minimizza copie e preferisce già usati per conservare gli intatti)
    -- 3..(3 + min(u_cnt, m)): limita gli intatti usabili da min(u_cnt,m)-1 fino a 0 (conservando la riserva
    --   e continuando a usare tutti i giochi già usati con BFS per mantenere le copie minime!)
    for attempt in 0..(3 + least(u_cnt, m)) loop
      exit when clock_timestamp() > deadline;
      eff_mask := t_mask;
      if attempt >= 3 then
        cap := least(u_cnt, m) - (attempt - 2);
        if cap < 0 then exit; end if;
        keep_u := 0;
        for i in 1..cap loop keep_u := keep_u | (1::bigint << (u_ord[i] - 1)); end loop;
        for ti in 1..m loop
          eff_mask[ti] := (t_mask[ti] & ~untouched_mask) | (t_mask[ti] & keep_u);
          if eff_mask[ti] = 0 then eff_mask[ti] := t_mask[ti]; end if;
        end loop;
      end if;

      -- Assegnazione ottima con BFS (minimizza max copie)
      t_ord := array(
        select gs.idx from generate_series(1, m) gs(idx)
        order by length(replace(eff_mask[gs.idx]::bit(64)::text, '0', '')),
                 case when attempt = 0 then gs.idx else hashtext(p::text || ':' || t || ':' || attempt || ':' || gs.idx) end
      );
      assign_g := array_fill(0, array[m]);
      g_cnt := array_fill(0, array[ng]);

      foreach ti in array t_ord loop
        best_g := 0; best_c := 999; best_sc := -1e18;
        for g in 1..ng loop
          if (eff_mask[ti] & (1::bigint << (g - 1))) = 0 then continue; end if;
          c1 := sc[(ti - 1) * ng + g] + case when attempt in (1, 2) then (('x' || substr(md5(attempt::text || ':' || ti || ':' || g), 1, 6))::bit(24)::int / 16777216.0) * 5.0 else 0 end;
          if g_cnt[g] < best_c or (g_cnt[g] = best_c and c1 > best_sc) then
            best_c := g_cnt[g]; best_sc := c1; best_g := g;
          end if;
        end loop;
        assign_g[ti] := best_g;
        g_cnt[best_g] := g_cnt[best_g] + 1;
      end loop;

      loop
        found_aug := false;
        g_ord := array(select gs.idx from generate_series(1, ng) gs(idx) where g_cnt[gs.idx] >= 2 order by g_cnt[gs.idx] desc, gs.idx);
        foreach g_src in array coalesce(g_ord, '{}') loop
          vis_g := array_fill(false, array[ng]);
          par_t := array_fill(0, array[ng]);
          par_g := array_fill(0, array[m]);
          q_tab := '{}'; q_head := 1; q_tail := 0;
          vis_g[g_src] := true;
          for ti in 1..m loop
            if assign_g[ti] = g_src then q_tail := q_tail + 1; q_tab[q_tail] := ti; par_g[ti] := g_src; end if;
          end loop;
          g_dst := 0;
          while q_head <= q_tail and g_dst = 0 loop
            cur_t := q_tab[q_head]; q_head := q_head + 1;
            for g in 1..ng loop
              if vis_g[g] or (eff_mask[cur_t] & (1::bigint << (g - 1))) = 0 then continue; end if;
              if g_cnt[g] <= g_cnt[g_src] - 2 then
                par_t[g] := cur_t; g_dst := g; exit;
              elsif g_cnt[g] = g_cnt[g_src] - 1 then
                vis_g[g] := true; par_t[g] := cur_t;
                for tj in 1..m loop
                  if assign_g[tj] = g and par_g[tj] = 0 then
                    q_tail := q_tail + 1; q_tab[q_tail] := tj; par_g[tj] := g;
                  end if;
                end loop;
              end if;
            end loop;
          end loop;
          if g_dst > 0 then
            cur_g := g_dst;
            while cur_g <> g_src loop
              prev_t := par_t[cur_g];
              assign_g[prev_t] := cur_g;
              cur_g := par_g[prev_t];
            end loop;
            g_cnt[g_src] := g_cnt[g_src] - 1;
            g_cnt[g_dst] := g_cnt[g_dst] + 1;
            found_aug := true; exit;
          end if;
        end loop;
        exit when not found_aug;
      end loop;

      -- Calcola copie massime di questo tentativo
      cur_mc := 0;
      for g in 1..ng loop if g_cnt[g] > cur_mc then cur_mc := g_cnt[g]; end if; end loop;
      if plan_ok and cur_mc >= best_mc then continue; end if;

      -- Calcola disponibilità residua di TUTTI gli iscritti dopo il turno t candidato
      next_av := all_avail;
      for ti in 1..m loop
        gbit := ~(1::bigint << (assign_g[ti] - 1));
        for i in off[ti]..off[ti + 1] - 1 loop
          u := array_position(all_ord, ord[best_a[i]]);
          next_av[u] := next_av[u] & gbit;
        end loop;
      end loop;

      -- Cerca un piano concreto completo per i turni t+1..c.turni
      if rem_rounds = 0 then
        new_tail := '{}'::jsonb;
      else
        look_dead := least(deadline, clock_timestamp() + interval '260 milliseconds');
        new_tail := public.cp_piano_cerca(
          all_ord, sz, t + 1, c.turni, next_av, size_ok, next_old_m,
          case when bye is not null then used_byes || bye else used_byes end,
          g_ids, look_dead
        );
      end if;

      if new_tail is not null then
        best_assign := assign_g;
        best_tail := new_tail;
        best_mc := cur_mc;
        plan_ok := true;
        exit when best_mc <= 1; -- 1 copia per tavolo = ottimo assoluto!
      end if;
    end loop;
  end if;

  if plan_ok then
    -- Accetta la nuova composizione e salva il nuovo piano completo per i turni restanti!
    if rem_rounds > 0 then
      insert into coppa_piani(coppa_id, piano, updated_at) values (p, best_tail, now())
      on conflict (coppa_id) do update set piano = excluded.piano, updated_at = now();
    end if;
    if bye is not null then
      insert into coppa_tavoli(coppa_id, turno, membri) values (p, t, array[bye]);
    end if;
    for ti in 1..m loop
      row_m := array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
      insert into coppa_tavoli(coppa_id, turno, membri, game_id) values (p, t, row_m, g_ids[best_assign[ti]]);
    end loop;
  else
    -- Ripiego garantito: esegue esattamente il turno t del piano salvato (la coda t+1..c.turni resta valida!)
    for elem in select * from jsonb_array_elements(saved_plan -> t::text) loop
      select array_agg(v_txt) into t_mem from jsonb_array_elements_text(elem -> 'm') v_txt;
      t_gid := elem ->> 'g';
      if cardinality(t_mem) = 1 then
        insert into coppa_tavoli(coppa_id, turno, membri) values (p, t, t_mem);
      else
        insert into coppa_tavoli(coppa_id, turno, membri, game_id) values (p, t, t_mem, t_gid);
      end if;
    end loop;
  end if;
end $function$;

revoke all on function public.cp_genera_t(uuid, integer) from public, anon, authenticated, service_role;
grant execute on function public.cp_genera_t(uuid, integer) to service_role;
