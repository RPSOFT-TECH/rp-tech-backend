# Pruebas en cada pull request (RPT-S6-T20)

## Qué corre

El workflow `.github/workflows/pruebas-base.yml` ("Pruebas de la base") corre en cada pull request a `main`, en cada push a `main` y a mano desde la pestaña Actions:

1. `supabase db start`: levanta solo la base de Supabase.
2. `supabase db reset`: instala desde cero todas las migraciones y los seeds de `supabase/config.toml`.
3. `supabase test db`: corre todas las pruebas pgTAP de `supabase/tests/database/`.

Primera corrida: 17 de diciembre de 2026, en el pull request #30, en verde.

## Proteger main (lo hace un administrador del repositorio, una sola vez)

1. GitHub → rp-tech-backend → **Settings** → **Branches** (o **Rules → Rulesets**).
2. **Add branch protection rule** para `main`.
3. Marcar **Require a pull request before merging**.
4. Marcar **Require status checks to pass before merging** y buscar el check **Pruebas de la base**. Aparece después de su primera corrida.
5. Guardar.

Desde ese momento, un pull request con una prueba en rojo no se puede unir. Es el criterio de aceptación de T20.

## Si falla

- En el pull request, **Details** del check muestra la prueba que falló (`not ok N - …`).
- Se corrige en la misma rama; el check vuelve a correr solo con cada push.
- Para correrlo en local: `npx supabase db reset` y `npx supabase test db`.
