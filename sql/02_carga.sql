SELECT setseed(0.423127519);  -- primera instrucción: semilla = número de cuenta 423127519

-- 02_carga.sql · Datos reproducibles de la refaccionaria (dic-2024 a nov-2026, 24 meses)
--
-- Todo sale de random() después de setseed(): misma semilla, mismos datos.
-- Cada paso guarda sus números aleatorios en una tabla temporal (gen_*): así cada
-- random() se evalúa una sola vez por fila y en un orden fijo.
-- Solo se usan + - * / sqrt y floor sobre números aleatorios (no power/exp/log de punto
-- flotante), para que el resultado no dependa de la librería matemática del sistema.
--
-- Patrones sembrados a propósito (se declaran en el informe):
--   P1 Estacionalidad por categoría: baterías dic-feb, enfriamiento abr-may,
--      suspensión y plumas jun-sep (lluvias), afinación dic y abril.
--   P2 Tlalnepantla vende más (zona industrial, más talleres); Naucalpan vende menos.
--   P3 Piezas para Tsuru y Sedán caen 3 % por mes (la flota se renueva).
--   P4 Abandono de talleres: 15 % entre los meses 12 y 20; en Ecatepec 40 % desde
--      el mes 14 (llega un competidor), que además pierde 15 % de público.
--   P5 Sábado alto, domingo bajo; días de quincena +25 %; enero bajo, diciembre alto.
--   P6 Inflación: los precios suben 0.37 % por mes.
--   P7 Talleres y flotillas: más renglones por ticket, más piezas y descuento de 8 a 15 %.
--   Tultitlán abre en diciembre de 2025 (mes 13) y sus ventas crecen durante 6 meses.

SET client_encoding = 'UTF8';
SET client_min_messages = warning;

BEGIN;

TRUNCATE traspaso, detalle_compra, compra, detalle_venta, venta, inventario, proveedor,
         compatibilidad, modelo_vehiculo, marca_vehiculo, producto, categoria,
         cliente, empleado, folio_sucursal, sucursal
RESTART IDENTITY;

-- 1. Sucursales ---------------------------------------------------------------

INSERT INTO sucursal (id_sucursal, clave, nombre, municipio, direccion, fecha_apertura) VALUES
    (1, 'IZC', 'Cuautitlán Izcalli (matriz)', 'Cuautitlán Izcalli', 'Av. Primero de Mayo 210, Centro Urbano', '2012-05-14'),
    (2, 'TLA', 'Tlalnepantla', 'Tlalnepantla de Baz', 'Av. Gustavo Baz 120, Industrial Barrientos', '2015-08-03'),
    (3, 'ECA', 'Ecatepec', 'Ecatepec de Morelos', 'Av. Central 455, Valle de Aragón', '2017-02-20'),
    (4, 'NAU', 'Naucalpan', 'Naucalpan de Juárez', 'Av. 16 de Septiembre 45, El Conde', '2019-10-07'),
    (5, 'TUL', 'Tultitlán', 'Tultitlán', 'Av. Prados Sur 88, Fuentes del Valle', '2025-12-01');

-- 2. Categorías, marcas y modelos ---------------------------------------------

INSERT INTO categoria (clave, nombre) VALUES
    ('FRE', 'Frenos'), ('SUS', 'Suspensión'), ('AFI', 'Afinación'), ('ENF', 'Enfriamiento'),
    ('ELE', 'Eléctrico y baterías'), ('FIL', 'Filtros'), ('LUB', 'Lubricantes'),
    ('CAR', 'Carrocería y plumas');

INSERT INTO marca_vehiculo (nombre) VALUES
    ('Nissan'), ('Chevrolet'), ('Volkswagen'), ('Ford'), ('Toyota'), ('Honda'), ('Kia'), ('Dodge');

CREATE TEMP TABLE gen_modelo ON COMMIT DROP AS
SELECT * FROM (VALUES
    ( 1, 1, 'Tsuru', 1992, 2017), ( 2, 1, 'Sentra', 2000, 2026), ( 3, 1, 'Versa', 2012, 2026),
    ( 4, 1, 'March', 2011, 2026), ( 5, 1, 'NP300', 2008, 2026), ( 6, 2, 'Chevy', 1994, 2012),
    ( 7, 2, 'Aveo', 2008, 2026), ( 8, 2, 'Spark', 2011, 2022), ( 9, 2, 'Beat', 2018, 2026),
    (10, 3, 'Sedán', 1970, 2003), (11, 3, 'Jetta', 2008, 2026), (12, 3, 'Vento', 2014, 2026),
    (13, 3, 'Gol', 2008, 2021), (14, 4, 'Fiesta', 2011, 2019), (15, 4, 'Ranger', 2013, 2026),
    (16, 4, 'Figo', 2016, 2021), (17, 5, 'Corolla', 2008, 2026), (18, 5, 'Hilux', 2016, 2026),
    (19, 5, 'Yaris', 2016, 2026), (20, 6, 'Civic', 2006, 2026), (21, 6, 'CR-V', 2007, 2026),
    (22, 7, 'Rio', 2018, 2026), (23, 7, 'Forte', 2019, 2026), (24, 8, 'Attitude', 2015, 2026)
) m(id_modelo, id_marca, nombre, anio_ini, anio_fin);

