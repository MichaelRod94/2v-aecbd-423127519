# Índices y planes de ejecución

Script: [`sql/05_indices.sql`](../sql/05_indices.sql). Salida completa: [`evidencias/05_indices_salida.txt`](../evidencias/05_indices_salida.txt).

## Contexto de la medición

- Corrida en PostgreSQL 16.16 sobre los datos de `02_carga.sql`: 52 536 ventas en 5 particiones (`venta_izc` … `venta_tul`), 476 páginas de 8 kB en total.
- El script se ejecutó dos veces seguidas y se tomó la segunda corrida, con la tabla ya en memoria. Por eso los «antes» muestran `shared hit` (páginas leídas de la memoria compartida) y no `read` (páginas pedidas al sistema operativo).
- Los tiempos cambian de una corrida a otra; la **forma** del plan y el número de páginas no.
- Ninguna consulta filtra por `id_sucursal`, así que no hay *partition pruning*: el nodo `Append` recorre las 5 particiones. Un índice creado sobre `venta` se crea en cada partición.

## Resumen

| Índice | Tipo | Antes | Después | Páginas leídas | Mejora |
|---|---|---|---|---|---|
| `ix_venta_cliente_fecha (id_cliente, fecha_hora)` | Compuesto | Seq Scan ×5 + Sort, 16.3 ms | Index Scan Backward ×4 + Bitmap Heap Scan ×1, 0.19 ms | 476 → 43 | ~88× |
| `ix_venta_dia ((fecha_hora::date))` | De expresión | Seq Scan ×5, 2.78 ms | Index Scan ×5, 0.70 ms | 476 → 18 | ~4× |
| `ix_venta_domicilio (fecha_hora) WHERE canal = 'DOMICILIO'` | Parcial | Seq Scan ×5, 11.4 ms | Index Scan ×5, 0.13 ms | 476 → 20 | ~89× |

Tamaño (suma de las 5 particiones): compuesto 1 704 kB, expresión 520 kB, **parcial 232 kB**.

---

## I1 · Índice compuesto `(id_cliente, fecha_hora)`

**Pregunta de negocio:** ¿qué compró el taller 197 desde junio de 2025? Es el historial que consulta el vendedor cuando el taller llama, y es la base del análisis de abandono (PN-04).

```sql
SELECT id_sucursal, folio, fecha_hora, forma_pago FROM venta
WHERE id_cliente = 197 AND fecha_hora >= '2025-06-01'
ORDER BY fecha_hora DESC;
```

**Antes**
```
Sort  (cost=1266.24..1266.40 rows=63) (actual time=16.253..16.260 rows=47)
  Buffers: shared hit=479
  ->  Append  (rows=63) (actual rows=47)
        ->  Seq Scan on venta_izc  (rows=1) (actual rows=2)    Rows Removed by Filter: 13295
        ->  Seq Scan on venta_tla  (rows=1) (actual rows=0)    Rows Removed by Filter: 17363
        ->  Seq Scan on venta_eca  (rows=59) (actual rows=45)  Rows Removed by Filter: 10572
        ->  Seq Scan on venta_nau  (rows=1) (actual rows=0)    Rows Removed by Filter: 7930
        ->  Seq Scan on venta_tul  (rows=1) (actual rows=0)    Rows Removed by Filter: 3329
Execution Time: 16.321 ms
```

**Después**
```
Sort  (cost=129.66..129.82 rows=63) (actual time=0.146..0.148 rows=47)
  Buffers: shared hit=33 read=10
  ->  Append
        ->  Index Scan Backward using venta_izc_id_cliente_fecha_hora_idx  (rows=1) (actual rows=2)
              Index Cond: ((id_cliente = 197) AND (fecha_hora >= '2025-06-01'))
        ->  Index Scan Backward using venta_tla_…  (rows=1) (actual rows=0)
        ->  Bitmap Heap Scan on venta_eca  (rows=59) (actual rows=45)
              ->  Bitmap Index Scan on venta_eca_id_cliente_fecha_hora_idx
        ->  Index Scan Backward using venta_nau_…, venta_tul_…  (actual rows=0)
Execution Time: 0.186 ms
```

**Interpretación**
- **Recorrido.**
  - Antes se leían las 52 536 ventas completas y se descartaban 52 489 para quedarse con 47.
  - Después, cada partición baja por el árbol del índice directo a las entradas de `id_cliente = 197` y fechas desde junio. Las **dos** columnas aparecen en `Index Cond`, no en `Filter`: el índice resuelve todo el filtro.
