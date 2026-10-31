-- =========================================================
-- Visitas y reportes técnicos, adjuntos, repuestos, notas,
-- posventas y funciones del flujo (especificación v1).
--
-- Flujo del caso:
--   por_programar --programar_visita--> programado
--   programado    --registrar_llegada--> en_atencion
--   en_atencion   --cerrar_reporte(resuelto)--> atendido
--   en_atencion   --cerrar_reporte(pendiente)--> por_programar
--   por_programar / programado --poner_en_espera--> en_espera
--   en_espera     --programar_visita--> programado
--   atendido      --registrar_posventa(conforme)--> cerrado
--   atendido      --registrar_posventa(no_conforme)--> por_programar
--   cerrado       --reabrir_caso (misma falla, dentro del plazo)--> por_programar
--   cualquiera menos cerrado/anulado --anular_caso--> anulado
-- =========================================================

-- ---------------------------------------------------------
-- Reportes (una fila por visita)
-- ---------------------------------------------------------
create table public.reportes (
  id                      uuid primary key default gen_random_uuid(),
  empresa_id              uuid not null references public.empresas (id),
  caso_id                 uuid not null references public.casos (id),
  numero_visita           integer not null,
  -- Lo genera el sistema al registrar la llegada.
  numero                  text,
  numero_fisico           text,
  tecnico_id              uuid not null references public.perfiles (id),
  tecnico_adjunto_id      uuid references public.perfiles (id),
  fecha_programada        date not null,
  hora_programada         time not null,
  programado_por          uuid references public.perfiles (id),
  hora_llegada            timestamptz,
  hora_salida             timestamptz,
  horas                   numeric generated always as (
                            round((extract(epoch from (hora_salida - hora_llegada)) / 3600.0)::numeric, 2)
                          ) stored,
  -- Revisión inicial
  estado_equipo           text check (estado_equipo in ('operativo', 'inoperativo')),
  ultimo_mantenimiento    date,
  limpieza                text check (limpieza in ('limpio', 'sucio')),
  estado_cabezales        text check (estado_cabezales in ('bueno', 'regular', 'malo')),
  sistema_proteccion      text check (sistema_proteccion in ('estabilizador', 'ups', 'otro')),
  sistema_proteccion_otro text,
  tinta                   text,
  voltaje_ln              numeric(6, 1),
  voltaje_lt              numeric(6, 1),
  voltaje_nt              numeric(6, 1),
  operador                text,
  -- Desarrollo
  procedimiento           text,
  conclusion              text,
  recomendaciones         text,
  resultado               text check (resultado in ('resuelto', 'pendiente')),
  requerimiento           text,
  -- Conformidad (rutas en Storage)
  firma_operador          text,
  nombre_operador_firma   text,
  firma_cliente           text,
  nombre_cliente_firma    text,
  -- Cierre
  cerrado                 boolean not null default false,
  cerrado_en              timestamptz,
  cerrado_por             uuid references public.perfiles (id),
  -- TODO(semana 2): generar el PDF al cerrar y enviarlo al cliente.
  pdf                     text,
  creado_en               timestamptz not null default now(),
  actualizado_en          timestamptz not null default now(),
  constraint reportes_caso_visita_key unique (caso_id, numero_visita),
  constraint reportes_empresa_numero_key unique (empresa_id, numero),
  constraint reportes_adjunto_distinto check (tecnico_adjunto_id is null or tecnico_adjunto_id <> tecnico_id),
  constraint reportes_salida_despues check (hora_salida is null or hora_llegada is null or hora_salida >= hora_llegada),
  constraint reportes_voltajes check (
    coalesce(voltaje_ln, 0) between 0 and 1000 and coalesce(voltaje_lt, 0) between 0 and 1000
    and coalesce(voltaje_nt, 0) between 0 and 1000)
);
create index reportes_empresa_id_idx on public.reportes (empresa_id);
create index reportes_caso_id_idx    on public.reportes (caso_id);
create index reportes_tecnico_idx    on public.reportes (tecnico_id, fecha_programada);
create index reportes_adjunto_idx    on public.reportes (tecnico_adjunto_id);

create trigger reportes_actualizado_en
  before update on public.reportes
  for each row execute function public.tocar_actualizado_en();

