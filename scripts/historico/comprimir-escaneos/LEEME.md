# Convertir los escaneos PDF del histórico a páginas WebP

Los reportes del histórico importados antes del contrato v2 tienen su escaneo como un PDF de ~1,3 MB. Este script lo cambia por una imagen WebP por página (~100-300 KB cada una), el mismo formato del contrato v2, para liberar el Storage de RP-TECH. En la pantalla Histórico se ven igual que los nuevos, con «Pág. 1 de N».

Necesita la migración `20261218110000_historico_comprimir_escaneo.sql` aplicada.

## Instalación (una vez)

Con Node 20 o más nuevo, en esta carpeta:

```
npm install
```

Copia `.env.example` a `.env` y pon la URL y la clave **service_role** de RP-TECH (Supabase → Project Settings → API). El archivo `.env` no se sube al repositorio.

## Uso

1. **Ensayo** (no cambia nada): lista los reportes y cuánto se liberaría.
   ```
   npm run ensayo
   ```
2. **Prueba con 5 reportes**:
   ```
   npm run aplicar -- --limite 5
   ```
   Abre esos talonarios en RP-TECH → Histórico → «Escaneo del papel» y revisa que se lean bien.
3. **Todos**:
   ```
   npm run aplicar
   ```

Opciones: `--dpi 170` (resolución), `--calidad 75` (WebP), `--id <uuid>` (un solo reporte), `--respaldo <carpeta>`.

## Qué hace con cada reporte

1. Descarga el PDF y guarda **una copia local** en `respaldo/` antes de cambiar nada.
2. Dibuja cada página y la pasa a WebP; comprueba que hay tantas imágenes como páginas y que cada una se abre.
3. Sube las páginas, cambia el reporte en la base (`historico_escaneo_a_paginas`, que guarda la huella del PDF original en `escaneo_original_sha256`) y, si todo salió bien, borra el PDF de Storage.
4. Si algo falla, borra las páginas que subió y el reporte queda con su PDF como estaba.

Un reporte se convierte **una sola vez**: si se vuelve a correr, salta los ya convertidos. Deja el detalle en `resultado-*.csv` (talonario, ruta, KB antes, KB después, páginas, resultado).

Guarda la carpeta `respaldo/` hasta comprobar que todo se ve bien.
