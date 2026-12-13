-- 06_particiones.sql · Fragmentación por sucursal: propiedades de corrección y partition pruning
--
-- venta y detalle_venta ya se crearon particionadas en 01_ddl.sql (LIST por id_sucursal).
-- Este script lo demuestra: fragmentos y predicados, completitud, reconstrucción, disyunción,
-- poda de particiones en EXPLAIN y el alta de una sucursal nueva. No modifica datos.
-- Explicación en docs/distribucion.md; salida en evidencias/06_particiones_salida.txt.

SET client_encoding = 'UTF8';

\echo '== Fragmentos y su predicado'
SELECT c.oid::regclass AS fragmento,
       pg_get_expr(c.relpartbound, c.oid) AS predicado,
       (SELECT count(*) FROM venta v WHERE v.tableoid = c.oid)
     + (SELECT count(*) FROM detalle_venta d WHERE d.tableoid = c.oid) AS filas
FROM pg_inherits i
JOIN pg_class c ON c.oid = i.inhrelid
WHERE i.inhparent IN ('venta'::regclass, 'detalle_venta'::regclass)
ORDER BY i.inhparent, c.oid::regclass::text;

-- Completitud ---------------------------------------------------------------------
-- Toda fila de la relación global está en algún fragmento. No hay partición DEFAULT:
-- una venta cuyo id_sucursal no cumple ningún predicado se rechaza (ver el final).
\echo '== Completitud: la suma de los fragmentos es igual al total'
SELECT (SELECT count(*) FROM venta) AS total_venta,
       (SELECT count(*) FROM venta_izc) + (SELECT count(*) FROM venta_tla) + (SELECT count(*) FROM venta_eca)
     + (SELECT count(*) FROM venta_nau) + (SELECT count(*) FROM venta_tul) AS suma_fragmentos,
       (SELECT count(*) FROM detalle_venta) AS total_detalle,
       (SELECT count(*) FROM detalle_venta_izc) + (SELECT count(*) FROM detalle_venta_tla)
     + (SELECT count(*) FROM detalle_venta_eca) + (SELECT count(*) FROM detalle_venta_nau)
     + (SELECT count(*) FROM detalle_venta_tul) AS suma_fragmentos_detalle;

-- Reconstrucción --------------------------------------------------------------------
-- La unión de los fragmentos es exactamente la relación original: no sobra ni falta
-- ninguna fila (EXCEPT ALL en ambos sentidos devuelve 0).
\echo '== Reconstrucción: venta = venta_izc ∪ venta_tla ∪ venta_eca ∪ venta_nau ∪ venta_tul'
WITH union_fragmentos AS (
    SELECT * FROM venta_izc UNION ALL SELECT * FROM venta_tla UNION ALL SELECT * FROM venta_eca
    UNION ALL SELECT * FROM venta_nau UNION ALL SELECT * FROM venta_tul
)
SELECT (SELECT count(*) FROM (SELECT * FROM union_fragmentos EXCEPT ALL SELECT * FROM venta) x) AS sobran,
       (SELECT count(*) FROM (SELECT * FROM venta EXCEPT ALL SELECT * FROM union_fragmentos) x) AS faltan;

\echo '== Reconstrucción del fragmento derivado: detalle_venta = ∪ detalle_venta_k'
WITH union_fragmentos AS (
    SELECT * FROM detalle_venta_izc UNION ALL SELECT * FROM detalle_venta_tla
    UNION ALL SELECT * FROM detalle_venta_eca UNION ALL SELECT * FROM detalle_venta_nau
    UNION ALL SELECT * FROM detalle_venta_tul
)
SELECT (SELECT count(*) FROM (SELECT * FROM union_fragmentos EXCEPT ALL SELECT * FROM detalle_venta) x) AS sobran,
       (SELECT count(*) FROM (SELECT * FROM detalle_venta EXCEPT ALL SELECT * FROM union_fragmentos) x) AS faltan;

