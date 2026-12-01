-- =========================================================
-- RPT-S4-T01: catálogos del Sprint 4.
--
-- Solo agrega o renombra: no borra filas. Los valores viejos se
-- renombran en el mismo registro (conservan su id), así los casos
-- ya registrados muestran el valor nuevo sin tocar cada caso:
--   Mantenimiento               -> Mantenimiento general
--   Capacitación                -> Entrenamiento técnico
--   Garantía de soporte técnico -> Garantía por insumos
--   Presencial                  -> En el local del cliente
--   En taller                   -> En nuestro local
-- Si una empresa ya tuviera el nombre nuevo, el viejo solo se
-- desactiva (no se puede renombrar por la clave única) y sus casos
-- antiguos siguen mostrando el nombre viejo. No se reapuntan porque
-- los casos cerrados no admiten cambios; en producción no existe ese
-- caso al aplicar esta migración.
-- El orden de modos y atención se fija al del Sprint 4 (Facturado
-- primero), aunque el Gerente lo hubiera cambiado.
-- Los valores que ya no van ("Otro" en cabezales) se desactivan:
-- los equipos que los usan siguen siendo válidos.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Renombrar y desactivar en todas las empresas
-- ---------------------------------------------------------
create or replace function pg_temp.renombrar(p_tabla text, p_viejo text, p_nuevo text)
returns void language plpgsql as $$
begin
  execute format(
    'update public.%I v set nombre = %L
      where v.nombre = %L
        and not exists (select 1 from public.%I n where n.empresa_id = v.empresa_id and n.nombre = %L)',
    p_tabla, p_nuevo, p_viejo, p_tabla, p_nuevo);
  execute format('update public.%I set activo = false where nombre = %L', p_tabla, p_viejo);
end;
$$;

select pg_temp.renombrar('tipos_servicio', 'Mantenimiento', 'Mantenimiento general');
select pg_temp.renombrar('tipos_servicio', 'Capacitación', 'Entrenamiento técnico');
select pg_temp.renombrar('modos_servicio', 'Garantía de soporte técnico', 'Garantía por insumos');
select pg_temp.renombrar('modalidades', 'Presencial', 'En el local del cliente');
select pg_temp.renombrar('modalidades', 'En taller', 'En nuestro local');

update public.modos_servicio set orden = case nombre
  when 'Facturado' then 1 when 'Garantía del equipo' then 2 when 'Garantía por insumos' then 3 else orden end;
update public.modalidades set orden = case nombre
  when 'En el local del cliente' then 1 when 'En nuestro local' then 2 when 'Remoto' then 3 else orden end;

update public.modelos_cabezal set activo = false where nombre = 'Otro';