INSERT INTO modelo_vehiculo (id_marca, nombre)
SELECT id_marca, nombre FROM gen_modelo ORDER BY id_modelo;

-- 3. Productos: cada artículo de una categoría × cada fabricante de esa categoría ----

CREATE TEMP TABLE gen_articulo ON COMMIT DROP AS
SELECT * FROM (VALUES
    -- categoría, orden, descripción, costo base, unidad, universal (sin compatibilidad)
    (1, 1, 'Balata delantera cerámica', 380, 'JGO', false),
    (1, 2, 'Balata trasera', 300, 'JGO', false),
    (1, 3, 'Disco de freno delantero', 650, 'PZA', false),
    (1, 4, 'Tambor de freno trasero', 720, 'PZA', false),
    (1, 5, 'Cilindro maestro de frenos', 980, 'PZA', false),
    (1, 6, 'Líquido de frenos DOT 3 350 ml', 75, 'PZA', true),
    (2, 1, 'Amortiguador delantero', 850, 'PZA', false),
    (2, 2, 'Amortiguador trasero', 700, 'PZA', false),
    (2, 3, 'Terminal de dirección', 260, 'PZA', false),
    (2, 4, 'Rótula inferior', 310, 'PZA', false),
    (2, 5, 'Buje de horquilla', 120, 'PZA', false),
    (3, 1, 'Bujía de cobre', 35, 'PZA', false),
    (3, 2, 'Bujía de iridio', 165, 'PZA', false),
    (3, 3, 'Juego de cables de bujía', 420, 'JGO', false),
    (3, 4, 'Bobina de encendido', 780, 'PZA', false),
    (3, 5, 'Banda de distribución', 520, 'PZA', false),
    (3, 6, 'Kit de afinación', 650, 'KIT', false),
    (4, 1, 'Radiador', 1900, 'PZA', false),
    (4, 2, 'Bomba de agua', 850, 'PZA', false),
    (4, 3, 'Termostato', 210, 'PZA', false),
    (4, 4, 'Manguera superior de radiador', 180, 'PZA', false),
    (4, 5, 'Anticongelante concentrado', 55, 'LT', true),
    (5, 1, 'Batería 12 V 42 placas', 1650, 'PZA', false),
    (5, 2, 'Batería 12 V 48 placas', 1950, 'PZA', false),
    (5, 3, 'Alternador reconstruido', 2400, 'PZA', false),
    (5, 4, 'Marcha reconstruida', 2100, 'PZA', false),
    (5, 5, 'Foco halógeno H4', 85, 'PZA', false),
    (6, 1, 'Filtro de aceite', 75, 'PZA', false),
    (6, 2, 'Filtro de aire', 150, 'PZA', false),
    (6, 3, 'Filtro de gasolina', 110, 'PZA', false),
    (6, 4, 'Filtro de cabina', 160, 'PZA', false),
    (7, 1, 'Aceite sintético 5W-30', 155, 'LT', true),
    (7, 2, 'Aceite mineral 20W-50', 95, 'LT', true),
    (7, 3, 'Aceite para transmisión automática ATF', 130, 'LT', true),
    (7, 4, 'Grasa multiusos 1 kg', 120, 'PZA', true),
    (7, 5, 'Aditivo limpiador de inyectores', 95, 'PZA', true),
    (8, 1, 'Pluma limpiaparabrisas 20 pulgadas', 95, 'PZA', true),
    (8, 2, 'Pluma limpiaparabrisas 22 pulgadas', 105, 'PZA', true),
    (8, 3, 'Espejo lateral', 650, 'PZA', false),
    (8, 4, 'Faro delantero', 1300, 'PZA', false),
    (8, 5, 'Calavera trasera', 900, 'PZA', false)
) a(id_categoria, orden, descripcion, costo_base, unidad, universal);

CREATE TEMP TABLE gen_fabricante ON COMMIT DROP AS
SELECT * FROM (VALUES
    (1, 1, 'Wagner'), (1, 2, 'Brembo'), (1, 3, 'Bosch'), (1, 4, 'Fritec'),
    (2, 1, 'Monroe'), (2, 2, 'KYB'), (2, 3, 'Gabriel'), (2, 4, 'Syd'),
    (3, 1, 'NGK'), (3, 2, 'Champion'), (3, 3, 'Bosch'), (3, 4, 'Denso'),
    (4, 1, 'Gates'), (4, 2, 'Valeo'), (4, 3, 'Akron'), (4, 4, 'Dayco'),
    (5, 1, 'LTH'), (5, 2, 'Bosch'), (5, 3, 'Gonher'), (5, 4, 'ACDelco'),
    (6, 1, 'Gonher'), (6, 2, 'Fram'), (6, 3, 'Mann'), (6, 4, 'Wix'),
    (7, 1, 'Mobil'), (7, 2, 'Castrol'), (7, 3, 'Quaker State'), (7, 4, 'Roshfrans'),
    (8, 1, 'Bosch'), (8, 2, 'Trico'), (8, 3, 'Depo'), (8, 4, 'TYC')
) f(id_categoria, orden, fabricante);

