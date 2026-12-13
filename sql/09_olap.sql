-- 09_olap.sql · Consultas OLAP sobre la estrella (schema dw)
--
-- Cada consulta indica la operación OLAP (slice, dice, drill-down, roll-up, pivot) y la
-- pregunta de negocio que responde. Los datos van de diciembre de 2024 a noviembre de 2026.
-- Solo lee; requiere 08_estrella_etl.sql.

SET client_encoding = 'UTF8';

-- O1 · ROLLUP · drill-down y roll-up por la jerarquía de tiempo ------------------
-- Baja de año a trimestre a mes; GROUPING marca qué fila es subtotal.
\echo '== O1 · ROLLUP año > trimestre > mes (drill-down / roll-up)'
SELECT t.anio, t.trimestre, t.mes,
       CASE GROUPING(t.anio, t.trimestre, t.mes)
            WHEN 0 THEN 'mes' WHEN 1 THEN 'subtotal trimestre'
            WHEN 3 THEN 'subtotal año' ELSE 'total' END AS nivel,
       round(sum(f.importe)) AS importe,
       round(sum(f.margen)) AS margen,
       round(100 * sum(f.margen) / sum(f.importe), 1) AS margen_pct
FROM dw.fact_venta f JOIN dw.dim_tiempo t USING (id_tiempo)
GROUP BY ROLLUP (t.anio, t.trimestre, t.mes)
ORDER BY t.anio, t.trimestre, t.mes;

-- O2 · Ranking · PN-01: meses pico de cada categoría ----------------------------
-- Roll-up de día a mes del año (cada mes aparece dos veces en los 24 meses; se promedia).
-- Se usan unidades y no importe para que la inflación no favorezca a los meses recientes.
\echo '== O2 · PN-01 · Tres meses pico por categoría (roll-up + RANK)'
WITH m AS (
    SELECT p.categoria, t.mes, t.nombre_mes,
           sum(f.cantidad)::numeric / count(DISTINCT t.anio) AS unidades_mes
    FROM dw.fact_venta f
    JOIN dw.dim_tiempo t USING (id_tiempo)
    JOIN dw.dim_producto p USING (id_producto)
    GROUP BY p.categoria, t.mes, t.nombre_mes
), r AS (
    SELECT m.*,
           RANK() OVER (PARTITION BY categoria ORDER BY unidades_mes DESC) AS lugar,
           avg(unidades_mes) OVER (PARTITION BY categoria) AS promedio
    FROM m
)
SELECT categoria, lugar, nombre_mes, round(unidades_mes) AS unidades_mes,
       round(100 * (unidades_mes / promedio - 1)) AS sobre_promedio_pct
FROM r
WHERE lugar <= 3
ORDER BY categoria, lugar;

-- O3 · CUBE · PN-02: ingreso y margen por sucursal y tipo de cliente -------------
-- Todas las combinaciones: sucursal × tipo, cada sucursal, cada tipo y el total.
-- Se lee del cubo materializado: ya trae sucursal y tipo de cliente agregados por mes.
\echo '== O3 · PN-02 · CUBE sucursal × tipo de cliente (roll-up en todas las direcciones)'
SELECT CASE WHEN GROUPING(sucursal) = 1 THEN '(todas)' ELSE sucursal END AS sucursal,
       CASE WHEN GROUPING(tipo_cliente) = 1 THEN '(todos)' ELSE tipo_cliente END AS tipo_cliente,
       round(sum(importe)) AS importe,
       round(sum(margen)) AS margen,
       round(100 * sum(margen) / sum(importe), 1) AS margen_pct
FROM dw.cubo_ventas_mes
GROUP BY CUBE (sucursal, tipo_cliente)
ORDER BY GROUPING(sucursal), sucursal, GROUPING(tipo_cliente), tipo_cliente;

