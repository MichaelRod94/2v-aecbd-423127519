-- 03_vistas_triggers.sql · Vistas de negocio, triggers y función de folio
--
-- Se ejecuta después de 02_carga.sql: los triggers solo afectan operaciones nuevas.
-- Si existieran durante la carga, cada renglón histórico descontaría inventario.
-- Los errores de negocio usan SQLSTATE 23514 (check_violation) y un nombre de
-- restricción, igual que un CHECK, para que la API los traduzca a 422.

SET client_encoding = 'UTF8';
SET client_min_messages = warning;

BEGIN;

-- Vistas ---------------------------------------------------------------------

DROP VIEW IF EXISTS v_ticket, v_reorden;

-- v_ticket: reconstruye la tabla plana de normalizacion.md uniendo las tablas por sus
-- llaves (prueba de descomposición sin pérdida) y calcula los derivados que no se guardan.
CREATE VIEW v_ticket AS
SELECT s.nombre AS sucursal,
       v.folio,
       v.fecha_hora,
       s.direccion AS direccion_sucursal,
       e.nombre AS vendedor,
       c.nombre AS cliente,
       c.rfc AS rfc_cliente,
       c.tipo AS tipo_cliente,
       v.forma_pago,
       p.sku,
       p.fabricante,
       p.numero_parte,
       p.descripcion,
       cat.clave || ' ' || cat.nombre AS categoria,
       ap.aplica_a,
       d.cantidad,
       d.precio_unitario,
       d.descuento_pct,
       round(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100), 2) AS importe,
       sum(round(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100), 2))
           OVER (PARTITION BY v.id_sucursal, v.folio) AS total_ticket
FROM venta v
JOIN sucursal s USING (id_sucursal)
JOIN empleado e USING (id_empleado)
LEFT JOIN cliente c USING (id_cliente)
JOIN detalle_venta d USING (id_sucursal, folio)
JOIN producto p USING (id_producto)
JOIN categoria cat USING (id_categoria)
LEFT JOIN LATERAL (
    SELECT string_agg(mv.nombre || ' ' || mo.nombre || ' ' || x.anio_desde || '-' || x.anio_hasta, ', '
                      ORDER BY mv.nombre, mo.nombre) AS aplica_a
    FROM compatibilidad x
    JOIN modelo_vehiculo mo USING (id_modelo)
    JOIN marca_vehiculo mv USING (id_marca)
    WHERE x.id_producto = d.id_producto
) ap ON true;

-- v_reorden: lo que cada sucursal debe pedir hoy (existencia por debajo del mínimo).
CREATE VIEW v_reorden AS
SELECT s.clave AS sucursal,
       p.sku,
       p.descripcion,
       p.fabricante,
       i.existencia,
       i.stock_minimo,
       i.stock_maximo,
       i.stock_maximo - i.existencia AS cantidad_a_pedir
FROM inventario i
JOIN sucursal s USING (id_sucursal)
JOIN producto p USING (id_producto)
WHERE i.existencia < i.stock_minimo
  AND p.activo;

-- Folio --------------------------------------------------------------------------

-- Siguiente folio de una sucursal (RN-16). El UPDATE bloquea la fila del contador
-- hasta el fin de la transacción: dos ventas simultáneas nunca obtienen el mismo folio.
CREATE OR REPLACE FUNCTION fn_siguiente_folio(p_id_sucursal smallint)
RETURNS integer
LANGUAGE plpgsql AS $$
DECLARE
    v_folio integer;
BEGIN
    UPDATE folio_sucursal
       SET ultimo_folio = ultimo_folio + 1
     WHERE id_sucursal = p_id_sucursal
    RETURNING ultimo_folio INTO v_folio;

    IF v_folio IS NULL THEN
        RAISE EXCEPTION 'La sucursal % no existe', p_id_sucursal
            USING ERRCODE = '23503';
    END IF;
    RETURN v_folio;
END;
$$;

-- Triggers de detalle_venta -------------------------------------------------------

-- RN-08 y RN-13: antes de guardar un renglón, rechaza productos dados de baja y, si no
-- trae precio o costo, toma los vigentes del producto. BEFORE porque modifica la fila.
CREATE OR REPLACE FUNCTION fn_detalle_venta_precio()
RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_precio numeric(12,2);
    v_costo  numeric(12,2);
    v_activo boolean;
BEGIN
    SELECT precio_lista, costo, activo
      INTO v_precio, v_costo, v_activo
      FROM producto
     WHERE id_producto = NEW.id_producto;

    IF FOUND AND NOT v_activo THEN
        RAISE EXCEPTION 'El producto % está dado de baja y no se puede vender', NEW.id_producto
            USING ERRCODE = '23514', CONSTRAINT = 'rn13_producto_activo';
    END IF;

    NEW.precio_unitario := coalesce(NEW.precio_unitario, v_precio);
    NEW.costo_unitario  := coalesce(NEW.costo_unitario, v_costo);
    RETURN NEW;  -- si el producto no existe, la FK lo rechaza después
END;
$$;

CREATE OR REPLACE TRIGGER trg_detalle_venta_precio
BEFORE INSERT ON detalle_venta
FOR EACH ROW EXECUTE FUNCTION fn_detalle_venta_precio();

-- RN-04: cada renglón vendido descuenta la existencia de la sucursal del ticket; si se
-- borra (o se borra el ticket, por la cascada), la repone. AFTER porque actúa sobre otra
-- tabla. Si la existencia quedara negativa, ck_inventario_existencia rechaza la venta.
CREATE OR REPLACE FUNCTION fn_detalle_venta_inventario()
RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP IN ('DELETE', 'UPDATE') THEN
        UPDATE inventario
           SET existencia = existencia + OLD.cantidad
         WHERE id_sucursal = OLD.id_sucursal AND id_producto = OLD.id_producto;
    END IF;

    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        UPDATE inventario
           SET existencia = existencia - NEW.cantidad
         WHERE id_sucursal = NEW.id_sucursal AND id_producto = NEW.id_producto;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'El producto % no se maneja en la sucursal %', NEW.id_producto, NEW.id_sucursal
                USING ERRCODE = '23514', CONSTRAINT = 'rn04_producto_en_sucursal';
        END IF;
    END IF;

    RETURN NULL;  -- en un trigger AFTER el valor de retorno se ignora
END;
$$;

CREATE OR REPLACE TRIGGER trg_detalle_venta_inventario
AFTER INSERT OR DELETE OR UPDATE OF cantidad, id_producto ON detalle_venta
FOR EACH ROW EXECUTE FUNCTION fn_detalle_venta_inventario();

-- Trigger de detalle_compra -------------------------------------------------------

-- RN-05: cada renglón comprado suma existencia en la sucursal que recibe la factura.
-- Si el producto nunca se había manejado en esa sucursal, crea su registro de inventario.
CREATE OR REPLACE FUNCTION fn_detalle_compra_inventario()
RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO inventario (id_sucursal, id_producto, existencia, stock_minimo, stock_maximo)
    SELECT c.id_sucursal, NEW.id_producto, NEW.cantidad, 0, NEW.cantidad
      FROM compra c
     WHERE c.id_compra = NEW.id_compra
    ON CONFLICT (id_sucursal, id_producto)
    DO UPDATE SET existencia = inventario.existencia + EXCLUDED.existencia;

    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_detalle_compra_inventario
AFTER INSERT ON detalle_compra
FOR EACH ROW EXECUTE FUNCTION fn_detalle_compra_inventario();

COMMIT;