CREATE TEMP TABLE gen_prod ON COMMIT DROP AS
SELECT row_number() OVER (ORDER BY a.id_categoria, a.orden, f.orden) AS id_producto,
       a.id_categoria, a.descripcion, a.costo_base, a.unidad, a.universal, f.fabricante
FROM gen_articulo a JOIN gen_fabricante f USING (id_categoria)
ORDER BY 1;

CREATE TEMP TABLE gen_prod2 ON COMMIT DROP AS
SELECT p.*, random() AS r_costo, random() AS r_margen, random() AS r_pop, random() AS r_activo
FROM gen_prod p;

INSERT INTO producto (sku, fabricante, numero_parte, descripcion, id_categoria, unidad,
                      costo, precio_lista, activo)
SELECT c.clave || '-' || lpad(row_number() OVER (PARTITION BY p.id_categoria ORDER BY p.id_producto)::text, 4, '0'),
       p.fabricante,
       upper(left(regexp_replace(p.fabricante, '[^A-Za-z]', '', 'g'), 3)) || '-' || (1000 + p.id_producto * 37),
       p.descripcion,
       p.id_categoria,
       p.unidad,
       round(p.costo_base * (0.8 + 0.5 * p.r_costo)),
       round(round(p.costo_base * (0.8 + 0.5 * p.r_costo)) * (1.30 + 0.25 * p.r_margen)),  -- margen 30-55 %
       p.r_activo >= 0.03                                                                    -- 3 % descontinuados
FROM gen_prod2 p JOIN categoria c USING (id_categoria)
ORDER BY p.id_producto;

-- 4. Compatibilidad: cada producto no universal aplica a ~4 modelos con un rango de años

CREATE TEMP TABLE gen_compat ON COMMIT DROP AS
SELECT p.id_producto, m.id_modelo, m.anio_ini, m.anio_fin,
       random() AS r_sel, random() AS r_desde, random() AS r_hasta
FROM gen_prod2 p CROSS JOIN gen_modelo m
WHERE NOT p.universal
ORDER BY p.id_producto, m.id_modelo;

INSERT INTO compatibilidad (id_producto, id_modelo, anio_desde, anio_hasta)
SELECT id_producto, id_modelo, desde, greatest(anio_fin - floor(r_hasta * 4)::int, desde)
FROM (SELECT *, least(anio_ini + floor(r_desde * 4)::int, anio_fin) AS desde FROM gen_compat) g
WHERE r_sel < 0.15 OR id_modelo = 1 + id_producto % 24
ORDER BY id_producto, id_modelo;

-- 5. Proveedores ----------------------------------------------------------------

INSERT INTO proveedor (razon_social, rfc, telefono, dias_entrega) VALUES
    ('Distribuidora Automotriz del Norte SA de CV',        'DAN970312AB1', '5553841200', 1),
    ('Refacciones Industriales Lerma SA de CV',            'RIL980705C23', '7222154800', 2),
    ('Autopartes y Lubricantes del Centro SA de CV',       'ALC050918D45', '5557290033', 1),
    ('Frenos y Embragues Vallejo SA de CV',                'FEV001122E67', '5553680411', 1),
    ('Baterías y Eléctricos Metropolitanos SA de CV',      'BEM110301F89', '5551129045', 1),
    ('Suspensiones Azcapotzalco SA de CV',                 'SAZ090614G12', '5553947720', 2),
    ('Filtros y Afinación del Bajío SA de CV',             'FAB120227H34', '4422168890', 3),
    ('Importadora de Refacciones Toluca SA de CV',         'IRT060810J56', '7222781500', 2),
    ('Mayoreo Automotriz Tlalnepantla SA de CV',           'MAT140415K78', '5553901276', 1),
    ('Enfriamiento y Radiadores Ecatepec SA de CV',        'ERE101109L91', '5557764102', 1),
    ('Lubricantes Especializados de México SA de CV',      'LEM030520M13', '5552618837', 2),
    ('Carrocerías y Faros Naucalpan SA de CV',             'CFN150803N35', '5553002419', 2);

-- 6. Empleados: por sucursal 1 gerente, 3 vendedores y 1 almacenista ------------
--    id_empleado = (sucursal - 1) * 5 + k; los vendedores son k = 2, 3, 4.

CREATE TEMP TABLE gen_lista ON COMMIT DROP AS
SELECT ARRAY['José', 'María', 'Juan', 'Guadalupe', 'Luis', 'Ana', 'Carlos', 'Laura', 'Jorge',
             'Patricia', 'Miguel', 'Verónica', 'Ricardo', 'Alejandra', 'Fernando', 'Adriana',
             'Roberto', 'Claudia', 'Eduardo', 'Gabriela'] AS nombres,
       ARRAY['Hernández', 'García', 'Martínez', 'López', 'González', 'Pérez', 'Rodríguez',
             'Sánchez', 'Ramírez', 'Cruz', 'Flores', 'Gómez', 'Morales', 'Vázquez', 'Reyes',
             'Jiménez', 'Torres', 'Díaz', 'Ruiz', 'Mendoza'] AS apellidos;

