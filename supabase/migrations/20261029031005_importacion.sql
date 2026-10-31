-- =========================================================
-- Esquema y tabla de carga para importación de clientes y equipos
-- Esquema separado, no expuesto en la API de Supabase.
-- =========================================================

create schema importacion;

-- Revocar USAGE a roles de la app para que el esquema no sea accesible
revoke usage on schema importacion from anon, authenticated, public;

-- Tabla de staging: todas las columnas como text, sin restricciones de negocio
create table importacion.carga_clientes_equipos (
  razon_social       text,
  ruc                text,
  telefono           text,
  email              text,
  soporte_vigente    text,
  contacto_nombre    text,
  contacto_cargo     text,
  contacto_telefono  text,
  contacto_email     text,
  sede_nombre        text,
  direccion          text,
  distrito           text,
  referencia         text,
  linea              text,
  modelo             text,
  numero_serie       text,
  cabezal_modelo     text,
  cabezal_cantidad   text,
  fecha_instalacion  text
);

-- Comentario para documentar el propósito
comment on schema importacion is 'Esquema interno para carga temporal de CSV; no expuesto en la API.';
comment on table importacion.carga_clientes_equipos is 'Tabla de staging para importación de clientes y equipos; todas las columnas son text.';