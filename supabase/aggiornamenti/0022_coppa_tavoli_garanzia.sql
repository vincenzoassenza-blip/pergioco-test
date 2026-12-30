-- 0022_coppa_tavoli_garanzia.sql — v41.31.5
-- Coppa Antero, formato a tavoli: garanzia costruttiva dei turni futuri (lookahead).
-- A ogni turno accetta la composizione di massima varietà solo se esiste un completamento
-- concreto di tutti i turni restanti con il pool attuale; altrimenti riduce gradualmente
-- la varietà fino al ripiego costruttivo (gioco comune intatto), garantendo per induzione
-- il completamento del torneo con almeno T giochi compatibili (senza mai bloccare per varietà).
-- Vincoli rigidi invariati. Helper interno non eseguibile da utenti. Idempotente.

CREATE OR REPLACE FUNCTION public.cp_bt_t(
  p_n integer,
  p_sz integer[],
  p_idx integer,
  p_used bigint,
  p_avail bigint[],
  p_size_ok bigint[],
  p_opp integer[],
  p_old text[],
  p_deadline timestamptz,
  p_nodes integer
)
 RETURNS integer[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m int := cardinality(p_sz);
  s int;
  u int := 0;
  best_cnt int := 999;
  i int; k int;
  rem_mask bigint := 0;
  gmask bigint;
  gbit bigint;
  cands int[];
  nc int;
  a int; b int; c int;
  tkey text;
  arr int[];
  nused bigint;
  sub int[];
  cnt int;
  nodes int := p_nodes + 1;
  g int;
  has_old boolean := coalesce(cardinality(p_old), 0) > 0;
begin
  if p_idx > m then return '{}'::int[]; end if;
  if clock_timestamp() > p_deadline or nodes > 60000 then return null; end if;

  for k in p_idx..m loop rem_mask := rem_mask | p_size_ok[p_sz[k]]; end loop;

  for i in 1..p_n loop
    if (p_used & (1::bigint << (i - 1))) = 0 then
      gmask := p_avail[i] & rem_mask;
      if gmask = 0 then return null; end if;
      cnt := length(replace(gmask::bit(64)::text, '0', ''));
      if cnt < best_cnt then
        best_cnt := cnt; u := i; exit when cnt = 1;
      end if;
    end if;
  end loop;
  if u = 0 then return null; end if;

  s := p_sz[p_idx];
  gmask := p_avail[u] & p_size_ok[s];
  if gmask = 0 then return null; end if;

  for g in 0..60 loop
    gbit := (1::bigint << g);
    exit when gbit > gmask;
    if (gmask & gbit) = 0 then continue; end if;

    cands := array(
      select q.v from generate_series(1, p_n) q(v)
      where q.v <> u
        and (p_used & (1::bigint << (q.v - 1))) = 0
        and (p_avail[q.v] & gbit) <> 0
      order by p_opp[(u - 1) * p_n + q.v], abs(q.v - u), q.v
    );
    nc := coalesce(cardinality(cands), 0);
    if nc < s - 1 then continue; end if;

    if s = 2 then
      for a in 1..nc loop
        if has_old then
          arr := array[least(u, cands[a]), greatest(u, cands[a])];
          tkey := arr[1]::text || '|' || arr[2]::text;
          if tkey = any(p_old) then continue; end if;
        end if;
        nused := p_used | (1::bigint << (u - 1)) | (1::bigint << (cands[a] - 1));
        sub := public.cp_bt_t(p_n, p_sz, p_idx + 1, nused, p_avail, p_size_ok, p_opp, p_old, p_deadline, nodes);
        if sub is not null then return array[u, cands[a]] || sub; end if;
        if clock_timestamp() > p_deadline then return null; end if;
      end loop;
    elsif s = 3 then
      for a in 1..nc - 1 loop
        for b in a + 1..nc loop
          if has_old then
            select array_agg(x order by x) into arr from unnest(array[u, cands[a], cands[b]]) x;
            tkey := arr[1]::text || '|' || arr[2]::text || '|' || arr[3]::text;
            if tkey = any(p_old) then continue; end if;
          end if;
          nused := p_used | (1::bigint << (u - 1)) | (1::bigint << (cands[a] - 1)) | (1::bigint << (cands[b] - 1));
          sub := public.cp_bt_t(p_n, p_sz, p_idx + 1, nused, p_avail, p_size_ok, p_opp, p_old, p_deadline, nodes);
          if sub is not null then return array[u, cands[a], cands[b]] || sub; end if;
          if clock_timestamp() > p_deadline then return null; end if;
        end loop;
      end loop;
    elsif s = 4 then
      for a in 1..nc - 2 loop
        for b in a + 1..nc - 1 loop
          for c in b + 1..nc loop
            if has_old then
              select array_agg(x order by x) into arr from unnest(array[u, cands[a], cands[b], cands[c]]) x;
              tkey := arr[1]::text || '|' || arr[2]::text || '|' || arr[3]::text || '|' || arr[4]::text;
              if tkey = any(p_old) then continue; end if;
            end if;
            nused := p_used | (1::bigint << (u - 1)) | (1::bigint << (cands[a] - 1)) | (1::bigint << (cands[b] - 1)) | (1::bigint << (cands[c] - 1));
            sub := public.cp_bt_t(p_n, p_sz, p_idx + 1, nused, p_avail, p_size_ok, p_opp, p_old, p_deadline, nodes);
            if sub is not null then return array[u, cands[a], cands[b], cands[c]] || sub; end if;
            if clock_timestamp() > p_deadline then return null; end if;
          end loop;
        end loop;
      end loop;
    end if;
  end loop;

  return null;
end $function$;

revoke all on function public.cp_bt_t(integer, integer[], integer, bigint, bigint[], bigint[], integer[], text[], timestamptz, integer) from public, anon, authenticated, service_role;
grant execute on function public.cp_bt_t(integer, integer[], integer, bigint, bigint[], bigint[], integer[], text[], timestamptz, integer) to service_role;

CREATE OR REPLACE FUNCTION public.cp_futuro_ok(
  p_n integer,
  p_sz integer[],
  p_rem integer,
  p_avail bigint[],
  p_size_ok bigint[],
  p_old text[],
  p_ng integer,
  p_deadline timestamptz
)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  m int := cardinality(p_sz);
  av bigint[] := p_avail;
  old_k text[] := p_old;
  opp int[];
  off int[] := '{}';
  k int := 1;
  i int; j int; r int; ti int; s int; u int; g int; sh int;
  all_sz bigint := 0;
  u_mask bigint;
  u_cnt int;
  gbit bigint;
  g_u int;
  perm int[];
  arr int[];
  tkey text;
  ok_part boolean;
  bt_res int[];
  tm bigint;
  best_g int;
  best_free int;
  fc int;
  used_m bigint;
  sub_dead timestamptz;
  cands int[];
  -- greedy costruttivo per N grande
  rem_pl int[];
  nr int;
  ok_g boolean;
  tab int[];
  g_pick int;
begin
  if p_rem <= 0 or m <= 1 then return true; end if;

  foreach i in array p_sz loop off := off || k; k := k + i; end loop;
  off := off || k;

  -- maschera giochi validi per tutte le taglie presenti
  for g in 1..p_ng loop all_sz := all_sz | (1::bigint << (g - 1)); end loop;
  for ti in 1..m loop all_sz := all_sz & p_size_ok[p_sz[ti]]; end loop;

  -- controllo sufficiente rapido: se restano >= p_rem giochi intatti validi per tutte le taglie,
  -- per N >= 6 e turni <= 5 esistono sempre partizioni distinte -> garantito
  u_mask := all_sz;
  for i in 1..p_n loop u_mask := u_mask & av[i]; end loop;
  u_cnt := length(replace(u_mask::bit(64)::text, '0', ''));
  if u_cnt >= p_rem then return true; end if;

  -- simulazione costruttiva dei p_rem turni restanti
  opp := array_fill(0, array[p_n * p_n]);
  for r in 1..p_rem loop
    if clock_timestamp() > p_deadline then return false; end if;

    -- controlla se esiste un gioco intatto valido per tutte le taglie
    u_mask := all_sz;
    for i in 1..p_n loop u_mask := u_mask & av[i]; end loop;
    g_u := 0;
    if u_mask <> 0 then
      for g in 1..p_ng loop
        if (u_mask & (1::bigint << (g - 1))) <> 0 then g_u := g; exit; end if;
      end loop;
    end if;

    if g_u > 0 then
      -- trova una qualsiasi partizione che non ripeta tavoli in old_k
      ok_part := false;
      for sh in 0..p_n + 7 loop
        if sh < p_n then
          perm := array(select ((gs.x - 1 + sh) % p_n) + 1 from generate_series(1, p_n) gs(x));
        else
          perm := array(select gs.x from generate_series(1, p_n) gs(x) order by md5(r::text || ':' || sh || ':' || gs.x));
        end if;
        ok_part := true;
        for ti in 1..m loop
          select array_agg(x order by x) into arr from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
          if array_to_string(arr, '|') = any(old_k) then ok_part := false; exit; end if;
        end loop;
        if ok_part then exit; end if;
      end loop;
      if not ok_part then return false; end if;
      gbit := ~(1::bigint << (g_u - 1));
      for i in 1..p_n loop av[i] := av[i] & gbit; end loop;
      for ti in 1..m loop
        select array_agg(x order by x) into arr from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
        old_k := old_k || array_to_string(arr, '|');
      end loop;
      continue;
    end if;

    -- nessun gioco intatto comune: prova prima un costruttore greedy veloce (ideale per N grande)
    ok_part := false;
    for sh in 0..3 loop
      rem_pl := array(select gs.x from generate_series(1, p_n) gs(x) order by length(replace(av[gs.x]::bit(64)::text, '0', '')), md5(r::text || ':' || sh || ':' || gs.x));
      used_m := 0;
      perm := '{}';
      ok_g := true;
      for ti in 1..m loop
        s := p_sz[ti];
        -- prendi il primo giocatore libero rimasto
        u := 0;
        for i in 1..p_n loop
          if (used_m & (1::bigint << (rem_pl[i] - 1))) = 0 then u := rem_pl[i]; exit; end if;
        end loop;
        if u = 0 then ok_g := false; exit; end if;
        tm := av[u] & p_size_ok[s];
        if tm = 0 then ok_g := false; exit; end if;
        -- scegli il gioco con più giocatori liberi disponibili (per completare facilmente)
        g_pick := 0; tab := null;
        for g in 1..p_ng loop
          gbit := (1::bigint << (g - 1));
          if (tm & gbit) = 0 then continue; end if;
          cands := array(
            select rem_pl[gs.idx] from generate_series(1, p_n) gs(idx)
            where rem_pl[gs.idx] <> u
              and (used_m & (1::bigint << (rem_pl[gs.idx] - 1))) = 0
              and (av[rem_pl[gs.idx]] & gbit) <> 0
            limit s - 1
          );
          if coalesce(cardinality(cands), 0) = s - 1 then
            select array_agg(x order by x) into arr from unnest(array[u] || cands) x;
            if not (array_to_string(arr, '|') = any(old_k)) then
              g_pick := g; tab := array[u] || cands; exit;
            end if;
          end if;
        end loop;
        if g_pick = 0 then ok_g := false; exit; end if;
        foreach i in array tab loop used_m := used_m | (1::bigint << (i - 1)); end loop;
        perm := perm || tab;
      end loop;
      if ok_g and cardinality(perm) = p_n then ok_part := true; exit; end if;
    end loop;

    -- se il greedy fallisce, usa il backtracking esatto cp_bt_t con budget stretto
    if not ok_part then
      sub_dead := least(p_deadline, clock_timestamp() + interval '180 milliseconds');
      bt_res := public.cp_bt_t(p_n, p_sz, 1, 0::bigint, av, p_size_ok, opp, old_k, sub_dead, 0);
      if bt_res is null or cardinality(bt_res) <> p_n then return false; end if;
      perm := bt_res;
    end if;

    -- assegna i giochi ai tavoli di questo turno futuro scegliendo quelli già più usati
    -- (così si preservano i giochi più liberi per i turni ancora successivi)
    for ti in 1..m loop
      s := p_sz[ti];
      tm := p_size_ok[s];
      for i in off[ti]..off[ti + 1] - 1 loop tm := tm & av[perm[i]]; end loop;
      if tm = 0 then return false; end if;
      best_g := 0; best_free := 999;
      for g in 1..p_ng loop
        gbit := (1::bigint << (g - 1));
        if (tm & gbit) = 0 then continue; end if;
        fc := 0;
        for i in 1..p_n loop
          if (av[i] & gbit) <> 0 then fc := fc + 1; end if;
        end loop;
        if fc < best_free then best_free := fc; best_g := g; end if;
      end loop;
      gbit := ~(1::bigint << (best_g - 1));
      for i in off[ti]..off[ti + 1] - 1 loop av[perm[i]] := av[perm[i]] & gbit; end loop;
      select array_agg(x order by x) into arr from unnest(perm[off[ti]:off[ti + 1] - 1]) x;
      old_k := old_k || array_to_string(arr, '|');
    end loop;
  end loop;

  return true;
end $function$;

revoke all on function public.cp_futuro_ok(integer, integer[], integer, bigint[], bigint[], text[], integer, timestamptz) from public, anon, authenticated, service_role;
grant execute on function public.cp_futuro_ok(integer, integer[], integer, bigint[], bigint[], text[], integer, timestamptz) to service_role;

CREATE OR REPLACE FUNCTION public.cp_genera_t(p uuid, t integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c coppe;
  ord text[];
  v_pt numeric[];
  inf jsonb;
  n int;
  sz int[];
  m int;
  bye text;
  off int[];
  g_ids text[];
  ng int;
  size_ok bigint[] := array[0::bigint, 0::bigint, 0::bigint, 0::bigint];
  all_g bigint := 0;
  avail_g bigint[];
  opp int[];
  old_keys text[] := '{}';
  rec record;
  idx_map jsonb := '{}';
  best_a int[];
  best_tot numeric := 1e18;
  best_valid boolean := false;
  cur_a int[];
  cur_tot numeric;
  t_cost numeric[];
  ti int; tj int; i int; j int; k int; u int; v int;
  s1 int; s2 int;
  c1 numeric; nc1 numeric; nc2 numeric;
  improved boolean;
  pass int;
  restart int;
  max_restarts int;
  deadline timestamptz;
  look_dead timestamptz;
  tmp int;
  bt_res int[];
  -- Fase 3: assegnazione giochi + garanzia futura
  t_mask bigint[];
  eff_mask bigint[];
  sc float8[];
  assign_g int[];
  best_assign int[];
  g_cnt int[];
  g_ord int[];
  t_ord int[];
  g_src int; g_dst int;
  q_tab int[]; q_head int; q_tail int;
  vis_g boolean[];
  par_t int[];
  par_g int[];
  cur_g int; cur_t int; nxt_t int;
  found_aug boolean;
  best_g int; best_sc float8; best_c int;
  -- lookahead & riduzione varietà
  rem_rounds int;
  all_sz_mask bigint;
  untouched_mask bigint;
  u_cnt int;
  u_ord int[];
  keep_u bigint;
  cap int;
  attempt int;
  fut_ok boolean := false;
  next_av bigint[];
  next_old text[];
  -- helper inline
  mask bigint;
  s int;
  rep int;
  mn_pt numeric; mx_pt numeric; mn_i int; mx_i int;
  arr int[];
  best_match int;
  mc int;
  gbit bigint;
  g int;
  gi int;
  row_m text[];
  u_by_sz int[];
begin
  select * into c from coppe where id = p;
  select array_agg(member_id order by punti desc, elo desc, xp desc, member_id),
         array_agg(punti order by punti desc, elo desc, xp desc, member_id),
         jsonb_object_agg(member_id, jsonb_build_object('v', punti, 'e', elo))
    into ord, v_pt, inf
    from public.cp_stand_t(p);
  n := coalesce(cardinality(ord), 0);
  sz := public.cp_sizes(n, c.formato);
  if sz is null and c.formato <> 'misto' and n = 5 then
    select q.u into bye
      from unnest(ord) with ordinality q(u, r)
      where not exists (select 1 from coppa_tavoli b where b.coppa_id = p and cardinality(b.membri) = 1 and b.membri[1] = q.u)
      order by r desc limit 1;
    if bye is null then raise exception 'Nessun riposo disponibile'; end if;
    j := array_position(ord, bye);
    ord := ord[1:j-1] || ord[j+1:n];
    v_pt := v_pt[1:j-1] || v_pt[j+1:n];
    n := 4;
    sz := '{4}';
  end if;
  if sz is null then raise exception 'Servono almeno 3 giocatori (2 nel formato misto)'; end if;

  m := cardinality(sz);
  off := '{}'; k := 1;
  foreach i in array sz loop off := off || k; k := k + i; end loop;
  off := off || k;

  for i in 1..n loop
    idx_map := idx_map || jsonb_build_object(ord[i], i);
    inf := jsonb_set(inf, array[ord[i], 'i'], to_jsonb(i));
  end loop;

  select coalesce(array_agg(x.id order by x.id), '{}') into g_ids
    from (select unnest(c.pool) gid) q join games x on x.id = q.gid;
  ng := cardinality(g_ids);
  if ng = 0 then
    raise exception 'Nessuna composizione valida (pool vuoto): aggiungi giochi al pool';
  end if;

  for k in 1..ng loop all_g := all_g | (1::bigint << (k - 1)); end loop;

  for rec in
    select q.pos, coalesce(x.min_players, 1) mn, coalesce(x.max_players, 99) mx
    from unnest(g_ids) with ordinality q(gid, pos)
    join games x on x.id = q.gid
  loop
    gbit := (1::bigint << (rec.pos - 1)::int);
    for s in 2..4 loop
      if rec.mn <= s and rec.mx >= s then size_ok[s] := size_ok[s] | gbit; end if;
    end loop;
  end loop;

  avail_g := array_fill(all_g, array[n]);
  opp := array_fill(0, array[n * n]);

  for rec in
    select game_id, membri from coppa_tavoli
    where coppa_id = p and cardinality(membri) >= 2
  loop
    gi := array_position(g_ids, rec.game_id);
    arr := '{}';
    for i in 1..cardinality(rec.membri) loop
      u := (idx_map ->> rec.membri[i])::int;
      if u is not null then
        arr := arr || u;
        if gi is not null then
          avail_g[u] := avail_g[u] & ~(1::bigint << (gi - 1));
        end if;
      end if;
    end loop;
    if cardinality(arr) = cardinality(rec.membri) then
      select array_agg(x order by x) into arr from unnest(arr) x;
      old_keys := old_keys || array_to_string(arr, '|');
    end if;
    for i in 1..cardinality(arr) loop
      for j in i + 1..cardinality(arr) loop
        opp[(arr[i] - 1) * n + arr[j]] := opp[(arr[i] - 1) * n + arr[j]] + 1;
        opp[(arr[j] - 1) * n + arr[i]] := opp[(arr[j] - 1) * n + arr[i]] + 1;
      end loop;
    end loop;
  end loop;

  mask := 0;
  for ti in 1..m loop mask := mask | size_ok[sz[ti]]; end loop;
  for i in 1..n loop
    if (avail_g[i] & mask) = 0 then
      raise exception 'Nessuna composizione valida (tavoli già giocati o giochi esauriti): aggiungi almeno un gioco al pool';
    end if;
  end loop;

  deadline := clock_timestamp() + interval '2.5 seconds';
  -- Fase 1: ricerca locale multi-start
  max_restarts := case when m = 1 then 1 when n <= 20 then 28 else 16 end;
  for restart in 0..max_restarts - 1 loop
    exit when best_valid and restart >= 4;
    exit when clock_timestamp() > deadline;

    if restart = 0 then
      cur_a := array(select generate_series(1, n));
    else
      cur_a := array(select x from generate_series(1, n) x order by md5(p::text || ':' || t || ':' || restart || ':' || x));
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
          for i in off[ti]..off[ti + 1] - 1 loop
            if (avail_g[cur_a[i]] & gbit) <> 0 then mc := mc + 1; end if;
          end loop;
          if mc > best_match then best_match := mc; end if;
        end loop;
        c1 := c1 + 1e7 + 1e5 * (s - best_match);
      elsif rep >= (s * (s - 1)) / 2 then
        select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
        if array_to_string(arr, '|') = any(old_keys) then c1 := c1 + 1e7; end if;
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
                  for k in off[ti]..off[ti + 1] - 1 loop
                    if (avail_g[cur_a[k]] & gbit) <> 0 then mc := mc + 1; end if;
                  end loop;
                  if mc > best_match then best_match := mc; end if;
                end loop;
                nc1 := nc1 + 1e7 + 1e5 * (s1 - best_match);
              elsif rep >= (s1 * (s1 - 1)) / 2 then
                select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
                if array_to_string(arr, '|') = any(old_keys) then nc1 := nc1 + 1e7; end if;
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
                  for k in off[tj]..off[tj + 1] - 1 loop
                    if (avail_g[cur_a[k]] & gbit) <> 0 then mc := mc + 1; end if;
                  end loop;
                  if mc > best_match then best_match := mc; end if;
                end loop;
                nc2 := nc2 + 1e7 + 1e5 * (s2 - best_match);
              elsif rep >= (s2 * (s2 - 1)) / 2 then
                select array_agg(x order by x) into arr from unnest(cur_a[off[tj]:off[tj + 1] - 1]) x;
                if array_to_string(arr, '|') = any(old_keys) then nc2 := nc2 + 1e7; end if;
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
      exit when not improved or pass >= 12 or clock_timestamp() > deadline;
    end loop;

    cur_tot := 0;
    for ti in 1..m loop cur_tot := cur_tot + t_cost[ti]; end loop;
    if cur_tot < best_tot then
      best_tot := cur_tot; best_a := cur_a; best_valid := (cur_tot < 1e7);
    end if;
  end loop;

  -- Fase 2: backtracking esatto se Fase 1 non trova soluzione valida
  if not best_valid and clock_timestamp() < deadline then
    bt_res := public.cp_bt_t(n, sz, 1, 0::bigint, avail_g, size_ok, opp, old_keys, deadline, 0);
    if bt_res is not null and cardinality(bt_res) = n then
      cur_a := bt_res;
      t_cost := array_fill(0::numeric, array[m]);
      for ti in 1..m loop
        s := sz[ti]; rep := 0;
        mn_pt := 1e9; mx_pt := -1e9; mn_i := n + 1; mx_i := 0;
        for i in off[ti]..off[ti + 1] - 1 loop
          u := cur_a[i];
          if v_pt[u] < mn_pt then mn_pt := v_pt[u]; end if;
          if v_pt[u] > mx_pt then mx_pt := v_pt[u]; end if;
          if u < mn_i then mn_i := u; end if;
          if u > mx_i then mx_i := u; end if;
          for j in i + 1..off[ti + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[j]]; end loop;
        end loop;
        t_cost[ti] := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;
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
                if mask = 0 then tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue; end if;
                if rep >= (s1 * (s1 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue; end if;
                end if;
                nc1 := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;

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
                if mask = 0 then tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue; end if;
                if rep >= (s2 * (s2 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[tj]:off[tj + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue; end if;
                end if;
                nc2 := 100 * rep + 4 * (mx_pt - mn_pt) + (mx_i - mn_i) / 2.0;

                if nc1 + nc2 + 1e-9 < t_cost[ti] + t_cost[tj] then
                  t_cost[ti] := nc1; t_cost[tj] := nc2; improved := true;
                else
                  tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp;
                end if;
              end loop;
            end loop;
          end loop;
        end loop;
        exit when not improved or pass >= 8 or clock_timestamp() > deadline;
      end loop;
      best_a := cur_a; best_valid := true;
    end if;
  end if;

  if not best_valid then
    raise exception 'Nessuna composizione valida (tavoli già giocati o giochi esauriti): aggiungi almeno un gioco al pool';
  end if;

  -- Fase 3: assegnazione congiunta dei giochi con garanzia costruttiva sui turni futuri
  t_mask := array_fill(0::bigint, array[m]);
  for ti in 1..m loop
    mask := size_ok[sz[ti]];
    for i in off[ti]..off[ti + 1] - 1 loop mask := mask & avail_g[best_a[i]]; end loop;
    t_mask[ti] := mask;
  end loop;

  sc := array_fill(-1e9::float8, array[m * ng]);
  for ti in 1..m loop
    row_m := array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
    for rec in
      with cand as (
        select q.pos, q.gid from unnest(g_ids) with ordinality q(gid, pos)
        where (t_mask[ti] & (1::bigint << (q.pos - 1)::int)) <> 0
      ),
      mx as (select max((inf->uu.mid->>'v')::numeric) mv from unnest(row_m) uu(mid)),
      st as (
        select pl.game_id gid, e->>'memberId' mm, count(*)::float8 nn,
               (count(*) filter(where e->>'winner'='true'))::float8 ww
        from plays pl cross join lateral jsonb_array_elements(pl.players) e
        where pl.game_id in (select gid from cand) and not coalesce(pl.coop, false) and e->>'memberId' = any(row_m)
        group by 1, 2
      ),
      r as (
        select cand.pos, cand.gid, uu.mid mm,
               (coalesce(st.ww, 0) + 1) / (coalesce(st.nn, 0) + 2) ra,
               coalesce(st.nn - st.ww, 0) l,
               ((select mv from mx) - (inf->uu.mid->>'v')::numeric)::float8 wt
        from cand cross join unnest(row_m) uu(mid) left join st on st.gid = cand.gid and st.mm = uu.mid
      ),
      ss as (
        select pos, gid,
               sum(wt * (ra - (select avg(r2.ra) from r r2 where r2.pos = r.pos))) fav,
               coalesce(stddev_pop(ra), 0) sd,
               sum((l >= 3 and ra < 0.3)::int) cur
        from r group by pos, gid
      )
      select pos,
             3 * fav - sd - 0.5 * cur + (('x' || substr(md5(p::text || t || array_to_string(row_m, ',') || gid), 1, 6))::bit(24)::int / 16777216.0) * 1e-4 as val
      from ss
    loop
      sc[(ti - 1) * ng + rec.pos] := rec.val;
    end loop;
  end loop;

  rem_rounds := greatest(0, c.turni - t);
  all_sz_mask := all_g;
  for ti in 1..m loop all_sz_mask := all_sz_mask & size_ok[sz[ti]]; end loop;
  untouched_mask := all_sz_mask;
  for i in 1..n loop untouched_mask := untouched_mask & avail_g[i]; end loop;
  u_cnt := length(replace(untouched_mask::bit(64)::text, '0', ''));
  if u_cnt > 0 then
    u_ord := array(
      select gs.idx from generate_series(1, ng) gs(idx)
      where (untouched_mask & (1::bigint << (gs.idx - 1))) <> 0
      order by (select sum(sc[(tk - 1) * ng + gs.idx]) from generate_series(1, m) tk) desc, gs.idx
    );
  else
    u_ord := '{}';
  end if;

  -- chiavi tavoli di questo turno per il lookahead
  next_old := old_keys;
  for ti in 1..m loop
    select array_agg(x order by x) into arr from unnest(best_a[off[ti]:off[ti + 1] - 1]) x;
    next_old := next_old || array_to_string(arr, '|');
  end loop;

  look_dead := clock_timestamp() + interval '1.2 seconds';
  best_assign := null;
  fut_ok := false;

  -- Scala di tentativi:
  -- attempt = 0..2: massima varietà (tutto t_mask, semi diversi su sc)
  -- attempt = 3..(2 + max_caps): riduce gradualmente i giochi intatti usabili (da min(u_cnt,m)-1 fino a 1)
  -- ultimo tentativo: ripiego costruttivo (stesso gioco intatto per tutti i tavoli, o per taglia)
  for attempt in 0..(3 + greatest(0, least(u_cnt, m) - 1) + 1) loop
    eff_mask := t_mask;
    if attempt >= 3 and attempt <= 2 + greatest(0, least(u_cnt, m) - 1) then
      cap := least(u_cnt, m) - (attempt - 2);
      keep_u := 0;
      for i in 1..cap loop keep_u := keep_u | (1::bigint << (u_ord[i] - 1)); end loop;
      for ti in 1..m loop
        eff_mask[ti] := (t_mask[ti] & ~untouched_mask) | (t_mask[ti] & keep_u);
        if eff_mask[ti] = 0 then eff_mask[ti] := t_mask[ti]; end if;
      end loop;
    elsif attempt > 2 + greatest(0, least(u_cnt, m) - 1) then
      -- ripiego costruttivo: assegna 1 solo gioco intatto comune a tutti i tavoli (o 1 per taglia se diversi)
      assign_g := array_fill(0, array[m]);
      if u_cnt >= 1 then
        for ti in 1..m loop assign_g[ti] := u_ord[1]; end loop;
      else
        -- prova un gioco intatto separato per taglia (es. giochi solo-3 e solo-4)
        u_by_sz := array_fill(0, array[4]);
        for s in 2..4 loop
          mask := size_ok[s];
          for i in 1..n loop mask := mask & avail_g[i]; end loop;
          for g in 1..ng loop
            if (mask & (1::bigint << (g - 1))) <> 0 then u_by_sz[s] := g; exit; end if;
          end loop;
        end loop;
        for ti in 1..m loop
          if u_by_sz[sz[ti]] > 0 then assign_g[ti] := u_by_sz[sz[ti]]; end if;
        end loop;
      end if;
      if not (0 = any(assign_g)) then
        next_av := avail_g;
        for ti in 1..m loop
          gbit := ~(1::bigint << (assign_g[ti] - 1));
          for i in off[ti]..off[ti + 1] - 1 loop next_av[best_a[i]] := next_av[best_a[i]] & gbit; end loop;
        end loop;
        if rem_rounds = 0 or public.cp_futuro_ok(n, sz, rem_rounds, next_av, size_ok, next_old, ng, look_dead) then
          best_assign := assign_g; fut_ok := true; exit;
        end if;
      end if;
      exit;
    end if;

    -- assegnazione ottima con BFS su eff_mask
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
        -- perturbazione deterministica su attempt 1..2 per esplorare assegnazioni diverse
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
            vis_g[g] := true; par_t[g] := cur_t;
            if g_cnt[g] <= g_cnt[g_src] - 2 then g_dst := g; exit; end if;
            for nxt_t in 1..m loop
              if assign_g[nxt_t] = g then q_tail := q_tail + 1; q_tab[q_tail] := nxt_t; par_g[nxt_t] := g; end if;
            end loop;
          end loop;
        end loop;
        if g_dst > 0 then
          cur_g := g_dst; g_cnt[g_dst] := g_cnt[g_dst] + 1;
          while cur_g <> g_src loop
            cur_t := par_t[cur_g]; assign_g[cur_t] := cur_g; cur_g := par_g[cur_t];
          end loop;
          g_cnt[g_src] := g_cnt[g_src] - 1;
          found_aug := true; exit;
        end if;
      end loop;
      exit when not found_aug;
    end loop;

    if attempt = 0 then
      -- rifinitura sc senza peggiorare le copie
      for ti in 1..m loop
        cur_g := assign_g[ti]; best_g := cur_g; best_sc := sc[(ti - 1) * ng + cur_g];
        for g in 1..ng loop
          if g <> cur_g and (eff_mask[ti] & (1::bigint << (g - 1))) <> 0
             and g_cnt[g] + 1 = g_cnt[cur_g] and sc[(ti - 1) * ng + g] > best_sc then
            best_g := g; best_sc := sc[(ti - 1) * ng + g];
          end if;
        end loop;
        if best_g <> cur_g then
          g_cnt[cur_g] := g_cnt[cur_g] - 1; g_cnt[best_g] := g_cnt[best_g] + 1; assign_g[ti] := best_g;
        end if;
      end loop;
      for ti in 1..m loop
        for tj in ti + 1..m loop
          if assign_g[ti] <> assign_g[tj]
             and (eff_mask[ti] & (1::bigint << (assign_g[tj] - 1))) <> 0
             and (eff_mask[tj] & (1::bigint << (assign_g[ti] - 1))) <> 0
             and sc[(ti - 1) * ng + assign_g[tj]] + sc[(tj - 1) * ng + assign_g[ti]]
                 > sc[(ti - 1) * ng + assign_g[ti]] + sc[(tj - 1) * ng + assign_g[tj]] then
            tmp := assign_g[ti]; assign_g[ti] := assign_g[tj]; assign_g[tj] := tmp;
          end if;
        end loop;
      end loop;
      best_assign := assign_g;
    end if;

    -- verifica completamento concreto di tutti i turni futuri
    if rem_rounds = 0 or m = 1 then
      best_assign := assign_g; fut_ok := true; exit;
    end if;
    next_av := avail_g;
    for ti in 1..m loop
      gbit := ~(1::bigint << (assign_g[ti] - 1));
      for i in off[ti]..off[ti + 1] - 1 loop next_av[best_a[i]] := next_av[best_a[i]] & gbit; end loop;
    end loop;
    if public.cp_futuro_ok(n, sz, rem_rounds, next_av, size_ok, next_old, ng, look_dead) then
      best_assign := assign_g; fut_ok := true; exit;
    end if;
    exit when clock_timestamp() > look_dead;
  end loop;

  -- Se nessuna assegnazione giochi su best_a garantisce i turni futuri, prova partizioni alternative valide
  if not fut_ok and rem_rounds > 0 and m >= 2 and clock_timestamp() < look_dead then
    for restart in 1..25 loop
      exit when fut_ok or clock_timestamp() > look_dead;
      -- genera una partizione valida alternativa con ordine diverso
      cur_a := array(select gs.x from generate_series(1, n) gs(x) order by md5(p::text || ':alt:' || t || ':' || restart || ':' || gs.x));
      t_cost := array_fill(0::numeric, array[m]);
      for ti in 1..m loop
        s := sz[ti]; mask := size_ok[s]; rep := 0;
        for i in off[ti]..off[ti + 1] - 1 loop
          u := cur_a[i]; mask := mask & avail_g[u];
          for j in i + 1..off[ti + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[j]]; end loop;
        end loop;
        c1 := 100 * rep;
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
        elsif rep >= (s * (s - 1)) / 2 then
          select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
          if array_to_string(arr, '|') = any(old_keys) then c1 := c1 + 1e7; end if;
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
                for k in off[ti]..off[ti + 1] - 1 loop
                  u := cur_a[k]; mask := mask & avail_g[u];
                  for v in k + 1..off[ti + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[v]]; end loop;
                end loop;
                nc1 := 100 * rep;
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
                elsif rep >= (s1 * (s1 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then nc1 := nc1 + 1e7; end if;
                end if;
                mask := size_ok[s2]; rep := 0;
                for k in off[tj]..off[tj + 1] - 1 loop
                  u := cur_a[k]; mask := mask & avail_g[u];
                  for v in k + 1..off[tj + 1] - 1 loop rep := rep + opp[(u - 1) * n + cur_a[v]]; end loop;
                end loop;
                nc2 := 100 * rep;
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
                elsif rep >= (s2 * (s2 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[tj]:off[tj + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then nc2 := nc2 + 1e7; end if;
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
        exit when not improved or pass >= 8;
      end loop;
      cur_tot := 0;
      for ti in 1..m loop cur_tot := cur_tot + t_cost[ti]; end loop;
      if cur_tot >= 1e7 then continue; end if;

      -- prova 2 assegnazioni giochi su questa partizione alternativa: (a) massima varietà, (b) gioco meno libero/condiviso
      next_old := old_keys;
      for ti in 1..m loop
        mask := size_ok[sz[ti]];
        for i in off[ti]..off[ti + 1] - 1 loop mask := mask & avail_g[cur_a[i]]; end loop;
        t_mask[ti] := mask;
        select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
        next_old := next_old || array_to_string(arr, '|');
      end loop;

      for attempt in 0..2 loop
        assign_g := array_fill(0, array[m]);
        g_cnt := array_fill(0, array[ng]);
        for ti in 1..m loop
          best_g := 0; best_c := 999;
          for g in 1..ng loop
            if (t_mask[ti] & (1::bigint << (g - 1))) = 0 then continue; end if;
            if attempt = 0 then
              if g_cnt[g] < best_c then best_c := g_cnt[g]; best_g := g; end if;
            elsif attempt = 1 then
              -- preferisci il gioco con meno giocatori liberi (preserva i giochi più liberi per il seguito)
              mc := 0;
              for i in 1..n loop if (avail_g[i] & (1::bigint << (g - 1))) <> 0 then mc := mc + 1; end if; end loop;
              if mc < best_c then best_c := mc; best_g := g; end if;
            else
              -- preferisci il gioco con più giocatori liberi (condiviso tra più tavoli)
              mc := 0;
              for i in 1..n loop if (avail_g[i] & (1::bigint << (g - 1))) <> 0 then mc := mc + 1; end if; end loop;
              if -mc < best_c then best_c := -mc; best_g := g; end if;
            end if;
          end loop;
          assign_g[ti] := best_g;
          g_cnt[best_g] := g_cnt[best_g] + 1;
        end loop;
        next_av := avail_g;
        for ti in 1..m loop
          gbit := ~(1::bigint << (assign_g[ti] - 1));
          for i in off[ti]..off[ti + 1] - 1 loop next_av[cur_a[i]] := next_av[cur_a[i]] & gbit; end loop;
        end loop;
        if public.cp_futuro_ok(n, sz, rem_rounds, next_av, size_ok, next_old, ng, look_dead) then
          best_a := cur_a; best_assign := assign_g; fut_ok := true; exit;
        end if;
      end loop;
    end loop;
    -- ultimo ripiego: partizione dal backtracking puro (come cp_futuro_ok) + scelta giochi
    if not fut_ok and clock_timestamp() < look_dead then
      bt_res := public.cp_bt_t(n, sz, 1, 0::bigint, avail_g, size_ok, array_fill(0, array[n * n]), old_keys, look_dead, 0);
      if bt_res is not null and cardinality(bt_res) = n then
        next_old := old_keys;
        for ti in 1..m loop
          mask := size_ok[sz[ti]];
          for i in off[ti]..off[ti + 1] - 1 loop mask := mask & avail_g[bt_res[i]]; end loop;
          t_mask[ti] := mask;
          select array_agg(x order by x) into arr from unnest(bt_res[off[ti]:off[ti + 1] - 1]) x;
          next_old := next_old || array_to_string(arr, '|');
        end loop;
        for attempt in 0..2 loop
          assign_g := array_fill(0, array[m]);
          g_cnt := array_fill(0, array[ng]);
          for ti in 1..m loop
            best_g := 0; best_c := 999;
            for g in 1..ng loop
              if (t_mask[ti] & (1::bigint << (g - 1))) = 0 then continue; end if;
              if attempt = 0 then
                if g_cnt[g] < best_c then best_c := g_cnt[g]; best_g := g; end if;
              elsif attempt = 1 then
                mc := 0;
                for i in 1..n loop if (avail_g[i] & (1::bigint << (g - 1))) <> 0 then mc := mc + 1; end if; end loop;
                if mc < best_c then best_c := mc; best_g := g; end if;
              else
                mc := 0;
                for i in 1..n loop if (avail_g[i] & (1::bigint << (g - 1))) <> 0 then mc := mc + 1; end if; end loop;
                if -mc < best_c then best_c := -mc; best_g := g; end if;
              end if;
            end loop;
            assign_g[ti] := best_g;
            g_cnt[best_g] := g_cnt[best_g] + 1;
          end loop;
          next_av := avail_g;
          for ti in 1..m loop
            gbit := ~(1::bigint << (assign_g[ti] - 1));
            for i in off[ti]..off[ti + 1] - 1 loop next_av[bt_res[i]] := next_av[bt_res[i]] & gbit; end loop;
          end loop;
          if public.cp_futuro_ok(n, sz, rem_rounds, next_av, size_ok, next_old, ng, look_dead) then
            best_a := bt_res; best_assign := assign_g; fut_ok := true; exit;
          end if;
        end loop;
      end if;
    end if;
  end if;

  if bye is not null then
    insert into coppa_tavoli(coppa_id, turno, membri) values (p, t, array[bye]);
  end if;
  for ti in 1..m loop
    row_m := array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
    insert into coppa_tavoli(coppa_id, turno, membri, game_id) values (p, t, row_m, g_ids[best_assign[ti]]);
  end loop;
end $function$;

revoke all on function public.cp_genera_t(uuid, integer) from public, anon, authenticated, service_role;
grant execute on function public.cp_genera_t(uuid, integer) to service_role;