-- O4 · Pivot + LAG · PN-02: participación mensual de cada sucursal ---------------
-- Los meses quedan en filas y las sucursales en columnas (pivot con FILTER).
-- LAG compara el ingreso de la cadena con el mes anterior.
\echo '== O4 · PN-02 · Participación mensual por sucursal (pivot + cambio contra el mes anterior)'
WITH m AS (
    SELECT anio_mes, sucursal, sum(importe) AS importe
    FROM dw.cubo_ventas_mes
    GROUP BY anio_mes, sucursal
), p AS (
    SELECT m.*, 100 * importe / sum(importe) OVER (PARTITION BY anio_mes) AS pct
    FROM m
)
SELECT anio_mes,
       round(sum(importe)) AS cadena,
       round(100 * (sum(importe) / lag(sum(importe)) OVER (ORDER BY anio_mes) - 1), 1) AS vs_mes_ant_pct,
       round(sum(pct) FILTER (WHERE sucursal = 'IZC'), 1) AS izc_pct,
       round(sum(pct) FILTER (WHERE sucursal = 'TLA'), 1) AS tla_pct,
       round(sum(pct) FILTER (WHERE sucursal = 'ECA'), 1) AS eca_pct,
       round(sum(pct) FILTER (WHERE sucursal = 'NAU'), 1) AS nau_pct,
       round(sum(pct) FILTER (WHERE sucursal = 'TUL'), 1) AS tul_pct
FROM p
GROUP BY anio_mes
ORDER BY anio_mes;

-- O5 · LAG(12) · PN-03: productos con caída sostenida contra el año anterior -----
-- Drill-down a producto y mes, con slice a los últimos 6 meses. Se rellenan con 0 los
-- meses sin venta para que LAG(12) compare siempre contra el mismo mes del año anterior.
\echo '== O5 · PN-03 · Productos que caen contra el mismo mes del año anterior en cada uno de los últimos 6 meses'
WITH meses AS (
    SELECT DISTINCT anio_mes FROM dw.dim_tiempo
), u AS (
    SELECT p.id_producto, m.anio_mes,
           coalesce(sum(f.cantidad), 0) AS unidades
    FROM dw.dim_producto p
    CROSS JOIN meses m
    LEFT JOIN (dw.fact_venta f JOIN dw.dim_tiempo t USING (id_tiempo))
           ON f.id_producto = p.id_producto AND t.anio_mes = m.anio_mes
    GROUP BY p.id_producto, m.anio_mes
), y AS (
    SELECT u.*, lag(unidades, 12) OVER (PARTITION BY id_producto ORDER BY anio_mes) AS unidades_anio_ant,
           row_number() OVER (PARTITION BY id_producto ORDER BY anio_mes DESC) AS hace
    FROM u
), caida AS (
    SELECT id_producto,
           sum(unidades) AS ult_6m, sum(unidades_anio_ant) AS mismos_6m_anio_ant
    FROM y
    WHERE hace <= 6
    GROUP BY id_producto
    HAVING bool_and(unidades < unidades_anio_ant)
)
SELECT p.sku, p.descripcion, p.aplicaciones, p.activo,
       c.mismos_6m_anio_ant, c.ult_6m,
       round(100 * (c.ult_6m::numeric / c.mismos_6m_anio_ant - 1)) AS cambio_pct
FROM caida c JOIN dw.dim_producto p USING (id_producto)
ORDER BY cambio_pct, p.sku;