CREATE TEMP TABLE gen_emp ON COMMIT DROP AS
SELECT s, k, random() AS r_nom, random() AS r_ap1, random() AS r_ap2, random() AS r_fecha
FROM generate_series(1, 5) s CROSS JOIN generate_series(1, 5) k
ORDER BY s, k;

INSERT INTO empleado (id_sucursal_base, nombre, puesto, fecha_ingreso)
SELECT e.s,
       l.nombres[1 + floor(e.r_nom * 20)::int] || ' ' || l.apellidos[1 + floor(e.r_ap1 * 20)::int]
           || ' ' || l.apellidos[1 + floor(e.r_ap2 * 20)::int],
       CASE e.k WHEN 1 THEN 'GERENTE' WHEN 5 THEN 'ALMACENISTA' ELSE 'VENDEDOR' END,
       CASE WHEN e.s = 5 THEN date '2025-11-03' + floor(e.r_fecha * 25)::int
            ELSE greatest(s.fecha_apertura, date '2015-01-05' + floor(e.r_fecha * 3400)::int) END
FROM gen_emp e CROSS JOIN gen_lista l JOIN sucursal s ON s.id_sucursal = e.s
ORDER BY e.s, e.k;

-- 7. Clientes: 1-300 talleres, 301-340 flotillas, 341-2500 particulares ---------

CREATE TEMP TABLE gen_cli ON COMMIT DROP AS
SELECT i AS id_cliente,
       CASE WHEN i <= 300 THEN 'TALLER' WHEN i <= 340 THEN 'FLOTILLA' ELSE 'PARTICULAR' END AS tipo,
       random() AS r_nom, random() AS r_ap1, random() AS r_ap2, random() AS r_rfc,
       random() AS r_fnac, random() AS r_tel, random() AS r_cp, random() AS r_cred,
       random() AS r_suc, random() AS r_alta, random() AS r_frec, random() AS r_baja,
       random() AS r_fbaja
FROM generate_series(1, 2500) i;

-- Columnas derivadas, incluidas las ocultas que solo usa el generador:
-- frecuencia (probabilidad diaria de compra) y fecha_baja (P4).
CREATE TEMP TABLE gen_cli2 ON COMMIT DROP AS
SELECT g.*,
       CASE WHEN g.tipo = 'TALLER' THEN 0.06 + 0.30 * g.r_frec * sqrt(g.r_frec)
            WHEN g.tipo = 'FLOTILLA' THEN 0.03 + 0.10 * g.r_frec
            ELSE 0 END AS frecuencia,
       CASE WHEN g.tipo = 'TALLER' THEN CASE WHEN g.r_cred < 0.80 THEN (5 + floor(g.r_cred / 0.80 * 26)) * 1000 ELSE 0 END
            WHEN g.tipo = 'FLOTILLA' THEN (30 + floor(g.r_cred * 15) * 5) * 1000
            ELSE 0 END AS limite_credito
FROM (
    SELECT c.*,
           CASE WHEN c.suc = 5 THEN date '2025-12-01' + floor(c.r_alta * CASE WHEN c.tipo = 'PARTICULAR' THEN 360 ELSE 300 END)::int
                WHEN c.tipo = 'PARTICULAR' THEN date '2018-01-01' + floor(c.r_alta * 3250)::int
                ELSE date '2016-01-01' + floor(c.r_alta * 3500)::int END AS fecha_alta
    FROM (
        SELECT gc.*,
               CASE WHEN gc.tipo <> 'PARTICULAR' THEN  -- P2: más talleres en Tlalnepantla
                        CASE WHEN gc.r_suc < 0.22 THEN 1 WHEN gc.r_suc < 0.56 THEN 2 WHEN gc.r_suc < 0.76 THEN 3
                             WHEN gc.r_suc < 0.88 THEN 4 ELSE 5 END
                    ELSE
                        CASE WHEN gc.r_suc < 0.24 THEN 1 WHEN gc.r_suc < 0.52 THEN 2 WHEN gc.r_suc < 0.74 THEN 3
                             WHEN gc.r_suc < 0.88 THEN 4 ELSE 5 END
               END AS suc
        FROM gen_cli gc
    ) c
) g
ORDER BY g.id_cliente;

ALTER TABLE gen_cli2 ADD COLUMN fecha_baja date;
UPDATE gen_cli2 SET fecha_baja = greatest(fecha_alta + 120,
       CASE WHEN suc = 3 AND r_baja < 0.40 THEN date '2026-01-15' + floor(r_fbaja * 75)::int  -- P4 competidor
            WHEN r_baja < 0.15 THEN date '2025-11-01' + floor(r_fbaja * 240)::int             -- P4 general
       END)
WHERE tipo <> 'PARTICULAR' AND (r_baja < 0.15 OR (suc = 3 AND r_baja < 0.40));

INSERT INTO cliente (tipo, nombre, rfc, telefono, codigo_postal, limite_credito, dias_credito,
                     id_sucursal_alta, fecha_alta)