- **`Backward`:** el índice está ordenado de forma ascendente, pero se recorre al revés para entregar `fecha_hora DESC`.
- **El `Sort` de arriba no desaparece:** cada partición entrega sus filas ordenadas, pero el `Append` solo las concatena. Ordenar 47 filas cuesta 27 kB de memoria y es despreciable.
- **Dos estrategias según la partición.** En `venta_eca` el planificador estima 59 filas, porque el taller 197 es de Ecatepec, y elige **Bitmap**: primero junta las direcciones de las filas en el índice y luego lee las páginas de la tabla en orden físico (30 páginas). En las demás estima 1 fila y usa un Index Scan directo.
- **Filas estimadas frente a reales:** 63 frente a 47 en total, y 59 frente a 45 en ECA. La estimación es buena porque las estadísticas de `id_cliente` y de `fecha_hora` son recientes (`ANALYZE` al final de la carga).
- **Páginas:** de 476 a 43. Las 10 con `read` son páginas del índice recién creado que todavía no estaban en memoria.
- **Tiempo:** de 16.3 ms a 0.19 ms.
- **Por qué este orden de columnas:** primero la columna con igualdad (`id_cliente`) y después la de rango (`fecha_hora`). Con el orden inverso, el rango de fechas abarcaría miles de entradas de todos los clientes y luego habría que filtrar por cliente.

---

## I2 · Índice de expresión `((fecha_hora::date))`

**Pregunta de negocio:** ¿qué tickets se emitieron el 14 de marzo de 2026? Es el corte de un día, que la aplicación consulta convirtiendo la fecha y hora a fecha.

```sql
SELECT id_sucursal, folio, fecha_hora FROM venta
WHERE fecha_hora::date = date '2026-03-14';
```

**Antes**
```
Append  (cost=0.00..1265.36 rows=263) (actual time=0.435..2.768 rows=86)
  Buffers: shared hit=476
  ->  Seq Scan on venta_izc  (rows=66) (actual rows=19)  Filter: ((fecha_hora)::date = '2026-03-14')
  …  (5 particiones, Seq Scan)
Execution Time: 2.783 ms
```

**Después** (`CREATE INDEX` + `ANALYZE venta`)
```
Append  (cost=0.29..42.99 rows=69) (actual time=0.059..0.644 rows=86)
  Buffers: shared hit=8 read=10
  ->  Index Scan using venta_izc_fecha_hora_idx on venta_izc  (rows=17) (actual rows=19)
        Index Cond: ((fecha_hora)::date = '2026-03-14'::date)
  …  (5 particiones, Index Scan)
Execution Time: 0.700 ms
```

**Interpretación**
- **Recorrido:** de 5 Seq Scan a 5 Index Scan; la condición pasa de `Filter` a `Index Cond`.
- **Filas estimadas frente a reales**, el punto más interesante de este índice:
  - **Antes** estimaba **263** filas y salieron 86. 263 = 52 536 × 0.005: sin estadísticas sobre la expresión `fecha_hora::date`, PostgreSQL usa la selectividad por defecto de una igualdad (0.5 %).
  - **Después**, `ANALYZE` reunió estadísticas de la expresión indexada y la estimación bajó a **69** frente a 86 reales.
  
  Por eso el script ejecuta `ANALYZE` justo después de crear este índice.
- **Páginas:** de 476 a 18. **Tiempo:** de 2.78 ms a 0.70 ms. La mejora es menor que en I1 porque el resultado (86 filas) está repartido en las 5 particiones y cada recorrido tiene un costo fijo de entrada al árbol.
- **Por qué de expresión y no sobre `fecha_hora`:** un índice sobre la columna no sirve para `fecha_hora::date = …`, porque el planificador compara expresiones y no deduce que la conversión preserve el orden. La alternativa sería reescribir la consulta como rango (`fecha_hora >= '2026-03-14' AND fecha_hora < '2026-03-15'`). Este índice existe porque la consulta del negocio ya se escribe con la conversión. `::date` sobre `timestamp` (sin zona horaria) es inmutable; sobre `timestamptz` no se podría indexar.

---

## I3 · Índice parcial `(fecha_hora) WHERE canal = 'DOMICILIO'`

**Pregunta de negocio:** ¿qué entregas a domicilio hubo en la última semana de noviembre? El almacenista arma las rutas de reparto con esta lista.

```sql
SELECT id_sucursal, folio, fecha_hora, id_cliente FROM venta
WHERE canal = 'DOMICILIO' AND fecha_hora >= '2026-11-23' AND fecha_hora < '2026-12-01';
```

**Antes**
```
Append  (cost=0.00..1395.74 rows=73) (actual time=1.807..11.312 rows=72)
  Buffers: shared hit=476
  ->  Seq Scan on venta_izc  (rows=20) (actual rows=25)
        Filter: ((fecha_hora >= …) AND (fecha_hora < …) AND ((canal)::text = 'DOMICILIO'))
        Rows Removed by Filter: 13272
  …
Execution Time: 11.357 ms
```

