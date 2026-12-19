-- =========================================================
-- RPT-S4: inventario de repuestos
--
-- Decisiones (19/12/2026, con el líder del proyecto):
--   - Stock y precio de venta en el catálogo de repuestos.
--   - El stock solo cambia con movimientos: ingreso (compra), ajuste
--     (conteo físico) y salida por reporte. Cada uno queda registrado.
--   - Al CERRAR el reporte se descuentan los repuestos de tipo Venta y
--     Garantía. Descarte es la pieza vieja que se retira: no descuenta.
--   - Si no alcanza, se descuenta igual y el stock queda negativo: no se
--     frena un servicio en el campo. La oficina lo ve y lo corrige.
--   - Ingresos, ajustes y precio: Gerente, Coordinador y superadmin.
--   - El técnico ve el stock (para el aviso), no los movimientos.
-- Esta migración solo agrega: no borra datos.
-- =========================================================

alter table public.repuestos
  add column stock        numeric not null default 0,
  add column precio_venta numeric(12, 2) check (precio_venta is null or precio_venta >= 0);

comment on column public.repuestos.stock is
  'Unidades en almacén. Solo cambia con repuesto_movimiento y al cerrar reportes; puede quedar negativo.';
comment on column public.repuestos.precio_venta is 'Precio de venta por unidad (opcional).';

create table public.repuesto_movimientos (
  id                uuid primary key default gen_random_uuid(),
  empresa_id        uuid not null references public.empresas (id),
  repuesto_id       uuid not null references public.repuestos (id) on delete cascade,
  tipo              text not null check (tipo in ('ingreso', 'ajuste', 'salida_reporte')),
  -- Cambio en el stock: positivo suma, negativo resta.
  cantidad          numeric not null,
  stock_resultante  numeric not null,
  reporte_id        uuid references public.reportes (id) on delete set null,
  nota              text check (nota is null or length(nota) <= 300),
  creado_por        uuid references public.perfiles (id) on delete set null,
  creado_en         timestamptz not null default now()
);

create index repuesto_movimientos_repuesto_idx on public.repuesto_movimientos (repuesto_id, creado_en desc);
create index repuesto_movimientos_reporte_idx on public.repuesto_movimientos (reporte_id);
-- Un reporte descuenta cada repuesto una sola vez.
create unique index repuesto_movimientos_salida_key
  on public.repuesto_movimientos (reporte_id, repuesto_id) where tipo = 'salida_reporte';

alter table public.repuesto_movimientos enable row level security;
revoke all on public.repuesto_movimientos from anon;
revoke insert, update, delete, truncate on public.repuesto_movimientos from authenticated;
grant select on public.repuesto_movimientos to authenticated;