-- Resumen de PN-03: piezas para Tsuru o Sedán contra el resto (productos activos),
-- junio-noviembre de 2026 contra el mismo periodo de 2025.
\echo '== O5b · PN-03 · Piezas para Tsuru o Sedán contra el resto'
SELECT CASE WHEN p.aplicaciones ~ 'Tsuru|Sedán' THEN 'Tsuru o Sedán' ELSE 'resto' END AS grupo,
       count(DISTINCT p.id_producto) AS productos,
       sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2025-06' AND '2025-11') AS jun_nov_2025,
       sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2026-06' AND '2026-11') AS jun_nov_2026,
       round(100 * (sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2026-06' AND '2026-11')::numeric
                    / sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2025-06' AND '2025-11') - 1), 1) AS cambio_pct
FROM dw.fact_venta f
JOIN dw.dim_producto p USING (id_producto)
JOIN dw.dim_tiempo t USING (id_tiempo)
WHERE p.activo
GROUP BY 1
ORDER BY 1 DESC;

-- O6 · PN-04: talleres frecuentes que dejaron de comprar más de 90 días --------
-- Drill-down al cliente para medir su frecuencia y su última compra; luego roll-up
-- a la sucursal donde más compraba. «Frecuente»: 6 o más tickets y al menos uno al
-- mes en promedio mientras estuvo activo. El ingreso que se dejó de recibir es su
-- ingreso mensual promedio por los meses que lleva sin comprar.
\echo '== O6 · PN-04 · Talleres frecuentes sin comprar en más de 90 días, por sucursal principal'
WITH por_suc AS (
    SELECT f.id_cliente, f.id_sucursal, sum(f.importe) AS importe,
           row_number() OVER (PARTITION BY f.id_cliente ORDER BY sum(f.importe) DESC) AS orden
    FROM dw.fact_venta f JOIN dw.dim_cliente c USING (id_cliente)
    WHERE c.tipo = 'TALLER'
    GROUP BY f.id_cliente, f.id_sucursal
), taller AS (
    SELECT f.id_cliente, min(t.fecha) AS primera, max(t.fecha) AS ultima,
           count(DISTINCT (f.id_sucursal, f.folio)) AS tickets, sum(f.importe) AS importe
    FROM dw.fact_venta f
    JOIN dw.dim_tiempo t USING (id_tiempo)
    JOIN dw.dim_cliente c USING (id_cliente)
    WHERE c.tipo = 'TALLER'
    GROUP BY f.id_cliente
), frecuente AS (
    SELECT x.*, s.clave AS sucursal,
           greatest((x.ultima - x.primera) / 30.4, 1) AS meses_activo,
           (SELECT max(fecha) FROM dw.dim_tiempo) - x.ultima AS dias_sin_comprar,       -- fecha de corte:
           ((SELECT max(fecha) FROM dw.dim_tiempo) - x.ultima) / 30.4 AS meses_sin_comprar  -- último día con ventas
    FROM taller x
    JOIN por_suc ps ON ps.id_cliente = x.id_cliente AND ps.orden = 1
    JOIN dw.dim_sucursal s ON s.id_sucursal = ps.id_sucursal
    WHERE x.tickets >= 6
      AND x.tickets >= greatest((x.ultima - x.primera) / 30.4, 1)
)
SELECT CASE WHEN GROUPING(sucursal) = 1 THEN '(todas)' ELSE sucursal END AS sucursal,
       count(*) AS frecuentes,
       count(*) FILTER (WHERE dias_sin_comprar > 90) AS perdidos,
       round(100.0 * count(*) FILTER (WHERE dias_sin_comprar > 90) / count(*), 1) AS perdidos_pct,
       round(sum(importe / meses_activo) FILTER (WHERE dias_sin_comprar > 90)) AS ingreso_mensual_perdido,
       round(sum(importe / meses_activo * meses_sin_comprar) FILTER (WHERE dias_sin_comprar > 90)) AS ingreso_no_recibido
FROM frecuente
GROUP BY ROLLUP (sucursal)
ORDER BY GROUPING(sucursal), ingreso_no_recibido DESC NULLS LAST;

-- O7 · GROUPING SETS + pivot · PN-05: tipo de cliente por sucursal y por día ------
-- Dos cortes independientes en una sola pasada (por sucursal y por día de la semana)
-- y el total; los tipos de cliente pasan a columnas.
\echo '== O7 · PN-05 · Ingreso por tipo de cliente, por sucursal y por día de la semana (GROUPING SETS + pivot)'
SELECT CASE WHEN GROUPING(s.clave) = 0 THEN 'sucursal ' || s.clave
            WHEN GROUPING(t.dia_semana) = 0 THEN t.dia_semana || ' ' || t.nombre_dia
            ELSE '(total)' END AS corte,
       round(sum(f.importe) FILTER (WHERE c.tipo = 'TALLER')) AS taller,
       round(sum(f.importe) FILTER (WHERE c.tipo = 'FLOTILLA')) AS flotilla,
       round(sum(f.importe) FILTER (WHERE c.tipo = 'PARTICULAR')) AS particular,
       round(sum(f.importe) FILTER (WHERE c.tipo = 'PUBLICO')) AS publico,
       round(sum(f.importe)) AS total,
       round(100 * sum(f.importe) FILTER (WHERE c.tipo IN ('TALLER', 'FLOTILLA')) / sum(f.importe), 1) AS empresas_pct
FROM dw.fact_venta f
JOIN dw.dim_tiempo t USING (id_tiempo)
JOIN dw.dim_sucursal s USING (id_sucursal)
JOIN dw.dim_cliente c USING (id_cliente)
GROUP BY GROUPING SETS ((s.clave), (t.dia_semana, t.nombre_dia), ())
ORDER BY GROUPING(s.clave), s.clave, t.dia_semana;

-- O8 · Acumulado · slice enero-noviembre: 2026 contra 2025 ---------------------
-- Slice a los meses que existen en ambos años; SUM() OVER da el acumulado del año.
\echo '== O8 · Ingreso acumulado del año, 2026 contra 2025 (slice + suma acumulada)'
WITH m AS (
    SELECT anio, mes, sum(importe) AS importe,
           sum(sum(importe)) OVER (PARTITION BY anio ORDER BY mes) AS acumulado
    FROM dw.cubo_ventas_mes
    WHERE anio IN (2025, 2026) AND mes <= 11
    GROUP BY anio, mes
)
SELECT mes,
       round(sum(acumulado) FILTER (WHERE anio = 2025)) AS acumulado_2025,
       round(sum(acumulado) FILTER (WHERE anio = 2026)) AS acumulado_2026,
       round(100 * (sum(acumulado) FILTER (WHERE anio = 2026)
                    / sum(acumulado) FILTER (WHERE anio = 2025) - 1), 1) AS cambio_pct
FROM m
GROUP BY mes
ORDER BY mes;

-- O8b · Slice + roll-up: mismo periodo por sucursal y total de la cadena.
\echo '== O8b · Enero-noviembre 2026 contra 2025 por sucursal (slice + roll-up)'
SELECT CASE WHEN GROUPING(sucursal) = 1 THEN '(cadena)' ELSE sucursal END AS sucursal,
       round(sum(importe) FILTER (WHERE anio = 2025)) AS ene_nov_2025,
       round(sum(importe) FILTER (WHERE anio = 2026)) AS ene_nov_2026,
       round(100 * (sum(importe) FILTER (WHERE anio = 2026)
                    / nullif(sum(importe) FILTER (WHERE anio = 2025), 0) - 1), 1) AS cambio_pct
FROM dw.cubo_ventas_mes
WHERE anio IN (2025, 2026) AND mes <= 11
GROUP BY ROLLUP (sucursal)
ORDER BY GROUPING(sucursal), cambio_pct;
-- O9 · Dice: suspensión y plumas en TLA y ECA durante 2026 -----------------------
-- Subcubo con condiciones en tres dimensiones (categoría, sucursal y año), con las
-- sucursales en columnas. Muestra el alza de temporada de lluvias (junio-septiembre).
\echo '== O9 · Dice · Suspensión y plumas en TLA y ECA, 2026 (unidades por mes)'
SELECT t.mes, t.nombre_mes, p.categoria,
       sum(f.cantidad) FILTER (WHERE s.clave = 'TLA') AS tla,
       sum(f.cantidad) FILTER (WHERE s.clave = 'ECA') AS eca
FROM dw.fact_venta f
JOIN dw.dim_tiempo t USING (id_tiempo)
JOIN dw.dim_producto p USING (id_producto)
JOIN dw.dim_sucursal s USING (id_sucursal)
WHERE p.categoria IN ('Suspensión', 'Carrocería y plumas')
  AND s.clave IN ('TLA', 'ECA')
  AND t.anio = 2026
GROUP BY t.mes, t.nombre_mes, p.categoria
ORDER BY p.categoria, t.mes;

-- O10 · Ranking + slice · productos descontinuados y sus equivalentes ---------------
-- Lugar de cada producto en su categoría por unidades mientras todos se vendían
-- (hasta mayo de 2026) y unidades de junio-noviembre de 2026 contra 2025.
-- Si la demanda del descontinuado se pasó a sus equivalentes, estos deberían subir.
\echo '== O10 · Productos descontinuados: lugar en su categoría y qué pasó con sus equivalentes'
WITH u AS (
    SELECT p.sku, p.descripcion, p.categoria, p.activo,
           RANK() OVER (PARTITION BY p.categoria
                        ORDER BY sum(f.cantidad) FILTER (WHERE t.anio_mes <= '2026-05') DESC) AS lugar_categoria,
           sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2025-06' AND '2025-11') AS jun_nov_2025,
           coalesce(sum(f.cantidad) FILTER (WHERE t.anio_mes BETWEEN '2026-06' AND '2026-11'), 0) AS jun_nov_2026
    FROM dw.fact_venta f
    JOIN dw.dim_producto p USING (id_producto)
    JOIN dw.dim_tiempo t USING (id_tiempo)
    GROUP BY p.id_producto, p.sku, p.descripcion, p.categoria, p.activo
)
SELECT descripcion, sku, activo, lugar_categoria,
       (SELECT count(*) FROM dw.dim_producto x WHERE x.categoria = u.categoria) AS productos_categoria,
       jun_nov_2025, jun_nov_2026
FROM u
WHERE descripcion IN (SELECT descripcion FROM dw.dim_producto WHERE NOT activo)
ORDER BY descripcion, sku;

-- O11 · Roll-up · compras a crédito por encima del límite ------------------------
-- Drill-down a cliente-mes (lo comprado a crédito en el mes contra su límite) y
-- roll-up por tipo de cliente. No hay pagos en el modelo, así que es una aproximación
-- del saldo: con plazos de hasta 60 días, el saldo real suele ser mayor.
\echo '== O11 · Meses en que un cliente compró a crédito más que su límite (roll-up por tipo)'
WITH m AS (
    SELECT f.id_cliente, c.tipo, c.limite_credito, t.anio_mes, sum(f.importe) AS credito
    FROM dw.fact_venta f
    JOIN dw.dim_cliente c USING (id_cliente)
    JOIN dw.dim_tiempo t USING (id_tiempo)
    WHERE f.forma_pago = 'CREDITO'
    GROUP BY f.id_cliente, c.tipo, c.limite_credito, t.anio_mes
)
SELECT CASE WHEN GROUPING(tipo) = 1 THEN '(todos)' ELSE tipo END AS tipo,
       count(DISTINCT id_cliente) AS clientes_credito,
       count(DISTINCT id_cliente) FILTER (WHERE credito > limite_credito) AS clientes_sobre_limite,
       count(*) AS meses_cliente,
       count(*) FILTER (WHERE credito > limite_credito) AS meses_sobre_limite,
       round(sum(credito)) AS vendido_credito,
       round(sum(credito - limite_credito) FILTER (WHERE credito > limite_credito)) AS exceso
FROM m
GROUP BY ROLLUP (tipo)
ORDER BY GROUPING(tipo), tipo;