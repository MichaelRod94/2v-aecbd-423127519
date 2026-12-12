-- 05_indices.sql · Índices justificados con su plan de ejecución antes y después
--
-- Interpretación de cada plan en docs/planes.md.
-- venta está particionada por sucursal: un índice creado sobre venta se crea en cada
-- partición, y las consultas sin filtro de sucursal recorren las 5 (nodo Append).

SET client_encoding = 'UTF8';
SET client_min_messages = warning;

DROP INDEX IF EXISTS ix_venta_cliente_fecha, ix_venta_dia, ix_venta_domicilio;

-- I1 · Índice COMPUESTO (id_cliente, fecha_hora) -------------------------------------
-- Pregunta: ¿qué compró el taller 197 desde junio de 2025? (historial que el vendedor
-- consulta cuando el taller llama, y base del análisis de abandono PN-04)
-- Orden de columnas: primero la igualdad (id_cliente), después el rango (fecha_hora).

\echo '== I1 antes'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora, forma_pago
FROM venta
WHERE id_cliente = 197 AND fecha_hora >= '2025-06-01'
ORDER BY fecha_hora DESC;

CREATE INDEX ix_venta_cliente_fecha ON venta (id_cliente, fecha_hora);

\echo '== I1 después'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora, forma_pago
FROM venta
WHERE id_cliente = 197 AND fecha_hora >= '2025-06-01'
ORDER BY fecha_hora DESC;

-- I2 · Índice de EXPRESIÓN (fecha_hora::date) ----------------------------------------
-- Pregunta: ¿qué tickets se emitieron el 14 de marzo de 2026? (corte de un día)
-- El filtro aplica una conversión a la columna; un índice sobre fecha_hora no serviría
-- para esa expresión, uno sobre la expresión sí.

\echo '== I2 antes'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora
FROM venta
WHERE fecha_hora::date = date '2026-03-14';

CREATE INDEX ix_venta_dia ON venta ((fecha_hora::date));
ANALYZE venta;  -- reúne estadísticas de la expresión para estimar bien las filas

\echo '== I2 después'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora
FROM venta
WHERE fecha_hora::date = date '2026-03-14';

-- I3 · Índice PARCIAL (fecha_hora) WHERE canal = 'DOMICILIO' ---------------------------
-- Pregunta: ¿qué entregas a domicilio hubo en la última semana de noviembre?
-- (el almacenista arma las rutas de reparto). Solo ~12 % de los tickets son a domicilio:
-- indexar únicamente esas filas da un índice mucho más chico que uno completo.

\echo '== I3 antes'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora, id_cliente
FROM venta
WHERE canal = 'DOMICILIO' AND fecha_hora >= '2026-11-23' AND fecha_hora < '2026-12-01';

CREATE INDEX ix_venta_domicilio ON venta (fecha_hora) WHERE canal = 'DOMICILIO';

\echo '== I3 después'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id_sucursal, folio, fecha_hora, id_cliente
FROM venta
WHERE canal = 'DOMICILIO' AND fecha_hora >= '2026-11-23' AND fecha_hora < '2026-12-01';

\echo '== Tamaño de cada índice (suma de sus particiones)'
SELECT i.indice, pg_size_pretty(sum(pg_relation_size(t.relid))) AS tamanio
FROM (VALUES ('ix_venta_cliente_fecha'), ('ix_venta_dia'), ('ix_venta_domicilio')) i(indice)
CROSS JOIN LATERAL pg_partition_tree(i.indice::regclass) t
GROUP BY i.indice
ORDER BY i.indice;

-- Casos en que el planificador NO usa un índice existente -----------------------------

-- N1 · Baja selectividad: la condición abarca casi toda la tabla. Leer el índice y luego
--      saltar a cada fila costaría más que leer las páginas en orden.
\echo '== N1 índice de expresión ignorado por baja selectividad'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM venta
WHERE fecha_hora::date >= date '2025-01-01';

-- N2 · Regla del prefijo izquierdo: ix_venta_cliente_fecha empieza por id_cliente; un
--      filtro solo por fecha_hora no puede usarlo para buscar (PostgreSQL 16 no tiene
--      skip scan), y ix_venta_domicilio no aplica porque la consulta no filtra por canal.
\echo '== N2 índice compuesto ignorado: falta la primera columna'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM venta
WHERE fecha_hora >= '2026-11-23' AND fecha_hora < '2026-12-01';

-- N3 · La expresión no coincide: date_trunc('day', …) no es la expresión indexada (::date).
\echo '== N3 índice de expresión ignorado: otra expresión'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*)
FROM venta
WHERE date_trunc('day', fecha_hora) = timestamp '2026-03-14';
