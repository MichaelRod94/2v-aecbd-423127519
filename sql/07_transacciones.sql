-- 07_transacciones.sql · Venta con savepoints y traspaso entre sucursales con commit en dos fases
--
-- Se ejecuta con psql (usa \gset y \echo). Requiere max_prepared_transactions > 0.
-- Los fenómenos de concurrencia necesitan dos sesiones simultáneas: están en
-- docs/concurrencia.md y se reproducen con evidencias/concurrencia.py.
-- Las fechas son explícitas (30-nov-2026, último día del periodo) para que estas operaciones
-- queden dentro de los 24 meses que analiza el modelo estrella.
-- Salida en evidencias/07_transacciones_salida.txt.

SET client_encoding = 'UTF8';

-- 1. Venta multitabla: BEGIN, SAVEPOINT, ROLLBACK TO y COMMIT ------------------------
-- Toca folio_sucursal (folio), venta (encabezado), detalle_venta (renglones) e
-- inventario (lo descuenta el trigger de 03).

\echo '== 1. Venta a crédito en Tlalnepantla con un renglón que falla'
SELECT min(id_empleado) AS vendedor FROM empleado WHERE id_sucursal_base = 2 AND puesto = 'VENDEDOR' \gset
SELECT min(id_cliente) AS taller FROM cliente WHERE tipo = 'TALLER' AND limite_credito > 0 \gset
SELECT min(id_producto) AS pieza_a FROM inventario WHERE id_sucursal = 2 AND existencia >= 10 \gset
SELECT min(id_producto) AS pieza_b FROM inventario
WHERE id_sucursal = 2 AND existencia BETWEEN 2 AND 9 AND id_producto <> :pieza_a \gset

\echo 'Antes:'
SELECT id_producto, existencia FROM inventario
WHERE id_sucursal = 2 AND id_producto IN (:pieza_a, :pieza_b) ORDER BY 1;
SELECT ultimo_folio FROM folio_sucursal WHERE id_sucursal = 2;

BEGIN;
SELECT fn_siguiente_folio(2::smallint) AS folio \gset
INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago)
VALUES (2, :folio, '2026-11-30 18:50', :taller, :vendedor, 'CREDITO');
INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad) VALUES (2, :folio, :pieza_a, 2);

SAVEPOINT renglon_2;
\echo 'El taller pide 50 piezas B y no hay tantas (error esperado):'
\set ON_ERROR_STOP off
INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad) VALUES (2, :folio, :pieza_b, 50);
\set ON_ERROR_STOP on
ROLLBACK TO SAVEPOINT renglon_2;  -- se deshace solo ese renglón; el ticket sigue abierto

\echo 'Se le vende lo que hay en mostrador: 2 piezas B'
INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad) VALUES (2, :folio, :pieza_b, 2);
COMMIT;

\echo 'Después: ticket confirmado, existencias descontadas y folio consumido'
SELECT folio, sku, cantidad, precio_unitario, importe, total_ticket
FROM v_ticket WHERE sucursal = 'Tlalnepantla' AND folio = :folio ORDER BY sku;
SELECT id_producto, existencia FROM inventario
WHERE id_sucursal = 2 AND id_producto IN (:pieza_a, :pieza_b) ORDER BY 1;
SELECT ultimo_folio FROM folio_sucursal WHERE id_sucursal = 2;

-- 2. Commit en dos fases: traspaso de Tlalnepantla a Naucalpan ----------------------
-- Simula que cada sucursal es un servidor: la parte de TLA y la de NAU son dos
-- transacciones distintas. Esta sesión hace de coordinador.

\echo '== 2. Traspaso de 5 piezas TLA -> NAU con 2PC'
SELECT min(i.id_producto) AS pieza_t
FROM inventario i JOIN inventario j ON j.id_producto = i.id_producto AND j.id_sucursal = 4
WHERE i.id_sucursal = 2 AND i.existencia >= 10 AND i.id_producto <> :pieza_a \gset

\echo 'Antes:'
SELECT id_sucursal, existencia FROM inventario WHERE id_producto = :pieza_t AND id_sucursal IN (2, 4) ORDER BY 1;

-- Fase 1 (preparación): cada nodo hace su parte y la deja lista, sin confirmar.
BEGIN;  -- nodo TLA
UPDATE inventario SET existencia = existencia - 5 WHERE id_sucursal = 2 AND id_producto = :pieza_t;
INSERT INTO traspaso (id_sucursal_origen, id_sucursal_destino, id_producto, cantidad, fecha, estatus)
VALUES (2, 4, :pieza_t, 5, '2026-11-30', 'RECIBIDO');
PREPARE TRANSACTION 'traspaso_tla';  -- voto «listo»: los cambios sobreviven incluso a un reinicio

BEGIN;  -- nodo NAU
UPDATE inventario SET existencia = existencia + 5 WHERE id_sucursal = 4 AND id_producto = :pieza_t;
PREPARE TRANSACTION 'traspaso_nau';

\echo 'Ambos votaron «listo»; esperan la decisión del coordinador:'
SELECT gid, database FROM pg_prepared_xacts ORDER BY gid;

-- Fase 2 (decisión): todos votaron listo, así que se confirma en ambos.
COMMIT PREPARED 'traspaso_tla';
COMMIT PREPARED 'traspaso_nau';

\echo 'Después (TLA -5, NAU +5):'
SELECT id_sucursal, existencia FROM inventario WHERE id_producto = :pieza_t AND id_sucursal IN (2, 4) ORDER BY 1;

-- 3. 2PC que aborta: el origen no puede preparar ---------------------------------------

\echo '== 3. Traspaso de 500 piezas: NAU prepara, TLA no tiene existencia y vota «abortar»'
BEGIN;  -- nodo NAU
UPDATE inventario SET existencia = existencia + 500 WHERE id_sucursal = 4 AND id_producto = :pieza_t;
PREPARE TRANSACTION 'traspaso2_nau';

BEGIN;  -- nodo TLA
\set ON_ERROR_STOP off
UPDATE inventario SET existencia = existencia - 500 WHERE id_sucursal = 2 AND id_producto = :pieza_t;
PREPARE TRANSACTION 'traspaso2_tla';  -- la transacción ya falló: PREPARE responde ROLLBACK (voto «abortar»)
\set ON_ERROR_STOP on

\echo 'Solo NAU quedó preparada:'
SELECT gid FROM pg_prepared_xacts ORDER BY gid;

ROLLBACK PREPARED 'traspaso2_nau';  -- decisión global: abortar en todos los nodos

\echo 'Después (sin cambios respecto al paso 2) y sin transacciones pendientes:'
SELECT id_sucursal, existencia FROM inventario WHERE id_producto = :pieza_t AND id_sucursal IN (2, 4) ORDER BY 1;
SELECT count(*) AS preparadas_pendientes FROM pg_prepared_xacts;
