-- 01_ddl.sql · Esquema transaccional de la refaccionaria (PostgreSQL 16)
--
-- 16 tablas con sus restricciones, según docs/diccionario.md.
-- venta y detalle_venta se particionan por LIST (id_sucursal): una partición por
-- sucursal (fragmentación horizontal primaria y derivada, ver docs/distribucion.md).
-- Todo corre en una sola transacción: si una sentencia falla, no queda nada a medias.
-- Se puede volver a ejecutar: primero borra las tablas si existen.

SET client_encoding = 'UTF8';
SET client_min_messages = warning;  -- oculta los avisos de DROP … IF EXISTS

BEGIN;

DROP SCHEMA IF EXISTS dw CASCADE;  -- el almacén (08) se reconstruye a partir de estas tablas

DROP TABLE IF EXISTS
    traspaso, detalle_compra, compra, detalle_venta, venta, inventario, proveedor,
    compatibilidad, modelo_vehiculo, marca_vehiculo, producto, categoria,
    cliente, empleado, folio_sucursal, sucursal
CASCADE;

-- Catálogos ----------------------------------------------------------------

CREATE TABLE sucursal (
    id_sucursal    smallint     NOT NULL,  -- asignado a mano: es el valor de cada partición
    clave          char(3)      NOT NULL,
    nombre         varchar(60)  NOT NULL,
    municipio      varchar(60)  NOT NULL,
    direccion      varchar(150) NOT NULL,
    fecha_apertura date         NOT NULL,
    CONSTRAINT pk_sucursal PRIMARY KEY (id_sucursal),
    CONSTRAINT uq_sucursal_clave UNIQUE (clave),
    CONSTRAINT ck_sucursal_clave CHECK (clave ~ '^[A-Z]{3}$')
);

-- Contador local de folios: separado de sucursal para que el catálogo replicado
-- no cambie con cada venta.
CREATE TABLE folio_sucursal (
    id_sucursal  smallint NOT NULL,
    ultimo_folio integer  NOT NULL DEFAULT 0,
    CONSTRAINT pk_folio_sucursal PRIMARY KEY (id_sucursal),
    CONSTRAINT fk_folio_sucursal_sucursal FOREIGN KEY (id_sucursal)
        REFERENCES sucursal ON DELETE CASCADE ON UPDATE NO ACTION,
    CONSTRAINT ck_folio_sucursal_folio CHECK (ultimo_folio >= 0)
);

CREATE TABLE categoria (
    id_categoria smallint    GENERATED ALWAYS AS IDENTITY,
    clave        varchar(3)  NOT NULL,
    nombre       varchar(40) NOT NULL,
    CONSTRAINT pk_categoria PRIMARY KEY (id_categoria),
    CONSTRAINT uq_categoria_clave UNIQUE (clave),
    CONSTRAINT uq_categoria_nombre UNIQUE (nombre),
    CONSTRAINT ck_categoria_clave CHECK (clave ~ '^[A-Z]{3}$')
);

CREATE TABLE producto (
    id_producto  integer       GENERATED ALWAYS AS IDENTITY,
    sku          varchar(12)   NOT NULL,
    fabricante   varchar(40)   NOT NULL,
    numero_parte varchar(30)   NOT NULL,
    descripcion  varchar(150)  NOT NULL,
    id_categoria smallint      NOT NULL,
    unidad       varchar(3)    NOT NULL DEFAULT 'PZA',
    costo        numeric(12,2) NOT NULL,
    precio_lista numeric(12,2) NOT NULL,  -- IVA incluido
    activo       boolean       NOT NULL DEFAULT true,
    CONSTRAINT pk_producto PRIMARY KEY (id_producto),
    CONSTRAINT uq_producto_sku UNIQUE (sku),                                   -- RN-01
    CONSTRAINT uq_producto_fabricante_parte UNIQUE (fabricante, numero_parte), -- RN-01
    CONSTRAINT fk_producto_categoria FOREIGN KEY (id_categoria)
        REFERENCES categoria ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_producto_sku CHECK (sku ~ '^[A-Z]{3}-[0-9]{4}$'),
    CONSTRAINT ck_producto_unidad CHECK (unidad IN ('PZA', 'JGO', 'LT', 'KIT')),
    CONSTRAINT ck_producto_precio CHECK (costo > 0 AND precio_lista >= costo)  -- RN-02
);