SELECT g.tipo,
       CASE g.tipo
           WHEN 'TALLER' THEN (ARRAY['Taller Mecánico', 'Servicio Automotriz', 'Taller', 'Mecánica Automotriz',
                                     'Autoservicio'])[1 + floor(g.r_nom * 5)::int]
                              || ' ' || l.apellidos[1 + floor(g.r_ap1 * 20)::int]
                              || CASE WHEN g.r_ap2 < 0.3 THEN ' e Hijos' ELSE '' END
           WHEN 'FLOTILLA' THEN (ARRAY['Transportes', 'Reparto', 'Logística', 'Taxis Ejecutivos',
                                       'Mensajería'])[1 + floor(g.r_nom * 5)::int]
                                || ' ' || l.apellidos[1 + floor(g.r_ap1 * 20)::int] || ' SA de CV'
           ELSE l.nombres[1 + floor(g.r_nom * 20)::int] || ' ' || l.apellidos[1 + floor(g.r_ap1 * 20)::int]
                || ' ' || l.apellidos[1 + floor(g.r_ap2 * 20)::int]
       END,
       CASE WHEN g.tipo <> 'PARTICULAR' THEN                 -- persona moral: 12 caracteres
                upper(translate(substr(md5('m' || g.id_cliente), 1, 3), '0123456789', 'GHIJKLMNOP'))
                || to_char(date '1990-01-01' + floor(g.r_fnac * 12000)::int, 'YYMMDD')
                || upper(lpad(to_hex(g.id_cliente), 3, '0'))
            WHEN g.r_rfc < 0.35 THEN                         -- persona física: 13 caracteres
                upper(translate(substr(md5('f' || g.id_cliente), 1, 4), '0123456789', 'GHIJKLMNOP'))
                || to_char(date '1955-01-01' + floor(g.r_fnac * 18000)::int, 'YYMMDD')
                || upper(lpad(to_hex(g.id_cliente), 3, '0'))
       END,                                                  -- la homoclave sale del id: RFC único
       '55' || lpad(floor(g.r_tel * 100000000)::bigint::text, 8, '0'),
       (54000 + floor(g.r_cp * 2000)::int)::text,
       g.limite_credito,
       CASE WHEN g.limite_credito = 0 THEN 0 WHEN g.tipo = 'FLOTILLA' OR g.r_cred >= 0.4 THEN 30 ELSE 15 END,
       g.suc,
       g.fecha_alta
FROM gen_cli2 g CROSS JOIN gen_lista l
ORDER BY g.id_cliente;

-- 8. Inventario al corte (30-nov-2026): cada producto en cada sucursal --------

CREATE TEMP TABLE gen_inv ON COMMIT DROP AS
SELECT s.id_sucursal, p.id_producto,
       random() AS r_exist, random() AS r_min, random() AS r_max, random() AS r_ubi
FROM sucursal s CROSS JOIN producto p
ORDER BY s.id_sucursal, p.id_producto;

INSERT INTO inventario (id_sucursal, id_producto, existencia, stock_minimo, stock_maximo, ubicacion)
SELECT id_sucursal, id_producto,
       floor(r_exist * 40)::int,
       3 + floor(r_min * 8)::int,
       (3 + floor(r_min * 8)::int) * (2 + floor(r_max * 3)::int),
       chr(65 + floor(r_ubi * 6)::int) || '-' || lpad((1 + floor(r_ubi * 120)::int % 20)::text, 2, '0')
FROM gen_inv
ORDER BY id_sucursal, id_producto;

-- 9. Calendario con los factores de cada día ----------------------------------

CREATE TEMP TABLE gen_dia ON COMMIT DROP AS
SELECT dia, mes_idx, dow, mes,
       CASE dow WHEN 6 THEN 1.4 WHEN 7 THEN 0.4 WHEN 5 THEN 1.1 ELSE 0.92 END            -- P5 semana
     * CASE WHEN dd BETWEEN 14 AND 16 OR dd >= 29 OR dd <= 2 THEN 1.25 ELSE 1 END        -- P5 quincena
     * CASE mes WHEN 1 THEN 0.85 WHEN 12 THEN 1.10 ELSE 1 END AS f_pub,                  -- P5 enero/diciembre
       CASE dow WHEN 7 THEN 0 WHEN 6 THEN 0.6 ELSE 1 END                                 -- talleres no compran en domingo
     * CASE mes WHEN 1 THEN 0.85 WHEN 12 THEN 1.10 ELSE 1 END AS f_b2b
FROM (
    SELECT d::date AS dia,
           (extract(year FROM d)::int - 2024) * 12 + extract(month FROM d)::int - 11 AS mes_idx,  -- dic-2024 = 1
           extract(isodow FROM d)::int AS dow,
           extract(month FROM d)::int AS mes,
           extract(day FROM d)::int AS dd
    FROM generate_series(date '2024-12-01', date '2026-11-30', interval '1 day') d
) x
ORDER BY dia;

-- 10. Tickets de público: cantidad esperada por día y sucursal -------------------

CREATE TEMP TABLE gen_pub_n ON COMMIT DROP AS
SELECT d.dia, d.mes_idx, d.dow, s.id_sucursal,
       8 * s.peso * d.f_pub
         * CASE WHEN s.id_sucursal = 5 THEN least(1.0, 0.3 + 0.12 * (d.mes_idx - 13)) ELSE 1 END  -- Tultitlán arranca
         * CASE WHEN s.id_sucursal = 3 AND d.mes_idx >= 14 THEN 0.85 ELSE 1 END                  -- P4 competidor
         AS esperado,
       random() AS r
