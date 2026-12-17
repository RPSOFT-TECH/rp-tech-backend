-- Seed ficticio SINOT Sprint 1 (T06)
-- Contiene únicamente datos ficticios (personas de prueba y casos límite)

do $$
declare
v_empresa_id uuid := '00000000-0000-0000-0000-000000000001';
v_p01 uuid := '11111111-1111-1111-1111-111111111101';
v_p02 uuid := '11111111-1111-1111-1111-111111111102';
v_p03 uuid := '11111111-1111-1111-1111-111111111103';
v_p04 uuid := '11111111-1111-1111-1111-111111111104';
v_p05 uuid := '11111111-1111-1111-1111-111111111105';
v_p06 uuid := '11111111-1111-1111-1111-111111111106';
v_p07 uuid := '11111111-1111-1111-1111-111111111107';
v_p08 uuid := '11111111-1111-1111-1111-111111111108';
v_p09 uuid := '11111111-1111-1111-1111-111111111109';
v_p10 uuid := '11111111-1111-1111-1111-111111111110';
v_p11 uuid := '11111111-1111-1111-1111-111111111111';
v_p12 uuid := '11111111-1111-1111-1111-111111111112';
begin
insert into public.sinot_configuracion (
empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
) values (
v_empresa_id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
) on conflict (empresa_id) do nothing;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento) values
(v_empresa_id, 'tardanza', 1, 'aviso', 0),
(v_empresa_id, 'tardanza', 2, 'advertencia', 0),
(v_empresa_id, 'tardanza', 3, 'memorandum', 0),
(v_empresa_id, 'tardanza', 4, 'memorandum', 1)
on conflict (empresa_id, conducta, vez) do nothing;

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla) values
(v_empresa_id, 'aviso', 'Hola {{nombre}}, registramos tu ingreso el {{fecha}} a las {{hora}} ({{minutos}} min de tardanza). Es tu {{vez}} tardanza del periodo.'),
(v_empresa_id, 'advertencia', 'Hola {{nombre}}, registramos tu {{vez}} tardanza del periodo el {{fecha}} a las {{hora}} ({{minutos}} min). Evita acumular una tercera falta.'),
(v_empresa_id, 'memorandum', 'Hola {{nombre}}, por acumular {{vez}} tardanzas en el periodo ({{fecha}}, {{minutos}} min), se ha generado el memorándum {{numero}}.'),
(v_empresa_id, 'correccion', 'Hola {{nombre}}, dejamos sin efecto el registro del {{fecha}} tras revisión de asistencia.')
on conflict (empresa_id, tipo) do nothing;

insert into public.sinot_tardanzas (
empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo, en_cliente, periodo, vez, accion, estado, motivo
) values
(v_empresa_id, v_p01, '2026-12-01', '08:00:00', 0, 'a_tiempo', false, '2026-12', null, 'ninguna', 'vigente', null),
(v_empresa_id, v_p02, '2026-12-02', '08:08:00', 8, 'leve', false, '2026-12', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p03, '2026-11-18', '08:10:00', 10, 'leve', false, '2026-11', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p03, '2026-12-03', '08:07:00', 7, 'leve', false, '2026-12', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p03, '2026-12-07', '08:12:00', 12, 'leve', false, '2026-12', 2, 'advertencia', 'vigente', null),
(v_empresa_id, v_p04, '2026-12-01', '08:06:00', 6, 'leve', false, '2026-12', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p04, '2026-12-03', '08:11:00', 11, 'leve', false, '2026-12', 2, 'advertencia', 'vigente', null),
(v_empresa_id, v_p04, '2026-12-07', '08:14:00', 14, 'leve', false, '2026-12', 3, 'memorandum', 'vigente', null),
(v_empresa_id, v_p05, '2026-12-01', '08:09:00', 9, 'leve', false, '2026-12', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p05, '2026-12-02', '08:10:00', 10, 'leve', false, '2026-12', 2, 'advertencia', 'vigente', null),
(v_empresa_id, v_p05, '2026-12-04', '08:13:00', 13, 'leve', false, '2026-12', 3, 'memorandum', 'vigente', null),
(v_empresa_id, v_p05, '2026-12-07', '08:15:00', 15, 'leve', false, '2026-12', 4, 'memorandum', 'vigente', null),
(v_empresa_id, v_p06, '2026-12-04', '08:22:00', 22, 'grave', false, '2026-12', 1, 'aviso', 'vigente', null),
(v_empresa_id, v_p07, '2026-12-07', '08:42:00', 42, 'muy_grave', false, '2026-12', null, 'por_decidir', 'por_decidir', null),
(v_empresa_id, v_p08, '2026-12-07', '09:15:00', 75, 'fuera_de_hora', false, '2026-12', null, 'inasistencia', 'por_decidir', null),
(v_empresa_id, v_p09, '2026-12-04', '08:25:00', 25, 'grave', true, '2026-12', null, 'ninguna', 'autorizada', 'Asignado en sede de cliente'),
(v_empresa_id, v_p10, '2026-12-03', '08:18:00', 18, 'grave', false, '2026-12', null, 'ninguna', 'autorizada', 'Permiso médico'),
(v_empresa_id, v_p11, '2026-12-02', '08:12:00', 12, 'leve', false, '2026-12', null, 'ninguna', 'anulada', 'Falla de sincronización reloj'),
(v_empresa_id, v_p12, '2026-11-25', '08:14:00', 14, 'leve', false, '2026-11', 1, 'aviso', 'vigente', null)
on conflict (empresa_id, persona_id, fecha) do nothing;
end $$;
