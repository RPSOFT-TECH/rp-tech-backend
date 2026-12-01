-- =========================================================
-- Sprint 4: deshace las 9 migraciones (20261130100000 a 20261201100000)
-- y deja la base como estaba antes de aplicarlas.
--
-- Uso: pegar en el SQL Editor de Supabase y ejecutar. Es todo o nada:
-- si algo falla, no cambia nada.
-- Necesita el esquema respaldo_rpt_s4 que crea respaldo.sql al desplegar.
--
-- Se pierde lo creado con las funciones nuevas (glosario, dictados,
-- conformidades remotas, tintas, modelos de equipo, acompañantes y
-- nombres de archivo del histórico). Los casos y reportes se conservan.
-- Si después del despliegue se creó un caso sin canal, hay que ponerle
-- canal antes: la columna vuelve a ser obligatoria.
-- =========================================================
begin;

do $$
begin
  if to_regclass('respaldo_rpt_s4.funciones') is null then
    raise exception 'Falta el respaldo (esquema respaldo_rpt_s4): no se puede revertir';
  end if;
end;
$$;

-- 1. Triggers nuevos en tablas que ya existían.
drop trigger if exists empresas_crear_modelos_equipo on public.empresas;
drop trigger if exists empresas_crear_glosario on public.empresas;
drop trigger if exists b_equipos_tomar_modelo on public.equipos;
drop trigger if exists reportes_historicos_nombre_archivo on public.reportes_historicos;
drop trigger if exists modelos_equipo_validar on public.modelos_equipo;

-- 2. Vistas nuevas.
drop view if exists public.equipos_modelo_por_revisar, public.vocabulario_dictado,
  public.correcciones_frecuentes, public.metrica_dictado_semanal;

-- 3. Funciones y vistas reemplazadas: vuelven a su definición anterior.
do $$
declare r record;
begin
  for r in select * from respaldo_rpt_s4.funciones loop
    execute r.definicion;
  end loop;
  for r in select * from respaldo_rpt_s4.vistas loop
    execute format('create or replace view public.%I with (%s) as %s',
                   r.nombre, array_to_string(r.opciones, ', '), r.definicion);
  end loop;
end;
$$;

-- 4. Columnas nuevas.
alter table public.reportes_historicos drop column cliente_archivo, drop column nombre_archivo;
alter table public.reportes drop column acompanante_id;
alter table public.equipos drop column modelo_equipo_id;
alter table public.perfiles drop column debe_cambiar_clave;
alter table public.repuestos alter column consumible drop default;
alter table public.casos alter column canal_id set not null;

-- 5. Funciones nuevas (antes que las tablas: algunas usan su tipo).
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as f from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'aprobar_correccion', 'asignar_acompanante', 'buscar_repuestos', 'cliente_desde_archivo',
      'completar_nombres_archivo', 'conformidad_vigente', 'crear_conformidad_remota',
      'crear_glosario_inicial', 'crear_modelos_equipo_iniciales', 'empresas_crear_glosario_trg',
      'empresas_crear_modelos_equipo_trg', 'equipos_tomar_modelo', 'firmar_conformidad_remota',
      'historico_tomar_nombre_archivo', 'huella_token', 'marcar_clave_cambiada',
      'modelos_equipo_validar', 'rechazar_correccion', 'registrar_dictado', 'ver_conformidad_remota')
  loop
    execute format('drop function %s', r.f);
  end loop;
end;
$$;

-- 6. Tablas nuevas.
drop table public.correcciones_dictado, public.dictados, public.glosario,
  public.conformidades_remotas, public.modelos_equipo, public.tintas;

-- 7. Datos: nombres y orden de catálogos, números de reporte.
update public.tipos_servicio t set nombre = b.nombre, orden = b.orden, activo = b.activo
  from respaldo_rpt_s4.tipos_servicio b where b.id = t.id;
update public.modos_servicio t set nombre = b.nombre, orden = b.orden, activo = b.activo
  from respaldo_rpt_s4.modos_servicio b where b.id = t.id;
update public.modalidades t set nombre = b.nombre, orden = b.orden, activo = b.activo
  from respaldo_rpt_s4.modalidades b where b.id = t.id;
update public.modelos_cabezal t set nombre = b.nombre, orden = b.orden, activo = b.activo
  from respaldo_rpt_s4.modelos_cabezal b where b.id = t.id;

select public.flujo(true, 'Revertir Sprint 4: números de reporte');
update public.reportes t set numero = b.numero
  from respaldo_rpt_s4.reportes b
  where b.id = t.id and t.numero is distinct from b.numero and b.numero is null and t.hora_llegada is null;
select public.flujo(false);

-- 8. Historial de migraciones, para que la CLI vuelva a verlas pendientes.
delete from supabase_migrations.schema_migrations
where version in ('20261130100000', '20261130110000', '20261130120000', '20261130130000',
                  '20261130140000', '20261130150000', '20261130160000', '20261130170000',
                  '20261201100000');

drop schema respaldo_rpt_s4 cascade;
commit;