-- Un reporte cerrado no se modifica, sin excepción de rol.
-- Única excepción: guardar la ruta del PDF la primera vez.
-- Mientras está abierto, los datos del flujo solo cambian con las funciones.
create or replace function public.reportes_proteger()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    if old.cerrado then
      raise exception 'El reporte está cerrado: no se puede borrar' using errcode = '42501';
    end if;
    if not public.en_flujo() then
      raise exception 'Las visitas no se borran a mano' using errcode = '42501';
    end if;
    return old;
  end if;

  if old.cerrado then
    if old.pdf is null and new.pdf is not null
       and (to_jsonb(new) - 'pdf' - 'actualizado_en' - 'horas') = (to_jsonb(old) - 'pdf' - 'actualizado_en' - 'horas') then
      return new;
    end if;
    raise exception 'El reporte está cerrado: no se puede modificar. Agrega una nota adicional.' using errcode = '42501';
  end if;

  if public.en_flujo() then
    return new;
  end if;

  if (new.empresa_id, new.caso_id, new.numero_visita, new.numero, new.tecnico_id, new.tecnico_adjunto_id,
      new.fecha_programada, new.hora_programada, new.programado_por, new.hora_llegada, new.hora_salida,
      new.resultado, new.requerimiento, new.cerrado, new.cerrado_en, new.cerrado_por, new.pdf)
     is distinct from
     (old.empresa_id, old.caso_id, old.numero_visita, old.numero, old.tecnico_id, old.tecnico_adjunto_id,
      old.fecha_programada, old.hora_programada, old.programado_por, old.hora_llegada, old.hora_salida,
      old.resultado, old.requerimiento, old.cerrado, old.cerrado_en, old.cerrado_por, old.pdf) then
    raise exception 'Estos datos del reporte solo cambian con las acciones del flujo';
  end if;
  return new;
end;
$$;

create trigger reportes_proteger
  before update or delete on public.reportes
  for each row execute function public.reportes_proteger();