CREATE TABLE marca_vehiculo (
    id_marca smallint    GENERATED ALWAYS AS IDENTITY,
    nombre   varchar(30) NOT NULL,
    CONSTRAINT pk_marca_vehiculo PRIMARY KEY (id_marca),
    CONSTRAINT uq_marca_vehiculo_nombre UNIQUE (nombre)
);

CREATE TABLE modelo_vehiculo (
    id_modelo smallint    GENERATED ALWAYS AS IDENTITY,
    id_marca  smallint    NOT NULL,
    nombre    varchar(40) NOT NULL,
    CONSTRAINT pk_modelo_vehiculo PRIMARY KEY (id_modelo),
    CONSTRAINT uq_modelo_vehiculo_marca_nombre UNIQUE (id_marca, nombre),
    CONSTRAINT fk_modelo_vehiculo_marca FOREIGN KEY (id_marca)
        REFERENCES marca_vehiculo ON DELETE RESTRICT ON UPDATE NO ACTION
);

-- N:M producto × modelo. Un producto sin filas aquí es universal.
CREATE TABLE compatibilidad (
    id_producto integer  NOT NULL,
    id_modelo   smallint NOT NULL,
    anio_desde  smallint NOT NULL,
    anio_hasta  smallint NOT NULL,
    CONSTRAINT pk_compatibilidad PRIMARY KEY (id_producto, id_modelo),
    CONSTRAINT fk_compatibilidad_producto FOREIGN KEY (id_producto)
        REFERENCES producto ON DELETE CASCADE ON UPDATE NO ACTION,  -- describe al producto
    CONSTRAINT fk_compatibilidad_modelo FOREIGN KEY (id_modelo)
        REFERENCES modelo_vehiculo ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_compatibilidad_anios                                -- RN-12
        CHECK (anio_desde >= 1960 AND anio_desde <= anio_hasta AND anio_hasta <= 2027)
);

CREATE TABLE proveedor (
    id_proveedor smallint     GENERATED ALWAYS AS IDENTITY,
    razon_social varchar(120) NOT NULL,
    rfc          varchar(12)  NOT NULL,
    telefono     char(10)     NOT NULL,
    dias_entrega smallint     NOT NULL DEFAULT 1,
    CONSTRAINT pk_proveedor PRIMARY KEY (id_proveedor),
    CONSTRAINT uq_proveedor_rfc UNIQUE (rfc),
    CONSTRAINT ck_proveedor_rfc CHECK (rfc ~ '^[A-ZÑ&]{3}[0-9]{6}[A-Z0-9]{3}$'),  -- RN-15
    CONSTRAINT ck_proveedor_telefono CHECK (telefono ~ '^[0-9]{10}$'),
    CONSTRAINT ck_proveedor_dias CHECK (dias_entrega BETWEEN 0 AND 30)
);

-- Personas -----------------------------------------------------------------

CREATE TABLE empleado (
    id_empleado      integer     GENERATED ALWAYS AS IDENTITY,
    id_sucursal_base smallint    NOT NULL,
    nombre           varchar(80) NOT NULL,
    puesto           varchar(12) NOT NULL DEFAULT 'VENDEDOR',
    fecha_ingreso    date        NOT NULL,
    activo           boolean     NOT NULL DEFAULT true,
    CONSTRAINT pk_empleado PRIMARY KEY (id_empleado),
    CONSTRAINT fk_empleado_sucursal FOREIGN KEY (id_sucursal_base)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_empleado_puesto CHECK (puesto IN ('VENDEDOR', 'GERENTE', 'ALMACENISTA'))
);

CREATE TABLE cliente (
    id_cliente       integer       GENERATED ALWAYS AS IDENTITY,
    tipo             varchar(10)   NOT NULL DEFAULT 'PARTICULAR',
    nombre           varchar(120)  NOT NULL,
    rfc              varchar(13),             -- nulo: particular sin RFC
    telefono         char(10),
    codigo_postal    char(5),
    limite_credito   numeric(12,2) NOT NULL DEFAULT 0,
    dias_credito     smallint      NOT NULL DEFAULT 0,
    id_sucursal_alta smallint      NOT NULL,
    fecha_alta       date          NOT NULL DEFAULT current_date,
    CONSTRAINT pk_cliente PRIMARY KEY (id_cliente),
    CONSTRAINT uq_cliente_rfc UNIQUE (rfc),
    CONSTRAINT fk_cliente_sucursal FOREIGN KEY (id_sucursal_alta)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_cliente_tipo CHECK (tipo IN ('PARTICULAR', 'TALLER', 'FLOTILLA')),
    CONSTRAINT ck_cliente_rfc CHECK (rfc ~ '^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$'),  -- RN-15
    CONSTRAINT ck_cliente_telefono CHECK (telefono ~ '^[0-9]{10}$'),            -- RN-15
    CONSTRAINT ck_cliente_cp CHECK (codigo_postal ~ '^[0-9]{5}$'),
    CONSTRAINT ck_cliente_limite CHECK (limite_credito >= 0),
    CONSTRAINT ck_cliente_dias CHECK (dias_credito BETWEEN 0 AND 60),
    CONSTRAINT ck_cliente_credito                                                -- RN-07
        CHECK (limite_credito = 0 OR tipo IN ('TALLER', 'FLOTILLA'))
);

