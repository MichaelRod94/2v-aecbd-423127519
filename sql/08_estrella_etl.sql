-- 08_estrella_etl.sql · Modelo estrella (schema dw), ETL y cubo materializado
--
-- Granularidad del hecho: un renglón de ticket (sucursal, folio, producto). Es el nivel
-- más fino del OLTP; de ahí se sube a ticket, día, mes, categoría o sucursal.
-- Dimensiones: tiempo, sucursal, producto y cliente. El folio queda en el hecho como
-- dimensión degenerada, junto con canal y forma de pago.
-- Medidas aditivas: cantidad, importe, costo y margen (precio y costo con IVA, como en el OLTP).
--
-- Re-ejecutable: las tablas se crean con IF NOT EXISTS y dw.etl() carga con ON CONFLICT.
-- Volver a correr este archivo (o CALL dw.etl()) solo agrega lo que no estaba.

SET client_encoding = 'UTF8';
SET client_min_messages = warning;

CREATE SCHEMA IF NOT EXISTS dw;

CREATE TABLE IF NOT EXISTS dw.dim_tiempo (
    id_tiempo   integer     NOT NULL,  -- AAAAMMDD
    fecha       date        NOT NULL,
    dia         smallint    NOT NULL,
    dia_semana  smallint    NOT NULL,  -- ISO: 1 lunes … 7 domingo
    nombre_dia  varchar(9)  NOT NULL,
    es_quincena boolean     NOT NULL,  -- días de pago: 14-16 y 29-2
    mes         smallint    NOT NULL,
    nombre_mes  varchar(10) NOT NULL,
    anio_mes    char(7)     NOT NULL,  -- '2026-03', para ordenar y graficar
    trimestre   smallint    NOT NULL,
    anio        smallint    NOT NULL,
    CONSTRAINT pk_dim_tiempo PRIMARY KEY (id_tiempo),
    CONSTRAINT uq_dim_tiempo_fecha UNIQUE (fecha)
);

CREATE TABLE IF NOT EXISTS dw.dim_sucursal (
    id_sucursal    smallint    NOT NULL,
    clave          char(3)     NOT NULL,
    nombre         varchar(60) NOT NULL,
    municipio      varchar(60) NOT NULL,
    fecha_apertura date        NOT NULL,
    CONSTRAINT pk_dim_sucursal PRIMARY KEY (id_sucursal)
);

-- Categoría y aplicaciones desnormalizadas a propósito: en OLAP se lee sin joins extra.
CREATE TABLE IF NOT EXISTS dw.dim_producto (
    id_producto  integer      NOT NULL,
    sku          varchar(12)  NOT NULL,
    descripcion  varchar(150) NOT NULL,
    fabricante   varchar(40)  NOT NULL,
    categoria    varchar(40)  NOT NULL,
    aplicaciones text         NOT NULL,  -- modelos compatibles, o 'Universal'
    activo       boolean      NOT NULL,
    CONSTRAINT pk_dim_producto PRIMARY KEY (id_producto)
);

-- El miembro 0 es el público en general: así ningún hecho tiene cliente nulo y un NULL
-- en ROLLUP/CUBE siempre significa subtotal.
CREATE TABLE IF NOT EXISTS dw.dim_cliente (
    id_cliente     integer       NOT NULL,
    nombre         varchar(120)  NOT NULL,
    tipo           varchar(10)   NOT NULL,  -- TALLER, FLOTILLA, PARTICULAR o PUBLICO
    sucursal_alta  char(3)       NOT NULL,
    limite_credito numeric(12,2) NOT NULL,
    CONSTRAINT pk_dim_cliente PRIMARY KEY (id_cliente)
);

CREATE TABLE IF NOT EXISTS dw.fact_venta (
    id_sucursal smallint      NOT NULL,
    folio       integer       NOT NULL,  -- dimensión degenerada: el ticket
    id_producto integer       NOT NULL,
    id_tiempo   integer       NOT NULL,
    id_cliente  integer       NOT NULL,
    canal       varchar(9)    NOT NULL,
    forma_pago  varchar(13)   NOT NULL,
    cantidad    integer       NOT NULL,
    importe     numeric(14,2) NOT NULL,  -- cantidad × precio × (1 − descuento)
    costo       numeric(14,2) NOT NULL,  -- cantidad × costo a la fecha de la venta
    margen      numeric(14,2) GENERATED ALWAYS AS (importe - costo) STORED,
    CONSTRAINT pk_fact_venta PRIMARY KEY (id_sucursal, folio, id_producto),
    CONSTRAINT fk_fact_venta_sucursal FOREIGN KEY (id_sucursal) REFERENCES dw.dim_sucursal,
    CONSTRAINT fk_fact_venta_producto FOREIGN KEY (id_producto) REFERENCES dw.dim_producto,
    CONSTRAINT fk_fact_venta_tiempo FOREIGN KEY (id_tiempo) REFERENCES dw.dim_tiempo,
    CONSTRAINT fk_fact_venta_cliente FOREIGN KEY (id_cliente) REFERENCES dw.dim_cliente
);