FROM gen_dia d
JOIN (VALUES (1, 1.0), (2, 1.5), (3, 1.1), (4, 0.7), (5, 0.9)) s(id_sucursal, peso)              -- P2
  ON d.dia >= CASE s.id_sucursal WHEN 5 THEN date '2025-12-01' ELSE date '2024-12-01' END
ORDER BY d.dia, s.id_sucursal;

CREATE TEMP TABLE gen_pub ON COMMIT DROP AS
SELECT n.dia, n.mes_idx, n.dow, n.id_sucursal, k,
       random() AS r_cli, random() AS r_pcli, random() AS r_pago, random() AS r_canal,
       random() AS r_lin, random() AS r_desc, random() AS r_hora, random() AS r_cubre,
       random() AS r_scubre, random() AS r_vend
FROM gen_pub_n n CROSS JOIN LATERAL generate_series(1, floor(n.esperado + n.r)::int) k
ORDER BY n.dia, n.id_sucursal, k;

-- 11. Tickets de talleres y flotillas: cada día activo compran con su frecuencia --

CREATE TEMP TABLE gen_b2b_cand ON COMMIT DROP AS
SELECT c.id_cliente, c.tipo, c.suc, c.frecuencia, c.limite_credito, d.dia, d.mes_idx, d.dow, d.f_b2b,
       random() AS r
FROM gen_cli2 c
JOIN gen_dia d ON d.dia >= c.fecha_alta AND (c.fecha_baja IS NULL OR d.dia < c.fecha_baja)  -- P4
WHERE c.tipo <> 'PARTICULAR'
ORDER BY c.id_cliente, d.dia;

CREATE TEMP TABLE gen_b2b ON COMMIT DROP AS
SELECT b.id_cliente, b.tipo, b.suc, b.limite_credito, b.dia, b.mes_idx, b.dow,
       random() AS r_suc, random() AS r_pago, random() AS r_pago2, random() AS r_canal,
       random() AS r_lin, random() AS r_desc, random() AS r_hora, random() AS r_cubre,
       random() AS r_scubre, random() AS r_vend
FROM gen_b2b_cand b
WHERE b.r < b.frecuencia * b.f_b2b
ORDER BY b.id_cliente, b.dia;

-- 12. Todos los tickets juntos; el vendedor puede cubrir turno en otra sucursal (5 %)

CREATE TEMP TABLE gen_ticket (
    id_gen      serial,
    id_sucursal smallint,
    mes_idx     int,
    fecha_hora  timestamp,
    id_cliente  int,
    tipo        text,
    forma_pago  text,
    canal       text,
    id_empleado int,
    n_lineas    int,
    descuento   numeric
) ON COMMIT DROP;

INSERT INTO gen_ticket (id_sucursal, mes_idx, fecha_hora, id_cliente, tipo, forma_pago, canal,
                        id_empleado, n_lineas, descuento)
SELECT p.id_sucursal, p.mes_idx,
       p.dia + make_interval(secs => 32400 + p.r_hora * CASE WHEN p.dow = 7 THEN 18000 ELSE 36000 END),
       CASE WHEN p.r_cli < 0.30 AND c.fecha_alta <= p.dia THEN c.id_cliente END,  -- 30 % particulares registrados
       'PUBLICO',
       CASE WHEN p.r_pago < 0.55 THEN 'EFECTIVO' WHEN p.r_pago < 0.90 THEN 'TARJETA' ELSE 'TRANSFERENCIA' END,
       CASE WHEN p.r_canal < 0.95 THEN 'MOSTRADOR' ELSE 'TELEFONO' END,
       (CASE WHEN p.r_cubre < 0.05 THEN 1 + floor(p.r_scubre * 4)::int ELSE p.id_sucursal END - 1) * 5
           + 2 + floor(p.r_vend * 3)::int,
       1 + floor(p.r_lin * p.r_lin * 3)::int,                                    -- 1 a 3 renglones
       CASE WHEN p.r_desc < 0.05 THEN 5 ELSE 0 END
FROM gen_pub p
JOIN cliente c ON c.id_cliente = 341 + floor(p.r_pcli * 2160)::int
ORDER BY p.dia, p.id_sucursal, p.k;

INSERT INTO gen_ticket (id_sucursal, mes_idx, fecha_hora, id_cliente, tipo, forma_pago, canal,
                        id_empleado, n_lineas, descuento)