**Después**
```
Append  (cost=0.28..43.10 rows=73) (actual time=0.027..0.110 rows=72)
  Buffers: shared hit=11 read=9
  ->  Index Scan using venta_izc_fecha_hora_idx1 on venta_izc  (rows=20) (actual rows=25)
        Index Cond: ((fecha_hora >= '2026-11-23') AND (fecha_hora < '2026-12-01'))
  …
Execution Time: 0.128 ms
```

**Interpretación**
- **Recorrido:** de 5 Seq Scan a 5 Index Scan. Fíjate que en el plan «después» **no aparece la condición de `canal`**, ni en `Index Cond` ni en `Filter`. El planificador demostró que el `WHERE canal = 'DOMICILIO'` de la consulta implica el predicado del índice, y todas las entradas del índice ya cumplen esa condición: no hay nada que revisar.
- **Filas estimadas frente a reales:** 73 frente a 72. Muy precisa, porque las estadísticas de `canal` y `fecha_hora` existen desde la carga.
- **Páginas:** de 476 a 20. **Tiempo:** de 11.4 ms a 0.13 ms.
- **Por qué parcial:** solo ~12 % de los tickets son a domicilio. El índice guarda únicamente esas filas y mide **232 kB**, menos de la mitad que `ix_venta_dia` (520 kB), aun cuando su llave (`timestamp`, 8 bytes) es el doble que la de aquel (`date`, 4 bytes). Además, las ventas de mostrador, que son la mayoría, no pagan el costo de actualizarlo.
- **Limitación:** solo sirve a consultas cuyo `WHERE` incluya `canal = 'DOMICILIO'`. Un reporte de todas las ventas de esa semana no lo puede usar (ver N2).

---

## Casos en que el índice NO se usa

### N1 · Baja selectividad: el índice existe, pero recorrer la tabla es más barato

```sql
SELECT count(*) FROM venta WHERE fecha_hora::date >= date '2025-01-01';
```
```
Aggregate  (actual time=7.744..7.745 rows=1)
  Buffers: shared hit=476
  ->  Append  (rows=50185) (actual rows=50202)
        ->  Seq Scan on venta_izc  Filter: ((fecha_hora)::date >= '2025-01-01')  Rows Removed by Filter: 621
        …
```
- `ix_venta_dia` podría resolver la condición, pero esta devuelve **50 202 de 52 536 filas (95.6 %)**. La estimación (50 185) es casi exacta gracias a las estadísticas de la expresión, así que el planificador sabe que casi todo pasa el filtro.
- Con el índice tendría que recorrerlo casi entero **y además** visitar prácticamente todas las páginas de la tabla en un orden no secuencial. El Seq Scan lee las 476 páginas una sola vez y en orden: es lo más barato.
- Regla práctica: un índice B-tree conviene cuando la condición selecciona una fracción pequeña de la tabla.

### N2 · Falta la primera columna del índice compuesto

```sql
SELECT count(*) FROM venta WHERE fecha_hora >= '2026-11-23' AND fecha_hora < '2026-12-01';
```
```
Aggregate  (actual time=2.293..2.294 rows=1)
  Buffers: shared hit=476
  ->  Append  (rows=594) (actual rows=606)
        ->  Seq Scan on venta_izc  Filter: ((fecha_hora >= …) AND (fecha_hora < …))  Rows Removed by Filter: 13157
        …
```
- Aquí la selectividad es buena (606 filas, 1.2 %), y aun así no hay índice que sirva.
- `ix_venta_cliente_fecha` ordena primero por `id_cliente` y dentro de cada cliente por `fecha_hora`. Las fechas de la semana quedan dispersas en todo el árbol, una vez por cliente, así que el índice no permite «saltar» a ellas: es la **regla del prefijo izquierdo**. (PostgreSQL 18 agregó *skip scan* para algunos de estos casos; PostgreSQL 16 no lo tiene.)
- `ix_venta_domicilio` sí está ordenado por `fecha_hora`, pero solo contiene ventas a domicilio. Como la consulta no pide `canal = 'DOMICILIO'`, usarlo daría un resultado incompleto, y el planificador lo descarta.
- Si este reporte fuera frecuente, la solución sería un índice sobre `fecha_hora`.

### N3 · La expresión de la consulta no es la expresión indexada

```sql
SELECT count(*) FROM venta WHERE date_trunc('day', fecha_hora) = timestamp '2026-03-14';
```
```
Aggregate  (actual time=3.914..3.915 rows=1)
  ->  Append  (rows=263) (actual rows=86)
        ->  Seq Scan on venta_izc  Filter: (date_trunc('day'::text, fecha_hora) = '2026-03-14 00:00:00')
```
- Pide lo mismo que I2 (los 86 tickets del 14 de marzo), pero con `date_trunc` en lugar de `::date`. El planificador solo usa un índice de expresión cuando la consulta contiene **la misma expresión**.
- La estimación vuelve a ser 263 (selectividad por defecto de 0.5 %), porque no hay estadísticas para `date_trunc('day', fecha_hora)`.