CREATE INDEX IF NOT EXISTS ix_fact_venta_tiempo ON dw.fact_venta (id_tiempo);
CREATE INDEX IF NOT EXISTS ix_fact_venta_cliente ON dw.fact_venta (id_cliente);

-- Cubo: hechos agregados por mes × sucursal × categoría × tipo de cliente.
-- Solo medidas aditivas; contar tickets distintos no se puede volver a sumar.
CREATE MATERIALIZED VIEW IF NOT EXISTS dw.cubo_ventas_mes AS
SELECT t.anio, t.mes, t.anio_mes, f.id_sucursal, s.clave AS sucursal,
       p.categoria, c.tipo AS tipo_cliente,
       sum(f.cantidad) AS unidades, sum(f.importe) AS importe,
       sum(f.costo) AS costo, sum(f.margen) AS margen, count(*) AS renglones
FROM dw.fact_venta f
JOIN dw.dim_tiempo t USING (id_tiempo)
JOIN dw.dim_sucursal s USING (id_sucursal)
JOIN dw.dim_producto p USING (id_producto)
JOIN dw.dim_cliente c USING (id_cliente)
GROUP BY t.anio, t.mes, t.anio_mes, f.id_sucursal, s.clave, p.categoria, c.tipo
WITH NO DATA;

-- ETL: todo INSERT … SELECT desde el OLTP. Las dimensiones se sobrescriben (SCD tipo 1);
-- los hechos ya cargados no se tocan (ON CONFLICT DO NOTHING), así que es incremental.
-- simplificación: no maneja tickets borrados en el OLTP; si se cancelan ventas, borrar el hecho aquí también.
CREATE OR REPLACE PROCEDURE dw.etl()
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO dw.dim_tiempo
    SELECT to_char(d, 'YYYYMMDD')::int, d, extract(day FROM d), extract(isodow FROM d),
           (ARRAY['lunes','martes','miércoles','jueves','viernes','sábado','domingo'])[extract(isodow FROM d)::int],
           extract(day FROM d) BETWEEN 14 AND 16 OR extract(day FROM d) >= 29 OR extract(day FROM d) <= 2,
           extract(month FROM d),
           (ARRAY['enero','febrero','marzo','abril','mayo','junio','julio','agosto',
                  'septiembre','octubre','noviembre','diciembre'])[extract(month FROM d)::int],
           to_char(d, 'YYYY-MM'), extract(quarter FROM d), extract(year FROM d)
    FROM generate_series((SELECT min(fecha_hora)::date FROM public.venta),
                         (SELECT max(fecha_hora)::date FROM public.venta), interval '1 day') g(d)
    ON CONFLICT ON CONSTRAINT pk_dim_tiempo DO NOTHING;

    INSERT INTO dw.dim_sucursal
    SELECT id_sucursal, clave, nombre, municipio, fecha_apertura FROM public.sucursal
    ON CONFLICT ON CONSTRAINT pk_dim_sucursal DO UPDATE
        SET (clave, nombre, municipio, fecha_apertura)
          = (EXCLUDED.clave, EXCLUDED.nombre, EXCLUDED.municipio, EXCLUDED.fecha_apertura);

    INSERT INTO dw.dim_producto
    SELECT p.id_producto, p.sku, p.descripcion, p.fabricante, c.nombre,
           coalesce((SELECT string_agg(DISTINCT m.nombre, ', ')
                     FROM public.compatibilidad x JOIN public.modelo_vehiculo m USING (id_modelo)
                     WHERE x.id_producto = p.id_producto), 'Universal'),
           p.activo
    FROM public.producto p JOIN public.categoria c USING (id_categoria)
    ON CONFLICT ON CONSTRAINT pk_dim_producto DO UPDATE
        SET (sku, descripcion, fabricante, categoria, aplicaciones, activo)
          = (EXCLUDED.sku, EXCLUDED.descripcion, EXCLUDED.fabricante, EXCLUDED.categoria,
             EXCLUDED.aplicaciones, EXCLUDED.activo);

    INSERT INTO dw.dim_cliente
    SELECT 0, 'PÚBLICO EN GENERAL', 'PUBLICO', '---', 0
    UNION ALL
    SELECT c.id_cliente, c.nombre, c.tipo, s.clave, c.limite_credito
    FROM public.cliente c JOIN public.sucursal s ON s.id_sucursal = c.id_sucursal_alta
    ON CONFLICT ON CONSTRAINT pk_dim_cliente DO UPDATE
        SET (nombre, tipo, sucursal_alta, limite_credito)
          = (EXCLUDED.nombre, EXCLUDED.tipo, EXCLUDED.sucursal_alta, EXCLUDED.limite_credito);

    INSERT INTO dw.fact_venta (id_sucursal, folio, id_producto, id_tiempo, id_cliente,
                               canal, forma_pago, cantidad, importe, costo)
    SELECT d.id_sucursal, d.folio, d.id_producto, to_char(v.fecha_hora, 'YYYYMMDD')::int,
           coalesce(v.id_cliente, 0), v.canal, v.forma_pago, d.cantidad,
           round(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100), 2),  -- igual que v_ticket
           d.cantidad * d.costo_unitario
    FROM public.detalle_venta d JOIN public.venta v USING (id_sucursal, folio)
    ON CONFLICT ON CONSTRAINT pk_fact_venta DO NOTHING;

    REFRESH MATERIALIZED VIEW dw.cubo_ventas_mes;
