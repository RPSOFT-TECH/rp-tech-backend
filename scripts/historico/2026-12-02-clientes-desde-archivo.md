# Clientes creados desde el nombre del PDF (2026-12-02)

Se aplicó en producción, en una transacción. Para cada nombre de PDF claro
se creó el cliente (sin RUC) si no existía, y se vincularon los reportes del
histórico sin cliente (`cliente_archivo` = nombre del PDF).

- 25 clientes creados (Abregu y Area 51 ya existían) y 183 reportes vinculados.
- No se tocaron los dudosos: COORP.LOTE, OLGA-CALDERON, D.P-GRAF,
  HUANCHACO, HUANCHACO-SUR, YULS, YULS TEXTILES, TOP-TRANSFER-TEXTIL y los
  reportes sin nombre de PDF. Se vinculan a mano desde el detalle.
- Respaldo en la base: `respaldo_rpt_s4.vinculos_historico_20261202`
  (vínculos de antes) y `respaldo_rpt_s4.clientes_creados_20261202`.

Mapa usado (PDF -> cliente): ABREGU -> Abregu, AREA51 -> Area 51,
BALTICA -> Baltica, BODRIAN-SPORT -> Bordiani Sport, CESAR-VARGAS -> Cesar Vargas,
CON-AMOR -> Con Amor, TEXTILES-CIELO -> Textiles Cielo, DAVID -> David Bonifacio,
XIOMARA -> Xiomara, COTTON-ENTREPRISE -> Cotton Enterprise, GABY -> Gaby,
RAYITO-PRINT -> Rayito Print, IMAGINETE -> Imagínate, CIRO -> Ciro, RAVEND -> Raven,
CONLA-SPORT -> Conla Sport, DISEÑO-GRAFICO-MICKY -> Diseño Gráfico Micky,
CAMUCHA -> Camucha, TITO -> Tito, SAMEX-CORPORACION -> Samex Corporación,
JACK-HERNANDEZ -> Jack Hernández, JOSE-DEL-ROSARIO -> José del Rosario,
GRAFICA-BURGOS -> Gráfica Burgos, ALEXANDER -> Alexander, DENNY-ELIAB -> Denny Eliab,
DIGITAL-GRAFIC -> Digital Grafic, SUBLI-PRINT -> Subliprint.

## Deshacer

```sql
begin;
update public.reportes_historicos h
set cliente_id = r.cliente_id, vinculado_por = r.vinculado_por, vinculado_en = r.vinculado_en
from respaldo_rpt_s4.vinculos_historico_20261202 r
where r.id = h.id and h.cliente_id is distinct from r.cliente_id;
-- Solo los clientes creados que no se usaron después en casos:
delete from public.clientes c using respaldo_rpt_s4.clientes_creados_20261202 n
where c.id = n.id and not exists (select 1 from public.casos k where k.cliente_id = c.id);
commit;
```