create or replace function public.puede_mover_stock(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.puede_ver_empresa(p_empresa)
    and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador'))
$$;
revoke execute on function public.puede_mover_stock(uuid) from public, anon;
grant execute on function public.puede_mover_stock(uuid) to authenticated;

create policy repuesto_movimientos_leer on public.repuesto_movimientos
  for select to authenticated using (public.puede_mover_stock(empresa_id));

-- ---------------------------------------------------------
-- El stock no se cambia directo (ni el Gerente desde el catálogo).
-- ---------------------------------------------------------
create or replace function public.repuestos_stock_protegido()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if coalesce(current_setting('rptech.moviendo_stock', true), '') = 'si' then
    return new;
  end if;
  -- Un repuesto nuevo empieza en 0; el stock inicial se carga con un ingreso.
  if tg_op = 'INSERT' and new.stock <> 0 then
    raise exception 'El stock inicial se carga con un ingreso' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and new.stock is distinct from old.stock then
    raise exception 'El stock solo cambia con un ingreso, un ajuste o al cerrar un reporte' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger repuestos_stock_protegido
  before insert or update of stock on public.repuestos
  for each row execute function public.repuestos_stock_protegido();

-- ---------------------------------------------------------
-- repuesto_movimiento(repuesto, 'ingreso' | 'ajuste', cantidad, nota)
--   ingreso: suma la cantidad (> 0).
--   ajuste:  deja el stock en la cantidad contada (>= 0).
-- Devuelve el stock resultante.
-- ---------------------------------------------------------
create or replace function public.repuesto_movimiento(p_repuesto uuid, p_tipo text, p_cantidad numeric, p_nota text default null)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.repuestos;
  v_cambio numeric;
begin
  select * into v_r from public.repuestos where id = p_repuesto for update;
  if v_r.id is null then
    raise exception 'Repuesto no encontrado' using errcode = 'P0002';
  end if;
  if not public.puede_mover_stock(v_r.empresa_id) then
    raise exception 'Solo el Gerente o el Coordinador de la empresa mueven el stock' using errcode = '42501';
  end if;
  if p_tipo not in ('ingreso', 'ajuste') then
    raise exception 'El movimiento debe ser ingreso o ajuste' using errcode = '22023';
  end if;
  if p_cantidad is null then
    raise exception 'Indica la cantidad' using errcode = '22023';
  end if;
  if p_tipo = 'ingreso' and p_cantidad <= 0 then
    raise exception 'Un ingreso debe ser mayor que cero' using errcode = '22023';
  end if;
  if p_tipo = 'ajuste' and p_cantidad < 0 then
    raise exception 'El stock contado no puede ser negativo' using errcode = '22023';
  end if;

  v_cambio := case p_tipo when 'ingreso' then p_cantidad else p_cantidad - v_r.stock end;
  if v_cambio = 0 then
    return v_r.stock;
  end if;

  perform set_config('rptech.moviendo_stock', 'si', true);
  update public.repuestos set stock = stock + v_cambio where id = p_repuesto returning * into v_r;
  perform set_config('rptech.moviendo_stock', '', true);

  insert into public.repuesto_movimientos (empresa_id, repuesto_id, tipo, cantidad, stock_resultante, nota, creado_por)
  values (v_r.empresa_id, p_repuesto, p_tipo, v_cambio, v_r.stock, nullif(btrim(coalesce(p_nota, '')), ''), auth.uid());
  return v_r.stock;
end;
$$;
revoke execute on function public.repuesto_movimiento(uuid, text, numeric, text) from public, anon;
grant execute on function public.repuesto_movimiento(uuid, text, numeric, text) to authenticated;

-- Precio de venta (el Coordinador no edita el resto del catálogo).
create or replace function public.repuesto_precio(p_repuesto uuid, p_precio numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid;
begin
  select empresa_id into v_empresa from public.repuestos where id = p_repuesto;
  if v_empresa is null then
    raise exception 'Repuesto no encontrado' using errcode = 'P0002';
  end if;
  if not public.puede_mover_stock(v_empresa) then
    raise exception 'Solo el Gerente o el Coordinador de la empresa cambian el precio' using errcode = '42501';
  end if;
  if p_precio is not null and p_precio < 0 then
    raise exception 'El precio no puede ser negativo' using errcode = '22023';
  end if;
  update public.repuestos set precio_venta = round(p_precio, 2) where id = p_repuesto;
end;
$$;
revoke execute on function public.repuesto_precio(uuid, numeric) from public, anon;
grant execute on function public.repuesto_precio(uuid, numeric) to authenticated;

-- ---------------------------------------------------------
-- Al cerrar el reporte: salida de Venta y Garantía.
-- Si la fila no tiene repuesto_id, se busca el repuesto por su código
-- en el catálogo de la empresa. Lo escrito a mano sin código no descuenta.
-- ---------------------------------------------------------
create or replace function public.reporte_descontar_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fila record;
  v_stock numeric;
begin
  perform set_config('rptech.moviendo_stock', 'si', true);
  for v_fila in
    select coalesce(rr.repuesto_id, cat.id) as repuesto_id, sum(rr.cantidad) as cantidad
    from public.reporte_repuestos rr
    left join public.repuestos cat
      on rr.repuesto_id is null and cat.empresa_id = new.empresa_id
     and upper(btrim(cat.codigo)) = upper(btrim(rr.codigo)) and upper(btrim(rr.codigo)) <> 'MANUAL'
    where rr.reporte_id = new.id and rr.tipo in ('venta', 'garantia')
      and coalesce(rr.repuesto_id, cat.id) is not null
    group by 1
  loop
    if exists (select 1 from public.repuesto_movimientos m
               where m.reporte_id = new.id and m.repuesto_id = v_fila.repuesto_id and m.tipo = 'salida_reporte') then
      continue;
    end if;
    update public.repuestos set stock = stock - v_fila.cantidad where id = v_fila.repuesto_id returning stock into v_stock;
    insert into public.repuesto_movimientos (empresa_id, repuesto_id, tipo, cantidad, stock_resultante, reporte_id, nota, creado_por)
    values (new.empresa_id, v_fila.repuesto_id, 'salida_reporte', -v_fila.cantidad, v_stock, new.id,
            'Reporte ' || coalesce(new.numero::text, ''), auth.uid());
  end loop;
  perform set_config('rptech.moviendo_stock', '', true);
  return null;
end;
$$;

create trigger reportes_descontar_stock
  after update of cerrado on public.reportes
  for each row when (old.cerrado is distinct from true and new.cerrado = true)
  execute function public.reporte_descontar_stock();