-- Operación ----------------------------------------------------------------

-- N:M sucursal × producto. Los triggers de 03 la actualizan con cada venta y compra.
CREATE TABLE inventario (
    id_sucursal  smallint    NOT NULL,
    id_producto  integer     NOT NULL,
    existencia   integer     NOT NULL DEFAULT 0,
    stock_minimo integer     NOT NULL DEFAULT 0,
    stock_maximo integer     NOT NULL,
    ubicacion    varchar(10),
    CONSTRAINT pk_inventario PRIMARY KEY (id_sucursal, id_producto),
    CONSTRAINT fk_inventario_sucursal FOREIGN KEY (id_sucursal)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT fk_inventario_producto FOREIGN KEY (id_producto)
        REFERENCES producto ON DELETE CASCADE ON UPDATE NO ACTION,
    CONSTRAINT ck_inventario_existencia CHECK (existencia >= 0),                  -- RN-03
    CONSTRAINT ck_inventario_stock CHECK (stock_minimo >= 0 AND stock_maximo >= stock_minimo)
);

-- Encabezado del ticket. La PK incluye la llave de partición, como exige PostgreSQL;
-- el folio es consecutivo dentro de cada sucursal (RN-16).
CREATE TABLE venta (
    id_sucursal smallint     NOT NULL,
    folio       integer      NOT NULL,
    fecha_hora  timestamp(0) NOT NULL DEFAULT localtimestamp(0),
    id_cliente  integer,                       -- nulo: público en general
    id_empleado integer      NOT NULL,
    forma_pago  varchar(13)  NOT NULL DEFAULT 'EFECTIVO',
    canal       varchar(9)   NOT NULL DEFAULT 'MOSTRADOR',
    CONSTRAINT pk_venta PRIMARY KEY (id_sucursal, folio),
    CONSTRAINT fk_venta_sucursal FOREIGN KEY (id_sucursal)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT fk_venta_cliente FOREIGN KEY (id_cliente)
        REFERENCES cliente ON DELETE RESTRICT ON UPDATE NO ACTION,  -- historial fiscal
    CONSTRAINT fk_venta_empleado FOREIGN KEY (id_empleado)
        REFERENCES empleado ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_venta_folio CHECK (folio > 0),
    CONSTRAINT ck_venta_forma_pago
        CHECK (forma_pago IN ('EFECTIVO', 'TARJETA', 'TRANSFERENCIA', 'CREDITO')),
    CONSTRAINT ck_venta_canal CHECK (canal IN ('MOSTRADOR', 'TELEFONO', 'DOMICILIO')),
    CONSTRAINT ck_venta_credito CHECK (forma_pago <> 'CREDITO' OR id_cliente IS NOT NULL)  -- RN-06
) PARTITION BY LIST (id_sucursal);

-- Sin partición DEFAULT: una venta de una sucursal sin partición debe fallar, no esconderse.
CREATE TABLE venta_izc PARTITION OF venta FOR VALUES IN (1);
CREATE TABLE venta_tla PARTITION OF venta FOR VALUES IN (2);
CREATE TABLE venta_eca PARTITION OF venta FOR VALUES IN (3);
CREATE TABLE venta_nau PARTITION OF venta FOR VALUES IN (4);
CREATE TABLE venta_tul PARTITION OF venta FOR VALUES IN (5);

