-- 0021_coppa_tavoli.sql — v41.31.4
-- Coppa Antero, formato a tavoli: composizione tavoli robusta (ricerca locale multi-start +
-- backtracking esatto con bitmask e limite di tempo) e assegnazione congiunta dei giochi per
-- evitare copie contemporanee nello stesso turno quando possibile.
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
  i int; j int; k int; w int;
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
  ok_fwd boolean;
  rem_cnt int;
  min_rem int := 99;
begin
  if p_idx > m then return '{}'::int[]; end if;
  if clock_timestamp() > p_deadline or nodes > 60000 then return null; end if;

  -- taglie ancora da riempire
  for k in p_idx..m loop
    rem_mask := rem_mask | p_size_ok[p_sz[k]];
    if p_sz[k] < min_rem then min_rem := p_sz[k]; end if;
  end loop;

  -- MRV: scegli il giocatore libero con meno giochi validi per le taglie rimaste
  for i in 1..p_n loop
    if (p_used & (1::bigint << (i - 1))) = 0 then
      gmask := p_avail[i] & rem_mask;
      if gmask = 0 then return null; end if;
      -- popcount di gmask
      cnt := length(replace(gmask::bit(64)::text, '0', ''));
      if cnt < best_cnt then
        best_cnt := cnt;
        u := i;
        exit when cnt = 1;
      end if;
    end if;
  end loop;
  if u = 0 then return null; end if;

  s := p_sz[p_idx];
  -- prova i giochi validi per u e taglia s
  gmask := p_avail[u] & p_size_ok[s];
  if gmask = 0 then return null; end if;

  for g in 0..60 loop
    gbit := (1::bigint << g);
    exit when gbit > gmask;
    if (gmask & gbit) = 0 then continue; end if;

    -- raccogli candidati liberi con lo stesso gioco g, ordinati per pochi incontri con u e vicinanza in classifica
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
        arr := array[least(u, cands[a]), greatest(u, cands[a])];
        if p_opp[(u - 1) * p_n + cands[a]] > 0 then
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
          if p_opp[(u - 1) * p_n + cands[a]] > 0 and p_opp[(u - 1) * p_n + cands[b]] > 0 then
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
            if p_opp[(u - 1) * p_n + cands[a]] > 0 and p_opp[(u - 1) * p_n + cands[b]] > 0 and p_opp[(u - 1) * p_n + cands[c]] > 0 then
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
  a int[];
  best_a int[];
  best_tot numeric := 1e18;
  best_valid boolean := false;
  cur_a int[];
  cur_tot numeric;
  t_cost numeric[];
  ti int; tj int; i int; j int; k int; u int; v int;
  s1 int; s2 int;
  c1 numeric; c2 numeric; nc1 numeric; nc2 numeric;
  improved boolean;
  pass int;
  restart int;
  max_restarts int;
  deadline timestamptz;
  tmp int;
  bt_res int[];
  -- valutazione tavolo inline
  t_mask bigint[];
  eff_mask bigint[];
  untouched_mask bigint := 0;
  all_sz_mask bigint;
  u_cnt int;
  rem_rounds int;
  max_new int;
  keep_u bigint := 0;
  u_ord int[];
  sc float8[];
  assign_g int[];
  g_cnt int[];
  g_ord int[];
  t_ord int[];
  -- BFS cammini aumentanti
  g_src int; g_dst int;
  q_tab int[]; q_head int; q_tail int;
  vis_g boolean[];
  par_t int[]; -- da quale tavolo si arriva al gioco g
  par_g int[]; -- da quale gioco si arriva al tavolo k
  cur_g int; cur_t int; nxt_t int;
  found_aug boolean;
  best_g int; best_sc float8; best_c int;
  -- helper inline per costo
  mask bigint;
  s int;
  rep int;
  mn_pt numeric; mx_pt numeric; mn_i int; mx_i int;
  tkey text;
  arr int[];
  best_match int;
  mc int;
  gbit bigint;
  g int;
  gi int;
  row_m text[];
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
    -- rimuovi bye mantenendo ordine e v_pt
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

  -- mappa member_id -> indice 1..n e aggiorna inf con i
  for i in 1..n loop
    idx_map := idx_map || jsonb_build_object(ord[i], i);
    inf := jsonb_set(inf, array[ord[i], 'i'], to_jsonb(i));
  end loop;

  -- carica pool di giochi validi
  select coalesce(array_agg(x.id order by x.id), '{}') into g_ids
    from (select unnest(c.pool) gid) q join games x on x.id = q.gid;
  ng := cardinality(g_ids);
  if ng = 0 then
    raise exception 'Nessuna composizione valida (pool vuoto): aggiungi giochi al pool';
  end if;

  for k in 1..ng loop
    all_g := all_g | (1::bigint << (k - 1));
  end loop;

  for rec in
    select q.pos, coalesce(x.min_players, 1) mn, coalesce(x.max_players, 99) mx
    from unnest(g_ids) with ordinality q(gid, pos)
    join games x on x.id = q.gid
  loop
    gbit := (1::bigint << (rec.pos - 1)::int);
    for s in 2..4 loop
      if rec.mn <= s and rec.mx >= s then
        size_ok[s] := size_ok[s] | gbit;
      end if;
    end loop;
  end loop;

  avail_g := array_fill(all_g, array[n]);
  opp := array_fill(0, array[n * n]);

  -- carica storico tavoli della Coppa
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

  -- controllo rapido: ogni giocatore deve avere almeno un gioco compatibile con una delle taglie
  mask := 0;
  for ti in 1..m loop mask := mask | size_ok[sz[ti]]; end loop;
  for i in 1..n loop
    if (avail_g[i] & mask) = 0 then
      raise exception 'Nessuna composizione valida (tavoli già giocati o giochi esauriti): aggiungi almeno un gioco al pool';
    end if;
  end loop;

  deadline := clock_timestamp() + interval '2.5 seconds';
  -- Fase 1: ricerca locale multi-start (restart 0 = ordine classifica svizzero)
  max_restarts := case when m = 1 then 1 when n <= 20 then 28 else 16 end;
  for restart in 0..max_restarts - 1 loop
    exit when best_valid and restart >= 4;
    exit when clock_timestamp() > deadline;

    if restart = 0 then
      cur_a := array(select generate_series(1, n));
    else
      -- ordine pseudo-casuale deterministico
      cur_a := array(select x from generate_series(1, n) x order by md5(p::text || ':' || t || ':' || restart || ':' || x));
    end if;

    -- calcola costi iniziali dei tavoli
    t_cost := array_fill(0::numeric, array[m]);
    for ti in 1..m loop
      s := sz[ti];
      mask := size_ok[s]; rep := 0;
      mn_pt := 1e9; mx_pt := -1e9; mn_i := n + 1; mx_i := 0;
      for i in off[ti]..off[ti + 1] - 1 loop
        u := cur_a[i];
        mask := mask & avail_g[u];
        if v_pt[u] < mn_pt then mn_pt := v_pt[u]; end if;
        if v_pt[u] > mx_pt then mx_pt := v_pt[u]; end if;
        if u < mn_i then mn_i := u; end if;
        if u > mx_i then mx_i := u; end if;
        for j in i + 1..off[ti + 1] - 1 loop
          rep := rep + opp[(u - 1) * n + cur_a[j]];
        end loop;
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

    -- scambi fra tavoli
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
              -- ricalcola costo ti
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
              -- ricalcola costo tj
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
      best_tot := cur_tot;
      best_a := cur_a;
      best_valid := (cur_tot < 1e7);
    end if;
  end loop;

  -- Fase 2: se la ricerca locale non ha trovato una soluzione valida, backtracking esatto con limite di tempo
  if not best_valid and clock_timestamp() < deadline then
    bt_res := public.cp_bt_t(n, sz, 1, 0::bigint, avail_g, size_ok, opp, old_keys, deadline, 0);
    if bt_res is not null and cardinality(bt_res) = n then
      cur_a := bt_res;
      -- rifinitura locale solo su mosse valide per migliorare abbinamento e avversari ripetuti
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
                if mask = 0 then
                  tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue;
                end if;
                if rep >= (s1 * (s1 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[ti]:off[ti + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then
                    tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue;
                  end if;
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
                if mask = 0 then
                  tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue;
                end if;
                if rep >= (s2 * (s2 - 1)) / 2 then
                  select array_agg(x order by x) into arr from unnest(cur_a[off[tj]:off[tj + 1] - 1]) x;
                  if array_to_string(arr, '|') = any(old_keys) then
                    tmp := cur_a[i]; cur_a[i] := cur_a[j]; cur_a[j] := tmp; continue;
                  end if;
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
      best_a := cur_a;
      best_valid := true;
    end if;
  end if;

  if not best_valid then
    raise exception 'Nessuna composizione valida (tavoli già giocati o giochi esauriti): aggiungi almeno un gioco al pool';
  end if;

  -- Fase 3: assegnazione congiunta dei giochi ai tavoli (minimizza copie contemporanee + qualità cp_gioco_t)
  t_mask := array_fill(0::bigint, array[m]);
  for ti in 1..m loop
    mask := size_ok[sz[ti]];
    for i in off[ti]..off[ti + 1] - 1 loop mask := mask & avail_g[best_a[i]]; end loop;
    t_mask[ti] := mask;
  end loop;

  -- calcola punteggio cp_gioco_t per ogni coppia (tavolo, gioco valido)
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

  -- Riserva di giochi intatti per i turni futuri (impedisce che i primi turni blocchino il 4° turno)
  all_sz_mask := all_g;
  for ti in 1..m loop all_sz_mask := all_sz_mask & size_ok[sz[ti]]; end loop;
  untouched_mask := all_sz_mask;
  for i in 1..n loop untouched_mask := untouched_mask & avail_g[i]; end loop;
  u_cnt := length(replace(untouched_mask::bit(64)::text, '0', ''));
  rem_rounds := greatest(0, c.turni - t);
  eff_mask := t_mask;
  if m = 2 and rem_rounds > 0 and u_cnt > 0 then
    max_new := greatest(1, u_cnt - rem_rounds);
    if max_new < u_cnt then
      -- scegli i max_new giochi intatti con il miglior punteggio complessivo ai tavoli di questo turno
      u_ord := array(
        select gs.idx from generate_series(1, ng) gs(idx)
        where (untouched_mask & (1::bigint << (gs.idx - 1))) <> 0
        order by (select sum(sc[(tk - 1) * ng + gs.idx]) from generate_series(1, m) tk) desc, gs.idx
      );
      for i in 1..max_new loop
        keep_u := keep_u | (1::bigint << (u_ord[i] - 1));
      end loop;
      for ti in 1..m loop
        eff_mask[ti] := (t_mask[ti] & ~untouched_mask) | (t_mask[ti] & keep_u);
        if eff_mask[ti] = 0 then eff_mask[ti] := t_mask[ti]; end if;
      end loop;
    end if;
  end if;

  -- ordine MRV dei tavoli (meno giochi validi prima)
  t_ord := array(
    select gs.idx from generate_series(1, m) gs(idx)
    order by length(replace(eff_mask[gs.idx]::bit(64)::text, '0', '')), gs.idx
  );
  assign_g := array_fill(0, array[m]);
  g_cnt := array_fill(0, array[ng]);

  -- assegnazione iniziale greedy (minimo conteggio, poi miglior punteggio)
  foreach ti in array t_ord loop
    best_g := 0; best_c := 999; best_sc := -1e18;
    for g in 1..ng loop
      if (eff_mask[ti] & (1::bigint << (g - 1))) = 0 then continue; end if;
      if g_cnt[g] < best_c or (g_cnt[g] = best_c and sc[(ti - 1) * ng + g] > best_sc) then
        best_c := g_cnt[g]; best_sc := sc[(ti - 1) * ng + g]; best_g := g;
      end if;
    end loop;
    assign_g[ti] := best_g;
    g_cnt[best_g] := g_cnt[best_g] + 1;
  end loop;

  -- ottimizzazione esatta con cammini aumentanti BFS: minimizza globalmente max(cnt) e somma cnt*(cnt-1)/2
  loop
    found_aug := false;
    -- prova giochi con conteggio >= 2 dal più carico al meno carico
    g_ord := array(select gs.idx from generate_series(1, ng) gs(idx) where g_cnt[gs.idx] >= 2 order by g_cnt[gs.idx] desc, gs.idx);
    foreach g_src in array coalesce(g_ord, '{}') loop
      vis_g := array_fill(false, array[ng]);
      par_t := array_fill(0, array[ng]);
      par_g := array_fill(0, array[m]);
      q_tab := '{}'; q_head := 1; q_tail := 0;
      vis_g[g_src] := true;
      for ti in 1..m loop
        if assign_g[ti] = g_src then
          q_tail := q_tail + 1; q_tab[q_tail] := ti; par_g[ti] := g_src;
        end if;
      end loop;
      g_dst := 0;
      while q_head <= q_tail and g_dst = 0 loop
        cur_t := q_tab[q_head]; q_head := q_head + 1;
        for g in 1..ng loop
          if vis_g[g] or (eff_mask[cur_t] & (1::bigint << (g - 1))) = 0 then continue; end if;
          vis_g[g] := true; par_t[g] := cur_t;
          if g_cnt[g] <= g_cnt[g_src] - 2 then
            g_dst := g; exit;
          end if;
          for nxt_t in 1..m loop
            if assign_g[nxt_t] = g then
              q_tail := q_tail + 1; q_tab[q_tail] := nxt_t; par_g[nxt_t] := g;
            end if;
          end loop;
        end loop;
      end loop;
      if g_dst > 0 then
        -- applica il cammino aumentante da g_dst indietro fino a g_src
        cur_g := g_dst;
        g_cnt[g_dst] := g_cnt[g_dst] + 1;
        while cur_g <> g_src loop
          cur_t := par_t[cur_g];
          assign_g[cur_t] := cur_g;
          cur_g := par_g[cur_t];
        end loop;
        g_cnt[g_src] := g_cnt[g_src] - 1;
        found_aug := true;
        exit;
      end if;
    end loop;
    exit when not found_aug;
  end loop;

  -- rifinitura punteggio sc senza mai peggiorare le copie contemporanee
  for ti in 1..m loop
    cur_g := assign_g[ti];
    best_g := cur_g; best_sc := sc[(ti - 1) * ng + cur_g];
    for g in 1..ng loop
      if g <> cur_g and (eff_mask[ti] & (1::bigint << (g - 1))) <> 0
         and g_cnt[g] + 1 = g_cnt[cur_g] and sc[(ti - 1) * ng + g] > best_sc then
        best_g := g; best_sc := sc[(ti - 1) * ng + g];
      end if;
    end loop;
    if best_g <> cur_g then
      g_cnt[cur_g] := g_cnt[cur_g] - 1;
      g_cnt[best_g] := g_cnt[best_g] + 1;
      assign_g[ti] := best_g;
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

  if bye is not null then
    insert into coppa_tavoli(coppa_id, turno, membri) values (p, t, array[bye]);
  end if;
  for ti in 1..m loop
    row_m := array(select ord[best_a[gs.idx]] from generate_series(off[ti], off[ti + 1] - 1) gs(idx));
    insert into coppa_tavoli(coppa_id, turno, membri, game_id) values (p, t, row_m, g_ids[assign_g[ti]]);
  end loop;
end $function$;

revoke all on function public.cp_genera_t(uuid, integer) from public, anon, authenticated, service_role;
grant execute on function public.cp_genera_t(uuid, integer) to service_role;