-- ---------------------------------------------------------
-- Repuestos requeridos, adjuntos y notas
-- ---------------------------------------------------------
create table public.reporte_repuestos (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  reporte_id      uuid not null references public.reportes (id) on delete cascade,
  repuesto_id     uuid references public.repuestos (id),
  codigo          text,
  descripcion     text not null check (length(btrim(descripcion)) > 0),
  cantidad        numeric not null default 1 check (cantidad > 0),
  -- TODO(pendiente de la especificación): significado de "descarte".
  tipo            text not null check (tipo in ('venta', 'descarte', 'garantia')),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index reporte_repuestos_reporte_idx on public.reporte_repuestos (reporte_id);

create table public.adjuntos (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  reporte_id      uuid not null references public.reportes (id) on delete cascade,
  tipo            text not null check (tipo in ('foto_ingreso', 'foto_salida', 'otro')),
  ruta            text not null,
  nombre_archivo  text,
  tipo_mime       text,
  subido_por      uuid references public.perfiles (id) default auth.uid(),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index adjuntos_reporte_idx on public.adjuntos (reporte_id);

-- Notas adicionales: solo sobre reportes cerrados y solo inserción.
create table public.notas (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  reporte_id      uuid not null references public.reportes (id),
  autor_id        uuid not null default auth.uid() references public.perfiles (id),
  texto           text not null check (length(btrim(texto)) > 0),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index notas_reporte_idx on public.notas (reporte_id);

create trigger reporte_repuestos_actualizado_en before update on public.reporte_repuestos
  for each row execute function public.tocar_actualizado_en();
create trigger adjuntos_actualizado_en before update on public.adjuntos
  for each row execute function public.tocar_actualizado_en();

-- Toman la empresa del reporte; el autor y quien sube es siempre el usuario.
create or replace function public.fijar_empresa_desde_reporte()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select r.empresa_id into new.empresa_id from public.reportes r where r.id = new.reporte_id;
  if tg_table_name = 'notas' then
    new.autor_id := coalesce(auth.uid(), new.autor_id);
  elsif tg_table_name = 'adjuntos' then
    new.subido_por := coalesce(auth.uid(), new.subido_por);
  end if;
  return new;
end;
$$;

-- Repuestos y adjuntos solo cambian mientras el reporte está abierto.
create or replace function public.validar_reporte_abierto()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_reporte uuid := case when tg_op = 'DELETE' then old.reporte_id else new.reporte_id end;
begin
  if exists (select 1 from public.reportes r where r.id = v_reporte and r.cerrado) then
    raise exception 'El reporte está cerrado: solo se pueden agregar notas adicionales' using errcode = '42501';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

-- Si el repuesto viene del catálogo, se copian su código y descripción.
create or replace function public.reporte_repuestos_completar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rep public.repuestos;
begin
  if new.repuesto_id is not null then
    select * into v_rep from public.repuestos where id = new.repuesto_id;
    if v_rep.id is null or v_rep.empresa_id <> new.empresa_id then
      raise exception 'El repuesto no pertenece al catálogo de la empresa';
    end if;
    new.codigo      := coalesce(nullif(btrim(new.codigo), ''), v_rep.codigo);
    new.descripcion := coalesce(nullif(btrim(new.descripcion), ''), v_rep.descripcion);
  end if;
  return new;
end;
$$;

create or replace function public.validar_nota()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.reportes r where r.id = new.reporte_id and r.cerrado) then
    raise exception 'Las notas adicionales se agregan cuando el reporte ya está cerrado';
  end if;
  return new;
end;
$$;

create trigger a_reporte_repuestos_empresa before insert on public.reporte_repuestos
  for each row execute function public.fijar_empresa_desde_reporte();
create trigger b_reporte_repuestos_abierto before insert or update or delete on public.reporte_repuestos
  for each row execute function public.validar_reporte_abierto();
create trigger c_reporte_repuestos_completar before insert or update on public.reporte_repuestos
  for each row execute function public.reporte_repuestos_completar();
create trigger a_adjuntos_empresa before insert on public.adjuntos
  for each row execute function public.fijar_empresa_desde_reporte();
create trigger b_adjuntos_abierto before insert or update or delete on public.adjuntos
  for each row execute function public.validar_reporte_abierto();
create trigger a_notas_empresa before insert on public.notas
  for each row execute function public.fijar_empresa_desde_reporte();
create trigger b_notas_validar before insert on public.notas
  for each row execute function public.validar_nota();
create trigger notas_solo_insercion before update or delete on public.notas
  for each row execute function public.solo_insercion();

-- ---------------------------------------------------------
-- Posventas (una fila por llamada; solo inserción)
-- ---------------------------------------------------------
create table public.posventas (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  caso_id         uuid not null references public.casos (id),
  realizado_por   uuid references public.perfiles (id),
  fecha           timestamptz not null default now(),
  resultado       text not null check (resultado in ('conforme', 'no_conforme')),
  comentario      text,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index posventas_caso_idx on public.posventas (caso_id);

create trigger posventas_solo_insercion before update or delete on public.posventas
  for each row execute function public.solo_insercion();

-- ---------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------
alter table public.reportes          enable row level security;
alter table public.reporte_repuestos enable row level security;
alter table public.adjuntos          enable row level security;
alter table public.notas             enable row level security;
alter table public.posventas         enable row level security;

-- Oficina: los de su empresa. Técnico: donde es técnico o adjunto.
create policy reportes_leer on public.reportes
  for select to authenticated
  using (
    public.puede_ver_empresa(empresa_id)
    and (
      public.es_superadmin() or public.tiene_rol('gerente')
      or public.tiene_rol('coordinador') or public.tiene_rol('consulta')
      or ((tecnico_id = auth.uid() or tecnico_adjunto_id = auth.uid()) and public.tiene_rol('tecnico'))
    )
  );

-- El técnico asignado llena su reporte mientras está abierto.
create policy reportes_editar on public.reportes
  for update to authenticated
  using (tecnico_id = auth.uid() and public.tiene_rol('tecnico') and not cerrado)
  with check (tecnico_id = auth.uid());
-- Crear y borrar visitas: solo con las funciones (sin políticas).

-- El técnico ve los casos donde tiene una visita.
create policy casos_leer_tecnico on public.casos
  for select to authenticated
  using (
    public.tiene_rol('tecnico')
    and exists (
      select 1 from public.reportes r
      where r.caso_id = casos.id and (r.tecnico_id = auth.uid() or r.tecnico_adjunto_id = auth.uid())
    )
  );

create policy reporte_repuestos_leer on public.reporte_repuestos for select to authenticated
  using (exists (select 1 from public.reportes r where r.id = reporte_id));
create policy adjuntos_leer on public.adjuntos for select to authenticated
  using (exists (select 1 from public.reportes r where r.id = reporte_id));
create policy notas_leer on public.notas for select to authenticated
  using (exists (select 1 from public.reportes r where r.id = reporte_id));
create policy posventas_leer on public.posventas for select to authenticated
  using (exists (select 1 from public.casos c where c.id = caso_id));

-- Repuestos y adjuntos: el técnico de la visita, con el reporte abierto.
create policy reporte_repuestos_tecnico on public.reporte_repuestos for all to authenticated
  using (exists (select 1 from public.reportes r
                 where r.id = reporte_id and r.tecnico_id = auth.uid() and not r.cerrado))
  with check (exists (select 1 from public.reportes r
                      where r.id = reporte_id and r.tecnico_id = auth.uid() and not r.cerrado));
create policy adjuntos_tecnico on public.adjuntos for all to authenticated
  using (exists (select 1 from public.reportes r
                 where r.id = reporte_id and r.tecnico_id = auth.uid() and not r.cerrado))
  with check (exists (select 1 from public.reportes r
                      where r.id = reporte_id and r.tecnico_id = auth.uid() and not r.cerrado));

-- Notas: el técnico de la visita o el Coordinador de la empresa.
create policy notas_crear on public.notas for insert to authenticated
  with check (
    autor_id = auth.uid()
    and exists (
      select 1 from public.reportes r
      where r.id = reporte_id
        and ((r.tecnico_id = auth.uid() and public.tiene_rol('tecnico'))
             or public.es_coordinador_de(r.empresa_id))
    )
  );
-- Posventas: solo con registrar_posventa (sin política de inserción).

-- ---------------------------------------------------------
-- Funciones del flujo
-- ---------------------------------------------------------

-- Quita la visita abierta que todavía no empezó (al anular o poner en espera).
-- Si el técnico ya llegó, no se puede.
create or replace function public.quitar_visita_sin_iniciar(p_caso uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.reportes;
begin
  select * into v_r from public.reportes where caso_id = p_caso and not cerrado;
  if not found then
    return;
  end if;
  if v_r.hora_llegada is not null then
    raise exception 'El técnico ya está en atención: debe cerrar su reporte primero';
  end if;
  delete from public.reportes where id = v_r.id;
end;
$$;

revoke execute on function public.quitar_visita_sin_iniciar(uuid) from public, anon, authenticated;

-- Valida técnico y técnico adjunto de una visita.
create or replace function public.validar_tecnicos(p_empresa uuid, p_tecnico uuid, p_adjunto uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.es_tecnico_vigente(p_tecnico, p_empresa) then
    raise exception 'El técnico no es válido o no tiene el rol vigente';
  end if;
  if p_adjunto is not null then
    if p_adjunto = p_tecnico then
      raise exception 'El técnico adjunto debe ser otra persona';
    end if;
    if not public.es_tecnico_vigente(p_adjunto, p_empresa) then
      raise exception 'El técnico adjunto no es válido o no tiene el rol vigente';
    end if;
  end if;
end;
$$;

revoke execute on function public.validar_tecnicos(uuid, uuid, uuid) from public, anon, authenticated;

-- Coordinador: programa una visita. Cada visita genera su reporte.
create or replace function public.programar_visita(
  p_caso uuid, p_tecnico uuid, p_fecha date, p_hora time, p_tecnico_adjunto uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caso  public.casos;
  v_n     integer;
  v_id    uuid;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.es_coordinador_de(v_caso.empresa_id) then
    raise exception 'Solo el Coordinador puede programar visitas' using errcode = '42501';
  end if;
  if v_caso.estado not in ('por_programar', 'en_espera') then
    raise exception 'Solo se programa un caso Por programar o En espera';
  end if;
  if p_fecha is null or p_hora is null then
    raise exception 'Indica la fecha y la hora de la visita';
  end if;
  perform public.validar_tecnicos(v_caso.empresa_id, p_tecnico, p_tecnico_adjunto);

  select coalesce(max(numero_visita), 0) + 1 into v_n from public.reportes where caso_id = p_caso;

  perform public.flujo(true, format('Visita %s para el %s a las %s', v_n,
                                    to_char(p_fecha, 'DD/MM/YYYY'), to_char(p_hora, 'HH24:MI')));
  insert into public.reportes (empresa_id, caso_id, numero_visita, tecnico_id, tecnico_adjunto_id,
                               fecha_programada, hora_programada, programado_por)
  values (v_caso.empresa_id, p_caso, v_n, p_tecnico, p_tecnico_adjunto, p_fecha, p_hora, auth.uid())
  returning id into v_id;
  update public.casos set estado = 'programado', motivo_espera_id = null where id = p_caso;
  perform public.flujo(false);
  return v_id;
end;
$$;

-- Coordinador: cambia técnico, fecha u hora de una visita que aún no empieza.
create or replace function public.reprogramar_visita(
  p_reporte uuid, p_tecnico uuid, p_fecha date, p_hora time, p_tecnico_adjunto uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.reportes;
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or not public.es_coordinador_de(v_r.empresa_id) then
    raise exception 'Solo el Coordinador puede reprogramar visitas' using errcode = '42501';
  end if;
  if v_r.cerrado or v_r.hora_llegada is not null then
    raise exception 'Solo se reprograma una visita que aún no empieza';
  end if;
  if p_fecha is null or p_hora is null then
    raise exception 'Indica la fecha y la hora de la visita';
  end if;
  perform public.validar_tecnicos(v_r.empresa_id, p_tecnico, p_tecnico_adjunto);

  perform public.flujo(true);
  update public.reportes
  set tecnico_id = p_tecnico, tecnico_adjunto_id = p_tecnico_adjunto,
      fecha_programada = p_fecha, hora_programada = p_hora, programado_por = auth.uid()
  where id = p_reporte;
  perform public.flujo(false);

  insert into public.historial_estados (empresa_id, caso_id, estado_anterior, estado_nuevo, usuario_id, motivo)
  select c.empresa_id, c.id, c.estado, c.estado, auth.uid(),
         format('Visita %s reprogramada para el %s a las %s', v_r.numero_visita,
                to_char(p_fecha, 'DD/MM/YYYY'), to_char(p_hora, 'HH24:MI'))
  from public.casos c where c.id = v_r.caso_id;
end;
$$;

-- Técnico: registra su llegada. Aquí se genera el N° de reporte.
-- p_hora sirve para registrar después un servicio hecho con el formato físico.
create or replace function public.registrar_llegada(p_reporte uuid, p_hora timestamptz default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.reportes;
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or v_r.tecnico_id <> auth.uid() or not public.tiene_rol('tecnico') then
    raise exception 'Solo el técnico asignado puede registrar su llegada' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte está cerrado';
  end if;
  if v_r.hora_llegada is not null then
    raise exception 'La llegada ya fue registrada';
  end if;
  if p_hora is not null and p_hora > now() then
    raise exception 'La hora de llegada no puede ser futura';
  end if;

  perform public.flujo(true, format('Llegada del técnico (visita %s)', v_r.numero_visita));
  update public.reportes
  set hora_llegada = coalesce(p_hora, now()),
      numero = public.siguiente_numero(v_r.empresa_id, 'reporte')
  where id = p_reporte;
  update public.casos set estado = 'en_atencion' where id = v_r.caso_id;
  perform public.flujo(false);
end;
$$;

-- Técnico: "Guardar y cerrar". Desde ese momento el reporte no cambia.
create or replace function public.cerrar_reporte(
  p_reporte uuid, p_resultado text, p_requerimiento text default null, p_hora_salida timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.reportes;
  v_salida timestamptz;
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
  if p_resultado is null or p_resultado not in ('resuelto', 'pendiente') then
    raise exception 'El resultado debe ser Resuelto o Pendiente';
  end if;
  if p_resultado = 'pendiente' and coalesce(btrim(p_requerimiento), '') = '' then
    raise exception 'Indica qué se requiere para continuar';
  end if;
  if not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_ingreso')
     or not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_salida') then
    raise exception 'Falta al menos una foto de ingreso y una de salida';
  end if;
  if coalesce(btrim(v_r.nombre_operador_firma), '') = '' or v_r.firma_operador is null
     or coalesce(btrim(v_r.nombre_cliente_firma), '') = '' or v_r.firma_cliente is null then
    raise exception 'Faltan las firmas del operador y del cliente';
  end if;
  v_salida := coalesce(p_hora_salida, now());
  if v_salida < v_r.hora_llegada or v_salida > now() then
    raise exception 'La hora de salida debe estar entre la llegada y ahora';
  end if;

  perform public.flujo(true, format('Reporte %s cerrado: %s%s', v_r.numero,
                                    case p_resultado when 'resuelto' then 'Resuelto' else 'Pendiente' end,
                                    case when p_resultado = 'pendiente' then '. Se requiere: ' || btrim(p_requerimiento) else '' end));
  update public.reportes
  set resultado     = p_resultado,
      requerimiento = nullif(btrim(p_requerimiento), ''),
      hora_salida   = v_salida,
      cerrado       = true,
      cerrado_en    = now(),
      cerrado_por   = auth.uid()
  where id = p_reporte;
  update public.casos
  set estado = case p_resultado when 'resuelto' then 'atendido' else 'por_programar' end
  where id = v_r.caso_id;
  perform public.flujo(false);
end;
$$;

-- Coordinador: pone el caso en espera con un motivo.
-- Si hay una visita programada que aún no empieza, se quita.
create or replace function public.poner_en_espera(p_caso uuid, p_motivo uuid, p_comentario text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caso   public.casos;
  v_nombre text;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.es_coordinador_de(v_caso.empresa_id) then
    raise exception 'Solo el Coordinador puede poner un caso en espera' using errcode = '42501';
  end if;
  if v_caso.estado not in ('por_programar', 'programado') then
    raise exception 'Solo se pone en espera un caso Por programar o Programado';
  end if;
  select m.nombre into v_nombre from public.motivos_espera m
  where m.id = p_motivo and m.empresa_id = v_caso.empresa_id and m.activo;
  if v_nombre is null then
    raise exception 'El motivo de espera no es válido';
  end if;
  if v_nombre = 'Otro' and coalesce(btrim(p_comentario), '') = '' then
    raise exception 'Con el motivo Otro, escribe el detalle';
  end if;

  perform public.flujo(true, v_nombre || coalesce(': ' || nullif(btrim(p_comentario), ''), ''));
  perform public.quitar_visita_sin_iniciar(p_caso);
  update public.casos set estado = 'en_espera', motivo_espera_id = p_motivo where id = p_caso;
  perform public.flujo(false);
end;
$$;

-- Nadie cierra un caso en el que fue técnico (o adjunto) de alguna visita.
create or replace function public.fue_tecnico_del_caso(p_caso uuid, p_perfil uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.reportes r
    where r.caso_id = p_caso and (r.tecnico_id = p_perfil or r.tecnico_adjunto_id = p_perfil)
  )
$$;

revoke execute on function public.fue_tecnico_del_caso(uuid, uuid) from public, anon;
grant execute on function public.fue_tecnico_del_caso(uuid, uuid) to authenticated;

-- Coordinador (o Gerente, para la regla de cierre): registra la llamada de posventa.
-- Conforme: el caso se cierra. No conforme: vuelve a Por programar.
create or replace function public.registrar_posventa(p_caso uuid, p_resultado text, p_comentario text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caso public.casos;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not (public.es_coordinador_de(v_caso.empresa_id)
                       or (v_caso.empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Coordinador registra la posventa' using errcode = '42501';
  end if;
  if v_caso.estado <> 'atendido' then
    raise exception 'La posventa se registra cuando el caso está Atendido';
  end if;
  if p_resultado is null or p_resultado not in ('conforme', 'no_conforme') then
    raise exception 'El resultado de la posventa debe ser Conforme o No conforme';
  end if;
  if p_resultado = 'conforme' and public.fue_tecnico_del_caso(p_caso, auth.uid()) then
    raise exception 'Fuiste técnico en este caso: lo cierra otro Coordinador o el Gerente' using errcode = '42501';
  end if;

  insert into public.posventas (empresa_id, caso_id, realizado_por, resultado, comentario)
  values (v_caso.empresa_id, p_caso, auth.uid(), p_resultado, nullif(btrim(p_comentario), ''));

  perform public.flujo(true, case p_resultado when 'conforme' then 'Posventa conforme'
                                               else 'Posventa no conforme' end
                             || coalesce(': ' || nullif(btrim(p_comentario), ''), ''));
  if p_resultado = 'conforme' then
    update public.casos set estado = 'cerrado', cerrado_en = now(), cerrado_por = auth.uid() where id = p_caso;
  else
    update public.casos set estado = 'por_programar' where id = p_caso;
  end if;
  perform public.flujo(false);
end;
$$;

-- Coordinador o Gerente: anula un caso (duplicado o el cliente desistió).
create or replace function public.anular_caso(p_caso uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caso public.casos;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not (public.es_coordinador_de(v_caso.empresa_id)
                       or (v_caso.empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Coordinador o el Gerente pueden anular un caso' using errcode = '42501';
  end if;
  if v_caso.estado in ('cerrado', 'anulado') then
    raise exception 'El caso ya está %', case v_caso.estado when 'cerrado' then 'cerrado' else 'anulado' end;
  end if;
  if coalesce(btrim(p_motivo), '') = '' then
    raise exception 'Escribe el motivo de la anulación';
  end if;

  perform public.flujo(true, 'Anulado: ' || btrim(p_motivo));
  perform public.quitar_visita_sin_iniciar(p_caso);
  update public.casos
  set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
  where id = p_caso;
  perform public.flujo(false);
end;
$$;

-- ¿El caso cerrado sigue dentro del plazo de misma falla?
create or replace function public.dentro_plazo_misma_falla(p_caso uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select c.estado = 'cerrado'
     and c.cerrado_en + make_interval(hours => (public.parametro(c.empresa_id, 'plazo_misma_falla_horas') #>> '{}')::integer) >= now()
  from public.casos c
  where c.id = p_caso
$$;

revoke execute on function public.dentro_plazo_misma_falla(uuid) from public, anon;
grant execute on function public.dentro_plazo_misma_falla(uuid) to authenticated;

-- Coordinador: el cliente llama por la misma falla dentro del plazo.
-- Se reabre el mismo caso; la siguiente visita genera un reporte nuevo.
-- Si es otra falla o venció el plazo, se registra un caso nuevo con caso_origen_id.
create or replace function public.reabrir_caso(p_caso uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caso public.casos;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.es_coordinador_de(v_caso.empresa_id) then
    raise exception 'Solo el Coordinador puede reabrir un caso' using errcode = '42501';
  end if;
  if v_caso.estado <> 'cerrado' then
    raise exception 'Solo se reabre un caso Cerrado';
  end if;
  if not public.dentro_plazo_misma_falla(p_caso) then
    raise exception 'Venció el plazo de misma falla: registra un caso nuevo vinculado a este';
  end if;
  if coalesce(btrim(p_motivo), '') = '' then
    raise exception 'Describe la falla por la que el cliente vuelve a llamar';
  end if;

  perform public.flujo(true, 'Reapertura por misma falla (sin costo): ' || btrim(p_motivo));
  update public.casos
  set estado = 'por_programar', reaperturas = reaperturas + 1, cerrado_en = null, cerrado_por = null
  where id = p_caso;
  perform public.flujo(false);
end;
$$;

do $$
declare
  f text;
begin
  foreach f in array array[
    'programar_visita(uuid, uuid, date, time, uuid)',
    'reprogramar_visita(uuid, uuid, date, time, uuid)',
    'registrar_llegada(uuid, timestamptz)',
    'cerrar_reporte(uuid, text, text, timestamptz)',
    'poner_en_espera(uuid, uuid, text)',
    'registrar_posventa(uuid, text, text)',
    'anular_caso(uuid, text)',
    'reabrir_caso(uuid, text)'
  ] loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end;
$$;

-- ---------------------------------------------------------
-- Vistas (respetan los permisos de quien consulta)
-- ---------------------------------------------------------

-- Lista de casos con su última visita. Sirve para la búsqueda, los
-- filtros, las bandejas, la entrega de turno y la exportación a Excel.
create view public.casos_lista with (security_invoker = true) as
select
  c.id,
  c.empresa_id,
  c.numero,
  c.estado,
  c.creado_en,
  ca.nombre        as canal,
  c.cliente_id,
  cl.razon_social  as cliente,
  cl.ruc,
  c.sede_id,
  s.nombre         as sede,
  s.distrito,
  c.equipo_id,
  e.numero_serie,
  e.modelo         as equipo_modelo,
  c.tipo_servicio_id,
  ts.nombre        as tipo_servicio,
  c.modalidad_id,
  mo.nombre        as modalidad,
  ms.nombre        as modo_servicio,
  me.nombre        as motivo_espera,
  c.motivo_anulacion,
  c.caso_origen_id,
  c.reaperturas,
  c.cerrado_en,
  uv.tecnico_id,
  uv.tecnico,
  uv.tecnico_adjunto,
  uv.fecha_programada,
  uv.hora_programada,
  coalesce(uv.numero_visita, 0) as visitas,
  (select string_agg(r.numero, ' ' order by r.numero_visita) from public.reportes r where r.caso_id = c.id) as reportes_numeros,
  (c.estado = 'atendido') as pendiente_posventa
from public.casos c
join public.canales ca         on ca.id = c.canal_id
join public.clientes cl        on cl.id = c.cliente_id
join public.sedes s            on s.id  = c.sede_id
join public.equipos e          on e.id  = c.equipo_id
join public.tipos_servicio ts  on ts.id = c.tipo_servicio_id
join public.modalidades mo     on mo.id = c.modalidad_id
join public.modos_servicio ms  on ms.id = c.modo_servicio_id
left join public.motivos_espera me on me.id = c.motivo_espera_id
left join lateral (
  select r.tecnico_id, p.nombre_completo as tecnico, pa.nombre_completo as tecnico_adjunto,
         r.fecha_programada, r.hora_programada, r.numero_visita
  from public.reportes r
  left join public.perfiles p  on p.id  = r.tecnico_id
  left join public.perfiles pa on pa.id = r.tecnico_adjunto_id
  where r.caso_id = c.id
  order by r.numero_visita desc
  limit 1
) uv on true;

-- Visitas abiertas del técnico que consulta (como técnico o adjunto).
create view public.mis_servicios with (security_invoker = true) as
select
  r.id                 as reporte_id,
  r.numero_visita,
  r.numero             as numero_reporte,
  r.fecha_programada,
  r.hora_programada,
  r.hora_llegada,
  (r.tecnico_adjunto_id = auth.uid()) as soy_adjunto,
  c.id                 as caso_id,
  c.numero,
  c.estado,
  c.incidencia,
  cl.razon_social      as cliente,
  s.nombre             as sede,
  s.direccion,
  s.distrito,
  s.referencia,
  e.numero_serie,
  e.modelo             as equipo_modelo,
  ts.nombre            as tipo_servicio,
  mo.nombre            as modalidad
from public.reportes r
join public.casos c           on c.id  = r.caso_id
join public.clientes cl       on cl.id = c.cliente_id
join public.sedes s           on s.id  = c.sede_id
join public.equipos e         on e.id  = c.equipo_id
join public.tipos_servicio ts on ts.id = c.tipo_servicio_id
join public.modalidades mo    on mo.id = c.modalidad_id
where (r.tecnico_id = auth.uid() or r.tecnico_adjunto_id = auth.uid())
  and not r.cerrado;

-- ---------------------------------------------------------
-- Storage: fotos, videos, documentos y firmas en el bucket
-- privado "reportes". Ruta de cada archivo: <reporte_id>/<nombre>
-- ---------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('reportes', 'reportes', false)
on conflict (id) do nothing;

create policy reportes_archivos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'reportes'
    and exists (select 1 from public.reportes r where r.id::text = (storage.foldername(name))[1])
  );

create policy reportes_archivos_subir on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'reportes'
    and exists (
      select 1 from public.reportes r
      where r.id::text = (storage.foldername(name))[1]
        and r.tecnico_id = auth.uid()
        and not r.cerrado
    )
  );