-- Disyunción ------------------------------------------------------------------------
-- Ningún ticket está en dos fragmentos, y cada fragmento solo contiene su sucursal.
\echo '== Disyunción: ningún ticket aparece en dos fragmentos'
SELECT count(*) AS tickets_repetidos
FROM (
    SELECT id_sucursal, folio
    FROM (
        SELECT id_sucursal, folio FROM venta_izc UNION ALL SELECT id_sucursal, folio FROM venta_tla
        UNION ALL SELECT id_sucursal, folio FROM venta_eca UNION ALL SELECT id_sucursal, folio FROM venta_nau
        UNION ALL SELECT id_sucursal, folio FROM venta_tul
    ) t
    GROUP BY id_sucursal, folio
    HAVING count(*) > 1
) repetidos;

\echo '== Disyunción: cada fragmento contiene solo el valor de su predicado'
SELECT tableoid::regclass AS fragmento, min(id_sucursal) AS min_sucursal, max(id_sucursal) AS max_sucursal
FROM venta GROUP BY tableoid ORDER BY 1;

\echo '== Fragmentación derivada: cada renglón vive en el fragmento de su ticket'
SELECT count(*) AS renglones_en_otro_fragmento
FROM detalle_venta d
JOIN venta v USING (id_sucursal, folio)
WHERE replace(d.tableoid::regclass::text, 'detalle_', '') <> v.tableoid::regclass::text;

-- Partition pruning -----------------------------------------------------------------

\echo '== Sin filtro por sucursal: se recorren los 5 fragmentos'
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM venta WHERE fecha_hora >= '2026-11-01';

\echo '== Poda al planear: con un valor constante solo aparece venta_tla'
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF)
SELECT count(*) FROM venta WHERE id_sucursal = 2 AND fecha_hora >= '2026-11-01';

\echo '== Poda al ejecutar: con un parámetro el plan genérico lleva los 5, y al ejecutar quita 4'
SET plan_cache_mode = force_generic_plan;  -- como lo haría la API tras varias ejecuciones
PREPARE ventas_de(smallint) AS SELECT count(*) FROM venta WHERE id_sucursal = $1;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF) EXECUTE ventas_de(3);
DEALLOCATE ventas_de;
RESET plan_cache_mode;

\echo '== Unión partición contra partición: venta_k ⋈ detalle_venta_k, sin cruzar sucursales'
SET enable_partitionwise_join = on;
SET enable_partitionwise_aggregate = on;
EXPLAIN (COSTS OFF)
SELECT v.id_sucursal, sum(d.cantidad) AS piezas
FROM venta v JOIN detalle_venta d USING (id_sucursal, folio)
GROUP BY v.id_sucursal;
RESET enable_partitionwise_join;
RESET enable_partitionwise_aggregate;

-- Alta de una sucursal nueva --------------------------------------------------------
-- En PostgreSQL el DDL es transaccional: la sucursal y sus particiones se crean y se
-- revierten con ROLLBACK, así que el script no deja rastro.
\echo '== Sucursal nueva (Tecámac): sin partición se rechaza, con partición entra'
BEGIN;
INSERT INTO sucursal (id_sucursal, clave, nombre, municipio, direccion, fecha_apertura)
VALUES (6, 'TEC', 'Tecámac', 'Tecámac', 'Carretera Federal México-Pachuca km 37', '2027-03-01');
INSERT INTO folio_sucursal (id_sucursal) VALUES (6);

DO $$
BEGIN
    INSERT INTO venta (id_sucursal, folio, id_empleado) VALUES (6, 1, 1);
EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'Rechazada (SQLSTATE %): %', SQLSTATE, SQLERRM;
END $$;

CREATE TABLE venta_tec PARTITION OF venta FOR VALUES IN (6);
CREATE TABLE detalle_venta_tec PARTITION OF detalle_venta FOR VALUES IN (6);

INSERT INTO venta (id_sucursal, folio, id_empleado) VALUES (6, 1, 1)
RETURNING tableoid::regclass AS fragmento, id_sucursal, folio;

\echo 'La partición nueva hereda los índices de 05 y los triggers de 03:'
SELECT indexrelid::regclass AS indice FROM pg_index WHERE indrelid = 'venta_tec'::regclass ORDER BY 1;
SELECT tgname AS trigger FROM pg_trigger WHERE tgrelid = 'detalle_venta_tec'::regclass ORDER BY 1;
ROLLBACK;

SELECT count(*) AS sucursales, to_regclass('venta_tec') AS venta_tec_tras_rollback FROM sucursal;