-- Renglones del ticket (N:M venta × producto). Se particiona igual que venta:
-- cada renglón vive en la partición de su ticket (fragmentación derivada).
CREATE TABLE detalle_venta (
    id_sucursal     smallint      NOT NULL,
    folio           integer       NOT NULL,
    id_producto     integer       NOT NULL,
    cantidad        integer       NOT NULL,
    precio_unitario numeric(12,2) NOT NULL,  -- precio cobrado; si no viene, lo pone el trigger (RN-08)
    costo_unitario  numeric(12,2) NOT NULL,  -- costo a la fecha de la venta; lo pone el trigger
    descuento_pct   numeric(4,2)  NOT NULL DEFAULT 0,
    CONSTRAINT pk_detalle_venta PRIMARY KEY (id_sucursal, folio, id_producto),  -- RN-10
    CONSTRAINT fk_detalle_venta_venta FOREIGN KEY (id_sucursal, folio)
        REFERENCES venta ON DELETE CASCADE ON UPDATE NO ACTION,   -- composición
    CONSTRAINT fk_detalle_venta_producto FOREIGN KEY (id_producto)
        REFERENCES producto ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_detalle_venta_cantidad CHECK (cantidad > 0),                     -- RN-09
    CONSTRAINT ck_detalle_venta_precio CHECK (precio_unitario > 0),
    CONSTRAINT ck_detalle_venta_costo CHECK (costo_unitario > 0),
    CONSTRAINT ck_detalle_venta_descuento CHECK (descuento_pct BETWEEN 0 AND 30)   -- RN-08
) PARTITION BY LIST (id_sucursal);

CREATE TABLE detalle_venta_izc PARTITION OF detalle_venta FOR VALUES IN (1);
CREATE TABLE detalle_venta_tla PARTITION OF detalle_venta FOR VALUES IN (2);
CREATE TABLE detalle_venta_eca PARTITION OF detalle_venta FOR VALUES IN (3);
CREATE TABLE detalle_venta_nau PARTITION OF detalle_venta FOR VALUES IN (4);
CREATE TABLE detalle_venta_tul PARTITION OF detalle_venta FOR VALUES IN (5);

CREATE TABLE compra (
    id_compra     integer     GENERATED ALWAYS AS IDENTITY,
    id_proveedor  smallint    NOT NULL,
    folio_factura varchar(20) NOT NULL,
    id_sucursal   smallint    NOT NULL,  -- sucursal que recibe
    fecha         date        NOT NULL DEFAULT current_date,
    CONSTRAINT pk_compra PRIMARY KEY (id_compra),
    CONSTRAINT uq_compra_factura UNIQUE (id_proveedor, folio_factura),  -- RN-11
    CONSTRAINT fk_compra_proveedor FOREIGN KEY (id_proveedor)
        REFERENCES proveedor ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT fk_compra_sucursal FOREIGN KEY (id_sucursal)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION
);

CREATE TABLE detalle_compra (
    id_compra      integer       NOT NULL,
    id_producto    integer       NOT NULL,
    cantidad       integer       NOT NULL,
    costo_unitario numeric(12,2) NOT NULL,
    CONSTRAINT pk_detalle_compra PRIMARY KEY (id_compra, id_producto),
    CONSTRAINT fk_detalle_compra_compra FOREIGN KEY (id_compra)
        REFERENCES compra ON DELETE CASCADE ON UPDATE NO ACTION,  -- composición
    CONSTRAINT fk_detalle_compra_producto FOREIGN KEY (id_producto)
        REFERENCES producto ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_detalle_compra_cantidad CHECK (cantidad > 0),  -- RN-09
    CONSTRAINT ck_detalle_compra_costo CHECK (costo_unitario > 0)
);

CREATE TABLE traspaso (
    id_traspaso         integer     GENERATED ALWAYS AS IDENTITY,
    id_sucursal_origen  smallint    NOT NULL,
    id_sucursal_destino smallint    NOT NULL,
    id_producto         integer     NOT NULL,
    cantidad            integer     NOT NULL,
    fecha               date        NOT NULL DEFAULT current_date,
    estatus             varchar(10) NOT NULL DEFAULT 'SOLICITADO',
    CONSTRAINT pk_traspaso PRIMARY KEY (id_traspaso),
    CONSTRAINT fk_traspaso_origen FOREIGN KEY (id_sucursal_origen)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT fk_traspaso_destino FOREIGN KEY (id_sucursal_destino)
        REFERENCES sucursal ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT fk_traspaso_producto FOREIGN KEY (id_producto)
        REFERENCES producto ON DELETE RESTRICT ON UPDATE NO ACTION,
    CONSTRAINT ck_traspaso_cantidad CHECK (cantidad > 0),                                  -- RN-09
    CONSTRAINT ck_traspaso_estatus CHECK (estatus IN ('SOLICITADO', 'ENVIADO', 'RECIBIDO')),
    CONSTRAINT ck_traspaso_sucursales CHECK (id_sucursal_origen <> id_sucursal_destino)    -- RN-14
);

COMMIT;
