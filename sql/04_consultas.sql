-- 04_consultas.sql · 10 consultas de negocio
--
-- | #   | Técnica principal                                   |
-- |-----|-----------------------------------------------------|
-- | C01 | JOIN de 6 tablas                                    |
-- | C02 | JOIN de 5 tablas + GROUP BY                         |
-- | C03 | JOIN de 4 tablas                                    |
-- | C04 | Subconsulta correlacionada                          |
-- | C05 | Subconsulta no correlacionada (NOT IN)              |
-- | C06 | CTE + función de ventana SUM() OVER                 |
-- | C07 | CTE encadenadas + función de ventana LAG()          |
-- | C08 | Función de ventana RANK() + JOIN de 4 tablas        |
-- | C09 | GROUP BY … HAVING                                   |
-- | C10 | Reporte de la API (JOIN de 3 tablas + ventana)      |
--
-- Importe de un renglón (no se guarda): cantidad × precio_unitario × (1 − descuento_pct / 100).
-- Los datos llegan al 30-nov-2026; los periodos «recientes» se fijan con fechas literales.

SET client_encoding = 'UTF8';

-- C01 · ¿Qué piezas le sirven a un Nissan Versa 2015 y cuántas hay en Tlalnepantla?
SELECT cat.nombre AS categoria, p.sku, p.descripcion, p.fabricante, p.precio_lista, i.existencia
FROM marca_vehiculo mv
JOIN modelo_vehiculo mo USING (id_marca)
JOIN compatibilidad x USING (id_modelo)
JOIN producto p USING (id_producto)
JOIN categoria cat USING (id_categoria)
JOIN inventario i ON i.id_producto = p.id_producto AND i.id_sucursal = 2
WHERE mv.nombre = 'Nissan'
  AND mo.nombre = 'Versa'
  AND 2015 BETWEEN x.anio_desde AND x.anio_hasta
  AND p.activo
ORDER BY cat.nombre, p.precio_lista;

-- C02 · ¿Cuánto ingreso y qué margen bruto deja cada categoría en cada sucursal en 2026?
SELECT s.clave AS sucursal,
       cat.nombre AS categoria,
       round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS ingreso,
       round(100 * (1 - sum(d.cantidad * d.costo_unitario)
                        / sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100))), 1) AS margen_pct
FROM venta v
JOIN sucursal s USING (id_sucursal)
JOIN detalle_venta d USING (id_sucursal, folio)
JOIN producto p USING (id_producto)
JOIN categoria cat USING (id_categoria)
WHERE v.fecha_hora >= '2026-01-01' AND v.fecha_hora < '2026-12-01'
GROUP BY s.clave, cat.nombre
ORDER BY s.clave, ingreso DESC;

-- C03 · ¿Quiénes son los 10 talleres que más compraron en los últimos 12 meses y con qué crédito cuentan?
SELECT c.nombre,
       s.clave AS sucursal_alta,
       c.limite_credito,
       count(DISTINCT (v.id_sucursal, v.folio)) AS tickets,
       round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS compras
FROM cliente c
JOIN sucursal s ON s.id_sucursal = c.id_sucursal_alta
JOIN venta v ON v.id_cliente = c.id_cliente
JOIN detalle_venta d ON d.id_sucursal = v.id_sucursal AND d.folio = v.folio
WHERE c.tipo = 'TALLER'
  AND v.fecha_hora >= '2025-12-01' AND v.fecha_hora < '2026-12-01'
GROUP BY c.id_cliente, c.nombre, s.clave, c.limite_credito
ORDER BY compras DESC
LIMIT 10;

-- C04 · ¿Qué productos tienen un precio de lista por encima del promedio de su categoría?
--       Subconsulta correlacionada: se evalúa por cada producto con SU categoría.
SELECT cat.nombre AS categoria, p.sku, p.descripcion, p.fabricante, p.precio_lista,
       round((SELECT avg(p2.precio_lista) FROM producto p2 WHERE p2.id_categoria = p.id_categoria), 2)
           AS promedio_categoria
FROM producto p
JOIN categoria cat USING (id_categoria)
WHERE p.precio_lista > (SELECT avg(p2.precio_lista)
                        FROM producto p2
                        WHERE p2.id_categoria = p.id_categoria)
ORDER BY cat.nombre, p.precio_lista DESC;

-- C05 · ¿Qué talleres que compraban con frecuencia no han comprado en los últimos 90 días?
--       Subconsulta no correlacionada: se evalúa una vez y el NOT IN compara contra su resultado.
SELECT c.id_cliente, c.nombre, s.clave AS sucursal_alta,
       max(v.fecha_hora)::date AS ultima_compra,
       count(*) AS tickets_historicos
FROM cliente c
JOIN sucursal s ON s.id_sucursal = c.id_sucursal_alta
JOIN venta v ON v.id_cliente = c.id_cliente
WHERE c.tipo = 'TALLER'
  AND c.id_cliente NOT IN (SELECT id_cliente
                           FROM venta
                           WHERE fecha_hora >= date '2026-12-01' - 90
                             AND id_cliente IS NOT NULL)  -- con un solo NULL, NOT IN no devolvería nada
GROUP BY c.id_cliente, c.nombre, s.clave
HAVING count(*) >= 20
ORDER BY s.clave, ultima_compra;