SELECT b.suc_ticket, b.mes_idx,
       b.dia + make_interval(secs => 28800 + b.r_hora * CASE WHEN b.dow = 6 THEN 21600 ELSE 36000 END),
       b.id_cliente, b.tipo,
       CASE WHEN b.limite_credito > 0 AND b.r_pago < CASE WHEN b.tipo = 'FLOTILLA' THEN 0.85 ELSE 0.65 END
                THEN 'CREDITO'
            WHEN b.r_pago2 < 0.5 THEN 'EFECTIVO' WHEN b.r_pago2 < 0.9 THEN 'TRANSFERENCIA' ELSE 'TARJETA' END,
       CASE WHEN b.r_canal < 0.5 THEN 'TELEFONO' WHEN b.r_canal < 0.75 THEN 'DOMICILIO' ELSE 'MOSTRADOR' END,
       (CASE WHEN b.r_cubre < 0.05 THEN 1 + floor(b.r_scubre * 4)::int ELSE b.suc_ticket END - 1) * 5
           + 2 + floor(b.r_vend * 3)::int,
       2 + floor(b.r_lin * CASE WHEN b.tipo = 'TALLER' THEN 4 ELSE 3 END)::int,  -- P7: 2 a 5 renglones
       CASE WHEN b.tipo = 'TALLER' THEN (ARRAY[10, 12, 15])[1 + floor(b.r_desc * 3)::int]  -- P7
            ELSE (ARRAY[8, 10, 12])[1 + floor(b.r_desc * 3)::int] END
FROM (SELECT *, CASE WHEN r_suc < 0.95 THEN suc ELSE 1 END AS suc_ticket FROM gen_b2b) b  -- 5 % en la matriz
ORDER BY b.id_cliente, b.dia;

-- 13. Renglones: el producto se elige con pesos que cambian por mes ---------------

CREATE TEMP TABLE gen_peso ON COMMIT DROP AS
SELECT mes_idx, id_producto,
       sum(w) OVER (PARTITION BY mes_idx ORDER BY id_producto)
         / sum(w) OVER (PARTITION BY mes_idx) AS hi   -- límite superior acumulado en [0, 1]
FROM (
    SELECT m.mes_idx, p.id_producto,
           (0.05 + g.r_pop * g.r_pop * sqrt(g.r_pop))::numeric(12,10)         -- popularidad sesgada
           * CASE                                                              -- P1 estacionalidad
                 WHEN c.clave = 'ELE' AND m.mes IN (12, 1, 2) THEN 1.6
                 WHEN c.clave = 'ENF' AND m.mes IN (4, 5) THEN 1.5
                 WHEN c.clave = 'ENF' AND m.mes IN (3, 6) THEN 1.2
                 WHEN c.clave IN ('SUS', 'CAR') AND m.mes BETWEEN 6 AND 9 THEN 1.4
                 WHEN c.clave = 'AFI' AND m.mes IN (12, 4) THEN 1.3
                 ELSE 1 END
           * CASE WHEN EXISTS (SELECT 1 FROM compatibilidad x                  -- P3 Tsuru y Sedán
                               WHERE x.id_producto = p.id_producto AND x.id_modelo IN (1, 10))
                  THEN power(0.97::numeric, m.mes_idx - 1) ELSE 1 END
           * CASE WHEN NOT p.activo AND m.mes_idx > 18 THEN 0 ELSE 1 END       -- descontinuados ya no se venden
           AS w
    FROM (SELECT DISTINCT mes_idx, mes FROM gen_dia) m
    CROSS JOIN producto p
    JOIN categoria c USING (id_categoria)
    JOIN gen_prod2 g USING (id_producto)
) x
WHERE w > 0;

CREATE INDEX ON gen_peso (mes_idx, hi);
ANALYZE gen_peso;

CREATE TEMP TABLE gen_linea ON COMMIT DROP AS
SELECT t.id_gen, t.mes_idx, t.tipo, t.descuento, random() AS r_prod, random() AS r_cant
FROM gen_ticket t CROSS JOIN LATERAL generate_series(1, t.n_lineas) k
ORDER BY t.id_gen, k;

CREATE TEMP TABLE gen_linea2 ON COMMIT DROP AS
SELECT l.*,
       (SELECT g.id_producto FROM gen_peso g
        WHERE g.mes_idx = l.mes_idx AND g.hi > l.r_prod::numeric
        ORDER BY g.hi, g.id_producto LIMIT 1) AS id_producto,
       CASE WHEN l.tipo = 'PUBLICO' THEN 1 + floor(l.r_cant * l.r_cant * l.r_cant * 4)::int   -- casi siempre 1
            ELSE 1 + floor(l.r_cant * l.r_cant * 6)::int END AS cantidad                     -- P7: hasta 6
FROM gen_linea l;

-- 14. Folio consecutivo por sucursal en orden cronológico, y carga de venta y detalle

CREATE TEMP TABLE gen_folio ON COMMIT DROP AS
SELECT id_gen, id_sucursal,
       row_number() OVER (PARTITION BY id_sucursal ORDER BY fecha_hora, id_gen)::int AS folio
FROM gen_ticket;

INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago, canal)
SELECT t.id_sucursal, f.folio, t.fecha_hora, t.id_cliente, t.id_empleado, t.forma_pago, t.canal
FROM gen_ticket t JOIN gen_folio f USING (id_gen)
ORDER BY t.id_sucursal, f.folio;

-- Carga masiva: la FK hacia la tabla particionada venta se revisa renglón por renglón
-- (~35 s para 130 000 renglones). Como recomienda el manual de PostgreSQL («Populating a
-- Database»), se quita durante la carga y se vuelve a crear al final, que la valida en una
-- sola pasada (< 1 s). Todo ocurre en la misma transacción: si un renglón no tuviera
-- ticket, el ADD CONSTRAINT fallaría y la carga completa se revertiría.
ALTER TABLE detalle_venta DROP CONSTRAINT fk_detalle_venta_venta;