END $$;

-- Primera corrida ----------------------------------------------------------

SELECT clock_timestamp() AS t0 \gset
CALL dw.etl();
\echo '== Duración de la primera corrida'
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz), 1) AS segundos;
ANALYZE dw.dim_tiempo, dw.dim_sucursal, dw.dim_producto, dw.dim_cliente, dw.fact_venta, dw.cubo_ventas_mes;

\echo '== Filas después de la primera corrida'
SELECT (SELECT count(*) FROM dw.dim_tiempo) AS dim_tiempo,
       (SELECT count(*) FROM dw.dim_sucursal) AS dim_sucursal,
       (SELECT count(*) FROM dw.dim_producto) AS dim_producto,
       (SELECT count(*) FROM dw.dim_cliente) AS dim_cliente,
       (SELECT count(*) FROM dw.fact_venta) AS fact_venta,
       (SELECT count(*) FROM dw.cubo_ventas_mes) AS cubo;

-- Segunda corrida: no debe cambiar ningún conteo ---------------------------

SELECT clock_timestamp() AS t0 \gset
CALL dw.etl();
\echo '== Duración de la segunda corrida (solo revisa; no inserta hechos)'
SELECT round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz), 1) AS segundos;

\echo '== Filas después de la segunda corrida (deben ser las mismas)'
SELECT (SELECT count(*) FROM dw.dim_tiempo) AS dim_tiempo,
       (SELECT count(*) FROM dw.dim_sucursal) AS dim_sucursal,
       (SELECT count(*) FROM dw.dim_producto) AS dim_producto,
       (SELECT count(*) FROM dw.dim_cliente) AS dim_cliente,
       (SELECT count(*) FROM dw.fact_venta) AS fact_venta,
       (SELECT count(*) FROM dw.cubo_ventas_mes) AS cubo;

\echo '== Cuadre contra el OLTP: renglones e importe (diferencia 0)'
SELECT (SELECT count(*) FROM public.detalle_venta) - (SELECT count(*) FROM dw.fact_venta) AS dif_renglones,
       (SELECT sum(importe) FROM public.v_ticket) - (SELECT sum(importe) FROM dw.fact_venta) AS dif_importe,
       (SELECT sum(importe) FROM dw.fact_venta) - (SELECT sum(importe) FROM dw.cubo_ventas_mes) AS dif_cubo;

-- Estrella frente a cubo ---------------------------------------------------
-- Misma pregunta (importe y margen por sucursal y mes) en tres lugares: el OLTP,
-- la estrella y el cubo. Primero se comprueba que den lo mismo, luego se miden.

\echo '== Mismo resultado en la estrella y en el cubo (filas que sobran o faltan: 0)'
SELECT count(*) AS diferencias FROM (
    (SELECT t.anio_mes, s.clave, sum(f.importe), sum(f.margen)
     FROM dw.fact_venta f JOIN dw.dim_tiempo t USING (id_tiempo) JOIN dw.dim_sucursal s USING (id_sucursal)
     GROUP BY 1, 2
     EXCEPT
     SELECT anio_mes, sucursal, sum(importe), sum(margen) FROM dw.cubo_ventas_mes GROUP BY 1, 2)
    UNION ALL
    (SELECT anio_mes, sucursal, sum(importe), sum(margen) FROM dw.cubo_ventas_mes GROUP BY 1, 2
     EXCEPT
     SELECT t.anio_mes, s.clave, sum(f.importe), sum(f.margen)
     FROM dw.fact_venta f JOIN dw.dim_tiempo t USING (id_tiempo) JOIN dw.dim_sucursal s USING (id_sucursal)
     GROUP BY 1, 2)
) x;

\echo '== Tiempo en el OLTP (venta + detalle_venta)'
EXPLAIN (ANALYZE, COSTS OFF)
SELECT to_char(v.fecha_hora, 'YYYY-MM'), s.clave,
       sum(round(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100), 2)),
       sum(round(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100), 2) - d.cantidad * d.costo_unitario)
FROM public.detalle_venta d JOIN public.venta v USING (id_sucursal, folio)
JOIN public.sucursal s USING (id_sucursal)
GROUP BY 1, 2;

\echo '== Tiempo en la estrella'
EXPLAIN (ANALYZE, COSTS OFF)
SELECT t.anio_mes, s.clave, sum(f.importe), sum(f.margen)
FROM dw.fact_venta f JOIN dw.dim_tiempo t USING (id_tiempo) JOIN dw.dim_sucursal s USING (id_sucursal)
GROUP BY 1, 2;

\echo '== Tiempo en el cubo materializado'
EXPLAIN (ANALYZE, COSTS OFF)
SELECT anio_mes, sucursal, sum(importe), sum(margen) FROM dw.cubo_ventas_mes GROUP BY 1, 2;