-- C06 · ¿Qué porcentaje del ingreso de la cadena aporta cada sucursal mes a mes?
WITH ingreso_mes AS (
    SELECT date_trunc('month', v.fecha_hora)::date AS mes,
           v.id_sucursal,
           sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)) AS ingreso
    FROM venta v
    JOIN detalle_venta d USING (id_sucursal, folio)
    GROUP BY 1, 2
)
SELECT m.mes, s.clave AS sucursal,
       round(m.ingreso, 2) AS ingreso,
       round(100 * m.ingreso / sum(m.ingreso) OVER (PARTITION BY m.mes), 1) AS participacion_pct
FROM ingreso_mes m
JOIN sucursal s USING (id_sucursal)
ORDER BY m.mes, s.clave;

-- C07 · ¿Qué productos venden menos que en el mismo mes del año anterior durante 9 o más
--       de los últimos 12 meses (caída sostenida)?
WITH unidades AS (
    SELECT d.id_producto, date_trunc('month', v.fecha_hora)::date AS mes, sum(d.cantidad) AS unidades
    FROM venta v
    JOIN detalle_venta d USING (id_sucursal, folio)
    GROUP BY 1, 2
), serie AS (  -- todos los meses de cada producto, con 0 donde no vendió: LAG(…, 12) = mismo mes del año anterior
    SELECT p.id_producto, m.mes::date AS mes, coalesce(u.unidades, 0) AS unidades
    FROM producto p
    CROSS JOIN generate_series(date '2024-12-01', date '2026-11-01', interval '1 month') m(mes)
    LEFT JOIN unidades u ON u.id_producto = p.id_producto AND u.mes = m.mes
), comparado AS (
    SELECT id_producto, mes, unidades,
           lag(unidades, 12) OVER (PARTITION BY id_producto ORDER BY mes) AS unidades_anio_anterior
    FROM serie
)
SELECT p.sku, p.descripcion, p.fabricante,
       count(*) FILTER (WHERE c.unidades < c.unidades_anio_anterior) AS meses_con_caida,
       sum(c.unidades_anio_anterior) AS unidades_anio_anterior,
       sum(c.unidades) AS unidades_ultimo_anio,
       round(100.0 * (sum(c.unidades) - sum(c.unidades_anio_anterior)) / nullif(sum(c.unidades_anio_anterior), 0), 1)
           AS variacion_pct
FROM comparado c
JOIN producto p USING (id_producto)
WHERE c.unidades_anio_anterior IS NOT NULL
GROUP BY p.id_producto, p.sku, p.descripcion, p.fabricante
HAVING count(*) FILTER (WHERE c.unidades < c.unidades_anio_anterior) >= 9
ORDER BY variacion_pct;

-- C08 · ¿Cuáles son los 3 productos que más ingreso dejaron en cada sucursal el último trimestre?
SELECT sucursal, lugar, sku, descripcion, fabricante, ingreso
FROM (
    SELECT s.clave AS sucursal, p.sku, p.descripcion, p.fabricante,
           round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS ingreso,
           rank() OVER (PARTITION BY s.clave
                        ORDER BY sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)) DESC) AS lugar
    FROM venta v
    JOIN sucursal s USING (id_sucursal)
    JOIN detalle_venta d USING (id_sucursal, folio)
    JOIN producto p USING (id_producto)
    WHERE v.fecha_hora >= '2026-09-01' AND v.fecha_hora < '2026-12-01'
    GROUP BY s.clave, p.id_producto, p.sku, p.descripcion, p.fabricante
) t
WHERE lugar <= 3
ORDER BY sucursal, lugar;

-- C09 · ¿Qué clientes compraron a crédito en un mismo mes más que su límite de crédito?
--       (indicador de riesgo: el sistema hoy no bloquea esas ventas)
SELECT c.nombre, c.tipo, c.limite_credito,
       date_trunc('month', v.fecha_hora)::date AS mes,
       round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS comprado_a_credito
FROM cliente c
JOIN venta v ON v.id_cliente = c.id_cliente
JOIN detalle_venta d ON d.id_sucursal = v.id_sucursal AND d.folio = v.folio
WHERE v.forma_pago = 'CREDITO'
GROUP BY c.id_cliente, c.nombre, c.tipo, c.limite_credito, date_trunc('month', v.fecha_hora)
HAVING sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)) > c.limite_credito
ORDER BY sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)) - c.limite_credito DESC
LIMIT 20;

-- C10 · En un periodo, ¿cuánto vendió cada sucursal por forma de pago, con qué ticket promedio
--       y qué peso tiene cada forma de pago en la sucursal?
--       La API la ejecuta con parámetros: GET /reportes/ventas-sucursal?desde&hasta&id_sucursal
SELECT sucursal, forma_pago, tickets, ingreso,
       round(ingreso / tickets, 2) AS ticket_promedio,
       round(100 * ingreso / sum(ingreso) OVER (PARTITION BY sucursal), 1) AS peso_pct
FROM (
    SELECT s.clave AS sucursal, v.forma_pago,
           count(DISTINCT v.folio) AS tickets,
           round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS ingreso
    FROM venta v
    JOIN sucursal s USING (id_sucursal)
    JOIN detalle_venta d USING (id_sucursal, folio)
    WHERE v.fecha_hora >= '2026-11-01' AND v.fecha_hora < '2026-12-01'
    GROUP BY s.clave, v.forma_pago
) t
ORDER BY sucursal, ingreso DESC;