-- La sugerencia de modo busca el modo por su nombre: se actualiza
-- al nombre nuevo, o dejaría de sugerir la garantía por insumos.
CREATE OR REPLACE FUNCTION public.sugerir_modo_servicio(p_equipo uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid;
  v_inst     date;
  v_soporte  boolean;
  v_meses    integer;
  v_nombre   text;
begin
  select e.empresa_id, e.fecha_instalacion, c.soporte_vigente
    into v_empresa, v_inst, v_soporte
  from public.equipos e
  join public.clientes c on c.id = e.cliente_id
  where e.id = p_equipo;

  v_meses := (public.parametro(v_empresa, 'garantia_meses') #>> '{}')::integer;

  if v_inst is not null
     and v_inst > ((now() at time zone 'America/Lima')::date - make_interval(months => v_meses)) then
    v_nombre := 'Garantía del equipo';
  elsif v_soporte then
    v_nombre := 'Garantía por insumos';  -- RPT-S4-T01: antes "Garantía de soporte técnico"
  else
    v_nombre := 'Facturado';
  end if;

  return (select m.id from public.modos_servicio m where m.empresa_id = v_empresa and m.nombre = v_nombre);
end;
$function$;

-- ---------------------------------------------------------
-- 2. Catálogo de tinta (la tinta de terceros anula la garantía)
-- ---------------------------------------------------------
create table public.tintas (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint tintas_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger tintas_actualizado_en
  before update on public.tintas
  for each row execute function public.tocar_actualizado_en();

-- Mismas reglas que los demás catálogos: todos leen los de su empresa,
-- solo el Gerente o el Superadministrador los cambian.
select public.aplicar_rls_catalogo('tintas');

insert into public.tintas (empresa_id, nombre, orden)
select e.id, v.nombre, v.orden
from public.empresas e
cross join (values ('Original', 1), ('De terceros', 2), ('No se sabe', 3)) as v(nombre, orden)
on conflict (empresa_id, nombre) do nothing;

-- ---------------------------------------------------------
-- 3. El canal pasa a opcional (se quita del formulario).
-- La columna se mantiene para no perder el dato de los casos ya
-- registrados.
-- ---------------------------------------------------------
alter table public.casos alter column canal_id drop not null;

CREATE OR REPLACE FUNCTION public.casos_preparar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'INSERT' then
    -- La empresa es siempre la del cliente.
    new.empresa_id := coalesce((select c.empresa_id from public.clientes c where c.id = new.cliente_id), new.empresa_id);
    new.creado_por := coalesce(auth.uid(), new.creado_por);
    new.estado     := 'por_programar';
    new.motivo_espera_id := null;
    new.reaperturas := 0;
    new.cerrado_por := null; new.cerrado_en := null;
    new.anulado_por := null; new.anulado_en := null; new.motivo_anulacion := null;
  else
    -- Estos datos no cambian después de crear el caso.
    new.empresa_id     := old.empresa_id;
    new.numero         := old.numero;
    new.creado_por     := old.creado_por;
    new.creado_en      := old.creado_en;
    new.cliente_id     := old.cliente_id;
    new.caso_origen_id := old.caso_origen_id;
  end if;

  if not exists (select 1 from public.sedes s where s.id = new.sede_id and s.cliente_id = new.cliente_id) then
    raise exception 'La sede no pertenece al cliente';
  end if;
  if not exists (select 1 from public.contactos c where c.id = new.contacto_id and c.cliente_id = new.cliente_id) then
    raise exception 'El contacto no pertenece al cliente';
  end if;
  if not exists (select 1 from public.equipos e where e.id = new.equipo_id and e.cliente_id = new.cliente_id) then
    raise exception 'El equipo no pertenece al cliente';
  end if;
  -- RPT-S4-T01: el canal es opcional; solo se valida si viene.
  if (new.canal_id is not null and not exists (select 1 from public.canales x where x.id = new.canal_id and x.empresa_id = new.empresa_id))
     or not exists (select 1 from public.tipos_servicio x where x.id = new.tipo_servicio_id and x.empresa_id = new.empresa_id)
     or not exists (select 1 from public.modalidades x where x.id = new.modalidad_id and x.empresa_id = new.empresa_id)
     or not exists (select 1 from public.modos_servicio x where x.id = new.modo_servicio_id and x.empresa_id = new.empresa_id) then
    raise exception 'Hay valores de catálogo que no pertenecen a la empresa';
  end if;
  if tg_op = 'INSERT' and new.caso_origen_id is not null and not exists (
    select 1 from public.casos o
    where o.id = new.caso_origen_id and o.empresa_id = new.empresa_id and o.cliente_id = new.cliente_id
  ) then
    raise exception 'El caso de origen debe ser del mismo cliente';
  end if;

  if tg_op = 'INSERT' or new.equipo_id is distinct from old.equipo_id then
    new.modo_sugerido_id := public.sugerir_modo_servicio(new.equipo_id);
  else
    new.modo_sugerido_id := old.modo_sugerido_id;
  end if;

  if tg_op = 'INSERT' then
    new.numero := public.siguiente_numero(new.empresa_id, 'caso');
  end if;

  return new;
end;
$function$;

-- Un caso sin canal también debe aparecer en la lista.
create or replace view public.casos_lista with (security_invoker = true) as
SELECT c.id,
    c.empresa_id,
    c.numero,
    c.estado,
    c.creado_en,
    ca.nombre AS canal,
    c.cliente_id,
    cl.razon_social AS cliente,
    cl.ruc,
    c.sede_id,
    s.nombre AS sede,
    s.distrito,
    c.equipo_id,
    e.numero_serie,
    e.modelo AS equipo_modelo,
    c.tipo_servicio_id,
    ts.nombre AS tipo_servicio,
    c.modalidad_id,
    mo.nombre AS modalidad,
    ms.nombre AS modo_servicio,
    me.nombre AS motivo_espera,
    c.motivo_anulacion,
    c.caso_origen_id,
    c.reaperturas,
    c.cerrado_en,
    uv.tecnico_id,
    uv.tecnico,
    uv.tecnico_adjunto,
    uv.fecha_programada,
    uv.hora_programada,
    COALESCE(uv.numero_visita, 0) AS visitas,
    ( SELECT string_agg(r.numero, ' '::text ORDER BY r.numero_visita) AS string_agg
           FROM reportes r
          WHERE r.caso_id = c.id) AS reportes_numeros,
    c.estado = 'atendido'::text AS pendiente_posventa
   FROM casos c
     LEFT JOIN canales ca ON ca.id = c.canal_id
     JOIN clientes cl ON cl.id = c.cliente_id
     JOIN sedes s ON s.id = c.sede_id
     JOIN equipos e ON e.id = c.equipo_id
     JOIN tipos_servicio ts ON ts.id = c.tipo_servicio_id
     JOIN modalidades mo ON mo.id = c.modalidad_id
     JOIN modos_servicio ms ON ms.id = c.modo_servicio_id
     LEFT JOIN motivos_espera me ON me.id = c.motivo_espera_id
     LEFT JOIN LATERAL ( SELECT r.tecnico_id,
            p.nombre_completo AS tecnico,
            pa.nombre_completo AS tecnico_adjunto,
            r.fecha_programada,
            r.hora_programada,
            r.numero_visita
           FROM reportes r
             LEFT JOIN perfiles p ON p.id = r.tecnico_id
             LEFT JOIN perfiles pa ON pa.id = r.tecnico_adjunto_id
          WHERE r.caso_id = c.id
          ORDER BY r.numero_visita DESC
         LIMIT 1) uv ON true;

-- ---------------------------------------------------------
-- 4. Las empresas nuevas nacen con los valores del Sprint 4
-- ---------------------------------------------------------
CREATE OR REPLACE FUNCTION public.crear_catalogos_iniciales(p_empresa_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.tipos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Inspección y diagnóstico', 1),
    (p_empresa_id, 'Instalación', 2),
    (p_empresa_id, 'Mantenimiento general', 3),
    (p_empresa_id, 'Entrenamiento técnico', 4),
    (p_empresa_id, 'Perfilación de color', 5)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Facturado', 1),
    (p_empresa_id, 'Garantía del equipo', 2),
    (p_empresa_id, 'Garantía por insumos', 3)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modalidades (empresa_id, nombre, orden) values
    (p_empresa_id, 'En el local del cliente', 1),
    (p_empresa_id, 'En nuestro local', 2),
    (p_empresa_id, 'Remoto', 3)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.canales (empresa_id, nombre, orden) values
    (p_empresa_id, 'Llamada', 1),
    (p_empresa_id, 'WhatsApp', 2)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.lineas_maquina (empresa_id, nombre, orden) values
    (p_empresa_id, 'Sublimación', 1),
    (p_empresa_id, 'DTF', 2),
    (p_empresa_id, 'DTF UV', 3),
    (p_empresa_id, 'Calandra', 4),
    (p_empresa_id, 'UV cama plana', 5),
    (p_empresa_id, 'Ecosolvente', 6),
    (p_empresa_id, 'Láser', 7),
    (p_empresa_id, 'Láser textil', 8)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modelos_cabezal (empresa_id, nombre, orden) values
    (p_empresa_id, 'Epson i3200', 1),
    (p_empresa_id, 'Epson i1600', 2),
    (p_empresa_id, 'Epson 4720', 3),
    (p_empresa_id, 'Epson DX5', 4),
    (p_empresa_id, 'Epson DX7', 5),
    (p_empresa_id, 'Epson XP600', 6),
    (p_empresa_id, 'Epson TX800', 7),
    (p_empresa_id, 'Konica 512i', 8)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.motivos_espera (empresa_id, nombre, orden) values
    (p_empresa_id, 'Pieza o repuesto', 1),
    (p_empresa_id, 'Aprobación de cotización', 2),
    (p_empresa_id, 'Reprogramación del cliente', 3),
    (p_empresa_id, 'Continúa otro día', 4),
    (p_empresa_id, 'Otro', 5)
  on conflict (empresa_id, nombre) do nothing;

  perform public.crear_repuestos_iniciales(p_empresa_id);

  -- RPT-S4-T01: catálogo de tinta.
  insert into public.tintas (empresa_id, nombre, orden) values
    (p_empresa_id, 'Original', 1),
    (p_empresa_id, 'De terceros', 2),
    (p_empresa_id, 'No se sabe', 3)
  on conflict (empresa_id, nombre) do nothing;
end;
$function$;
