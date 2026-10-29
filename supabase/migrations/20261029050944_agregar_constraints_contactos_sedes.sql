-- =========================================================
-- Constraints unique faltantes para upsert en importación
-- contactos: unique (empresa_id, cliente_id, nombre)
-- sedes: unique (empresa_id, cliente_id, nombre)
-- =========================================================

-- contactos
alter table public.contactos
add constraint contactos_empresa_id_cliente_id_nombre_key
unique (empresa_id, cliente_id, nombre);

-- sedes
alter table public.sedes
add constraint sedes_empresa_id_cliente_id_nombre_key
unique (empresa_id, cliente_id, nombre);