-- Un producto repetido en el mismo ticket se acumula en un solo renglón (RN-10).
-- Precio y costo históricos: el valor vigente descontado por la inflación (P6).
INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario,
                           costo_unitario, descuento_pct)
SELECT f.id_sucursal, f.folio, l.id_producto, sum(l.cantidad),
       round(p.precio_lista * power(1.0037, l.mes_idx - 24), 2),
       round(p.costo * power(1.0037, l.mes_idx - 24), 2),
       l.descuento
FROM gen_linea2 l
JOIN gen_folio f USING (id_gen)
JOIN producto p USING (id_producto)
GROUP BY f.id_sucursal, f.folio, l.id_producto, p.precio_lista, p.costo, l.mes_idx, l.descuento
ORDER BY 1, 2, 3;

ALTER TABLE detalle_venta ADD CONSTRAINT fk_detalle_venta_venta FOREIGN KEY (id_sucursal, folio)
    REFERENCES venta ON DELETE CASCADE ON UPDATE NO ACTION;  -- misma definición que en 01_ddl.sql

-- 15. Compras a proveedor: casi a diario en cada sucursal abierta (lunes a sábado) --

CREATE TEMP TABLE gen_compra ON COMMIT DROP AS
SELECT d.dia, d.mes_idx, s.id_sucursal, random() AS r, random() AS r_prov, random() AS r_lin
FROM gen_dia d CROSS JOIN sucursal s
WHERE d.dia >= s.fecha_apertura AND d.dow < 7
ORDER BY d.dia, s.id_sucursal;

CREATE TEMP TABLE gen_compra2 ON COMMIT DROP AS
SELECT row_number() OVER (ORDER BY dia, id_sucursal)::int AS id_compra, *
FROM gen_compra
WHERE r < 0.8
ORDER BY dia, id_sucursal;

INSERT INTO compra (id_proveedor, folio_factura, id_sucursal, fecha)
SELECT 1 + floor(r_prov * 12)::int, 'F-' || lpad(id_compra::text, 6, '0'), id_sucursal, dia
FROM gen_compra2
ORDER BY id_compra;

CREATE TEMP TABLE gen_dcompra ON COMMIT DROP AS
SELECT c.id_compra, c.mes_idx, random() AS r_prod, random() AS r_cant, random() AS r_costo
FROM gen_compra2 c CROSS JOIN LATERAL generate_series(1, 2 + floor(c.r_lin * 5)::int) k
ORDER BY c.id_compra, k;

INSERT INTO detalle_compra (id_compra, id_producto, cantidad, costo_unitario)
SELECT d.id_compra, p.id_producto, sum(5 + floor(d.r_cant * 36)::int),
       round(min(p.costo * power(1.0037, d.mes_idx - 24) * (0.95 + 0.05 * d.r_costo::numeric)), 2)
FROM gen_dcompra d
JOIN producto p ON p.id_producto = 1 + floor(d.r_prod * (SELECT count(*) FROM producto))::int
GROUP BY d.id_compra, p.id_producto
ORDER BY 1, 2;

-- 16. Traspasos entre sucursales ------------------------------------------------

CREATE TEMP TABLE gen_trasp ON COMMIT DROP AS
SELECT i, random() AS r_fecha, random() AS r_o, random() AS r_d, random() AS r_p,
       random() AS r_c, random() AS r_e
FROM generate_series(1, 500) i;

INSERT INTO traspaso (id_sucursal_origen, id_sucursal_destino, id_producto, cantidad, fecha, estatus)
SELECT o,
       (o + floor(r_d * (n - 1))::int) % n + 1,  -- desplazamiento de 1 a n-1: nunca es el origen
       1 + floor(r_p * (SELECT count(*) FROM producto))::int,
       1 + floor(r_c * 10)::int,
       fecha,
       CASE WHEN fecha < date '2026-11-20' THEN 'RECIBIDO'
            WHEN r_e < 0.5 THEN 'SOLICITADO' ELSE 'ENVIADO' END
FROM (
    SELECT t.*, x.fecha, x.n, 1 + floor(t.r_o * x.n)::int AS o
    FROM gen_trasp t
    CROSS JOIN LATERAL (
        SELECT date '2024-12-01' + floor(t.r_fecha * 730)::int AS fecha,
               CASE WHEN date '2024-12-01' + floor(t.r_fecha * 730)::int < date '2025-12-01'
                    THEN 4 ELSE 5 END AS n                      -- antes de abrir Tultitlán solo hay 4
    ) x
) y
ORDER BY i;

-- 17. Contador de folios: el último emitido por cada sucursal -------------------

INSERT INTO folio_sucursal (id_sucursal, ultimo_folio)
SELECT s.id_sucursal, coalesce(max(v.folio), 0)
FROM sucursal s LEFT JOIN venta v USING (id_sucursal)
GROUP BY s.id_sucursal
ORDER BY s.id_sucursal;

COMMIT;

ANALYZE;  -- estadísticas frescas para el planificador (planes de 05_indices.sql)
