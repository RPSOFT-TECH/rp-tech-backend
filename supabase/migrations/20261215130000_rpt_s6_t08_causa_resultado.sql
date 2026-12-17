-- =========================================================
-- RPT-S6-T08: causa y resultado del reporte (reemplaza T09 y T10 del Sprint 5).
--
--   1. Catálogo de causas por empresa, que el Gerente edita. Lista inicial
--      del Sprint 6 (la definitiva la entrega el coordinador).
--   2. reportes.causa_id: el técnico la elige mientras el reporte está
--      abierto; cerrar_reporte la exige (también en la conformidad remota,
--      que cierra con la misma función).
--   3. Resultado Resuelto, Parcial o Pendiente. Con Parcial el caso pasa a
--      Atendido y la limitación (requerimiento) se ve en la posventa.
--
-- Agrega tabla y columna; amplía los valores de resultado; cambia
-- cerrar_reporte (mismo texto de 20261103100000 salvo lo marcado "S6-T08").
-- =========================================================

create table public.causas (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null check (char_length(btrim(nombre)) between 2 and 80),
  orden           integer not null default 100,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint causas_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger causas_actualizado_en
  before update on public.causas
  for each row execute function public.tocar_actualizado_en();

-- Leen todos los de la empresa; el Gerente (y el superadmin) la editan.
select public.aplicar_rls_catalogo('causas');

create or replace function public.crear_causas_iniciales(p_empresa uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.causas (empresa_id, nombre, orden)
  select p_empresa, x.nombre, x.orden
  from (values
    ('Falta de uso', 1), ('Falta de mantenimiento o limpieza', 2), ('Tinta no original o incompatible', 3),
    ('Desgaste normal de una pieza', 4), ('Mala manipulación del operador', 5), ('Configuración incorrecta', 6),
    ('Problema eléctrico', 7), ('Pieza defectuosa de fábrica', 8), ('Ambiente (humedad, calor o polvo)', 9),
    ('Material inadecuado', 10), ('Golpe o traslado', 11), ('No se pudo determinar', 12), ('Otra', 13)
  ) as x(nombre, orden)
  on conflict (empresa_id, nombre) do nothing;
$$;
revoke execute on function public.crear_causas_iniciales(uuid) from public, anon, authenticated;

create or replace function public.empresas_crear_causas_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_causas_iniciales(new.id);
  return new;
end;
$$;
revoke execute on function public.empresas_crear_causas_trg() from public, anon, authenticated;

create trigger empresas_crear_causas
  after insert on public.empresas
  for each row execute function public.empresas_crear_causas_trg();

select public.crear_causas_iniciales(id) from public.empresas;

-- ---------------------------------------------------------
-- Causa en el reporte
-- ---------------------------------------------------------
alter table public.reportes add column causa_id uuid references public.causas (id);

create or replace function public.reportes_validar_causa()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.causa_id is not null
     and not exists (select 1 from public.causas c where c.id = new.causa_id and c.empresa_id = new.empresa_id) then
    raise exception 'La causa no es de la empresa' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke execute on function public.reportes_validar_causa() from public, anon, authenticated;

create trigger reportes_validar_causa
  before insert or update of causa_id on public.reportes
  for each row execute function public.reportes_validar_causa();

-- ---------------------------------------------------------
-- Resultado: Resuelto, Parcial o Pendiente
-- ---------------------------------------------------------
alter table public.reportes drop constraint reportes_resultado_check;
alter table public.reportes add constraint reportes_resultado_check
  check (resultado in ('resuelto', 'parcial', 'pendiente'));
alter table public.conformidades_remotas drop constraint conformidades_remotas_resultado_check;
alter table public.conformidades_remotas add constraint conformidades_remotas_resultado_check
  check (resultado in ('resuelto', 'parcial', 'pendiente'));

create or replace function public.cerrar_reporte(
  p_reporte uuid, p_resultado text, p_requerimiento text default null, p_hora_salida timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r       public.reportes;
  v_salida  timestamptz;
  v_remota  boolean;
  v_faltan  text[] := '{}';
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or v_r.tecnico_id <> auth.uid() or not public.tiene_rol('tecnico') then
    raise exception 'Solo el técnico asignado puede cerrar el reporte' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte ya está cerrado';
  end if;
  if v_r.hora_llegada is null then
    raise exception 'Registra tu llegada antes de cerrar el reporte';
  end if;
  if coalesce(btrim(v_r.procedimiento), '') = '' or coalesce(btrim(v_r.conclusion), '') = '' then
    raise exception 'Completa el procedimiento y la conclusión';
  end if;
  if length(btrim(v_r.procedimiento)) < 20 then
    raise exception 'Describe el procedimiento con más detalle (mínimo 20 caracteres)';
  end if;
  -- S6-T08: Parcial, y la causa es obligatoria.
  if p_resultado is null or p_resultado not in ('resuelto', 'parcial', 'pendiente') then
    raise exception 'El resultado debe ser Resuelto, Parcial o Pendiente';
  end if;
  if p_resultado = 'pendiente' and coalesce(btrim(p_requerimiento), '') = '' then
    raise exception 'Indica qué se requiere para continuar';
  end if;
  if p_resultado = 'parcial' and coalesce(btrim(p_requerimiento), '') = '' then
    raise exception 'Indica la limitación que queda';
  end if;


  select coalesce(m.remota, false) into v_remota
  from public.casos c left join public.modalidades m on m.id = c.modalidad_id
  where c.id = v_r.caso_id;

  -- Revisión inicial: se juntan todos los que faltan en un solo mensaje.
  if v_r.estado_equipo is null then v_faltan := array_append(v_faltan, 'estado del equipo'); end if;
  if v_r.estado_cabezales is null then v_faltan := array_append(v_faltan, 'estado de los cabezales'); end if;
  if coalesce(btrim(v_r.tinta), '') = '' then v_faltan := array_append(v_faltan, 'tinta'); end if;
  if not v_remota then
    if v_r.limpieza is null then v_faltan := array_append(v_faltan, 'limpieza del equipo'); end if;
    if v_r.sistema_proteccion is null then
      v_faltan := array_append(v_faltan, 'sistema de protección');
    elsif v_r.sistema_proteccion = 'otro' and coalesce(btrim(v_r.sistema_proteccion_otro), '') = '' then
      v_faltan := array_append(v_faltan, 'cuál sistema de protección');
    end if;
    if v_r.voltaje_ln is null or v_r.voltaje_lt is null or v_r.voltaje_nt is null then
      v_faltan := array_append(v_faltan, 'voltajes L+N, L+T y N+T');
    end if;
  end if;
  if cardinality(v_faltan) > 0 then
    raise exception 'Completa la revisión inicial: %', array_to_string(v_faltan, ', ');
  end if;

  if not v_remota then
    if not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_ingreso')
       or not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_salida') then
      raise exception 'Falta al menos una foto de ingreso y una de salida';
    end if;
    if coalesce(btrim(v_r.nombre_operador_firma), '') = '' or v_r.firma_operador is null
       or coalesce(btrim(v_r.nombre_cliente_firma), '') = '' or v_r.firma_cliente is null then
      raise exception 'Faltan las firmas del operador y del cliente';
    end if;
  end if;

  -- S6-T08: la causa es obligatoria (después de las validaciones de siempre).
  if v_r.causa_id is null then
    raise exception 'Elige la causa de la falla';
  end if;

  v_salida := coalesce(p_hora_salida, now());
  if v_salida < v_r.hora_llegada or v_salida > now() then
    raise exception 'La hora de salida debe estar entre la llegada y ahora';
  end if;

  perform public.flujo(true, format('Reporte %s cerrado: %s%s', v_r.numero,
                                    case p_resultado when 'resuelto' then 'Resuelto' when 'parcial' then 'Parcial' else 'Pendiente' end,
                                    case p_resultado when 'pendiente' then '. Se requiere: ' || btrim(p_requerimiento)
                                                     when 'parcial' then '. Limitación: ' || btrim(p_requerimiento) else '' end));
  update public.reportes
  set resultado     = p_resultado,
      requerimiento = nullif(btrim(p_requerimiento), ''),
      hora_salida   = v_salida,
      cerrado       = true,
      cerrado_en    = now(),
      cerrado_por   = auth.uid()
  where id = p_reporte;
  update public.casos
  -- Parcial: el caso queda Atendido y la limitación se ve en la posventa.
  set estado = case when p_resultado in ('resuelto', 'parcial') then 'atendido' else 'por_programar' end
  where id = v_r.caso_id;
  perform public.flujo(false);
end;
$$;

