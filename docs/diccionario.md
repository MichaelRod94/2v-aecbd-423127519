# Diccionario de datos

Esquema `public` (transaccional) en PostgreSQL 16. El modelo estrella vive aparte, en el schema `dw`. Diagrama: [`er.mmd`](er.mmd) / `er.png`.

## Convenciones

| Elemento | Convención |
|---|---|
| Nombres | Español, `snake_case`, en singular |
| Llaves sustitutas | `GENERATED ALWAYS AS IDENTITY`, salvo `sucursal.id_sucursal`, que se asigna a mano porque es el valor de cada partición |
| Dinero | `numeric(12,2)`: exacto, sin errores de redondeo binario. Los precios incluyen IVA |
| Fecha y hora | `timestamp(0)` sin zona horaria, en hora local de la sucursal (México no tiene horario de verano desde 2022). `date_trunc` y `::date` sobre `timestamp` son inmutables y se pueden indexar |
| Catálogos de valores | `varchar` + `CHECK … IN (…)` en lugar de `ENUM`: agregar un valor es un `ALTER … CHECK`, sin recrear el tipo |
| Nombres de restricciones | `pk_<tabla>`, `fk_<tabla>_<referida>`, `uq_<tabla>_<columnas>`, `ck_<tabla>_<regla>`. La API devuelve este nombre en los errores 409 y 422 |
| Acciones referenciales | `ON UPDATE NO ACTION` en todas: las llaves sustitutas no cambian. `ON DELETE` según la tabla de la sección final |

## sucursal
Tienda física de la cadena. Catálogo replicado en todos los nodos (módulo D). ~5 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_sucursal | smallint | No | — | `pk_sucursal` | Identificador; es el valor de la partición LIST de venta y detalle_venta |
| clave | char(3) | No | — | `uq_sucursal_clave`, `ck_sucursal_clave` (`^[A-Z]{3}$`) | Clave corta (IZC, TLA, ECA, NAU, TUL) |
| nombre | varchar(60) | No | — | | Nombre comercial |
| municipio | varchar(60) | No | — | | Municipio donde opera |
| direccion | varchar(150) | No | — | | Calle, número y colonia |
| fecha_apertura | date | No | — | | Primer día de operación; no hay ventas antes de esta fecha |

## folio_sucursal
Contador del último folio emitido por sucursal. Está separado de `sucursal` para que el catálogo replicado no cambie con cada venta: el contador es local a cada nodo. 1 fila por sucursal.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_sucursal | smallint | No | — | `pk_folio_sucursal`, `fk_folio_sucursal_sucursal` (CASCADE) | Sucursal dueña del contador |
| ultimo_folio | integer | No | 0 | `ck_folio_sucursal_folio` (≥ 0) | Último folio asignado. Un `UPDATE … RETURNING` lo incrementa y bloquea la fila, así que dos ventas simultáneas no obtienen el mismo folio |

## empleado
Personal de las sucursales. ~25 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_empleado | integer | No | identity | `pk_empleado` | Identificador |
| id_sucursal_base | smallint | No | — | `fk_empleado_sucursal` (RESTRICT) | Sucursal a la que pertenece. Puede vender en otra al cubrir turnos, por eso la venta guarda su propia sucursal |
| nombre | varchar(80) | No | — | | Nombre completo |
| puesto | varchar(12) | No | 'VENDEDOR' | `ck_empleado_puesto` (VENDEDOR, GERENTE, ALMACENISTA) | Puesto |
| fecha_ingreso | date | No | — | | Fecha de contratación |
| activo | boolean | No | true | | false = baja lógica; se conserva por el historial de ventas |

## cliente
Clientes identificados. Las ventas a público en general no tienen cliente. ~2 500 filas (≈300 talleres y 40 flotillas).

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_cliente | integer | No | identity | `pk_cliente` | Identificador |
| tipo | varchar(10) | No | 'PARTICULAR' | `ck_cliente_tipo` (PARTICULAR, TALLER, FLOTILLA) | Segmento comercial |
| nombre | varchar(120) | No | — | | Nombre o razón social |
| rfc | varchar(13) | Sí | — | `uq_cliente_rfc`, `ck_cliente_rfc` (`^[A-ZÑ&]{3,4}[0-9]{6}[A-Z0-9]{3}$`) | RFC (12 caracteres persona moral, 13 persona física). Nulo si el particular no lo da; `UNIQUE` admite varios nulos |
| telefono | char(10) | Sí | — | `ck_cliente_telefono` (`^[0-9]{10}$`) | Teléfono a 10 dígitos |
| codigo_postal | char(5) | Sí | — | `ck_cliente_cp` (`^[0-9]{5}$`) | Código postal |
| limite_credito | numeric(12,2) | No | 0 | `ck_cliente_limite` (≥ 0) | Monto máximo a crédito |
| dias_credito | smallint | No | 0 | `ck_cliente_dias` (0 a 60) | Plazo de pago |
| id_sucursal_alta | smallint | No | — | `fk_cliente_sucursal` (RESTRICT) | Sucursal donde se registró |
| fecha_alta | date | No | `current_date` | | Fecha de registro |

Restricción de tabla `ck_cliente_credito`: `limite_credito = 0 OR tipo IN ('TALLER','FLOTILLA')`.

## categoria
Familias de producto. ~10 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_categoria | smallint | No | identity | `pk_categoria` | Identificador |
| clave | varchar(3) | No | — | `uq_categoria_clave`, `ck_categoria_clave` (`^[A-Z]{3}$`) | Clave corta (FRE, SUS, AFI, ENF, ELE, FIL, LUB…) |
| nombre | varchar(40) | No | — | `uq_categoria_nombre` | Nombre de la categoría |

## producto
Catálogo de refacciones. CRUD de la API. ~200 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_producto | integer | No | identity | `pk_producto` | Identificador |
| sku | varchar(12) | No | — | `uq_producto_sku`, `ck_producto_sku` (`^[A-Z]{3}-[0-9]{4}$`) | Código interno. El prefijo es la familia al momento del alta; no se usa para deducir la categoría |
| fabricante | varchar(40) | No | — | `uq_producto_fabricante_parte` | Marca del fabricante de la pieza (Wagner, NGK, LTH…) |
| numero_parte | varchar(30) | No | — | `uq_producto_fabricante_parte` | Número de parte del fabricante; con `fabricante` forma la segunda llave candidata |
| descripcion | varchar(150) | No | — | | Descripción comercial |
| id_categoria | smallint | No | — | `fk_producto_categoria` (RESTRICT) | Categoría |
| unidad | varchar(3) | No | 'PZA' | `ck_producto_unidad` (PZA, JGO, LT, KIT) | Unidad de venta |
| costo | numeric(12,2) | No | — | `ck_producto_precio` | Costo de reposición vigente |
| precio_lista | numeric(12,2) | No | — | `ck_producto_precio` | Precio de venta vigente, IVA incluido |
| activo | boolean | No | true | | false = descontinuado; no se puede vender (RN-13) |

Restricción de tabla `ck_producto_precio`: `costo > 0 AND precio_lista >= costo`.

## marca_vehiculo
Marcas de vehículos. ~10 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_marca | smallint | No | identity | `pk_marca_vehiculo` | Identificador |
| nombre | varchar(30) | No | — | `uq_marca_vehiculo_nombre` | Nissan, Chevrolet, Volkswagen… |

## modelo_vehiculo
Modelos por marca. ~40 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_modelo | smallint | No | identity | `pk_modelo_vehiculo` | Identificador |
| id_marca | smallint | No | — | `fk_modelo_vehiculo_marca` (RESTRICT), `uq_modelo_vehiculo_marca_nombre` | Marca |
| nombre | varchar(40) | No | — | `uq_modelo_vehiculo_marca_nombre` | Nombre del modelo. Puede repetirse entre marcas, no dentro de una marca |

## compatibilidad
Relación N:M entre producto y modelo de vehículo, con rango de años. ~800 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_producto | integer | No | — | `pk_compatibilidad`, `fk_compatibilidad_producto` (CASCADE) | Producto |
| id_modelo | smallint | No | — | `pk_compatibilidad`, `fk_compatibilidad_modelo` (RESTRICT) | Modelo compatible |
| anio_desde | smallint | No | — | `ck_compatibilidad_anios` | Primer año-modelo compatible |
| anio_hasta | smallint | No | — | `ck_compatibilidad_anios` | Último año-modelo compatible |

Restricción de tabla `ck_compatibilidad_anios`: `anio_desde >= 1960 AND anio_desde <= anio_hasta AND anio_hasta <= 2027`. Un producto sin filas aquí es universal (aceites, aditivos).

## proveedor
Distribuidores. ~12 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_proveedor | smallint | No | identity | `pk_proveedor` | Identificador |
| razon_social | varchar(120) | No | — | | Razón social |
| rfc | varchar(12) | No | — | `uq_proveedor_rfc`, `ck_proveedor_rfc` (`^[A-ZÑ&]{3}[0-9]{6}[A-Z0-9]{3}$`) | RFC de persona moral |
| telefono | char(10) | No | — | `ck_proveedor_telefono` (`^[0-9]{10}$`) | Teléfono |
| dias_entrega | smallint | No | 1 | `ck_proveedor_dias` (0 a 30) | Días promedio de surtido |

## inventario
Existencia de cada producto en cada sucursal (N:M sucursal × producto). ~1 000 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_sucursal | smallint | No | — | `pk_inventario`, `fk_inventario_sucursal` (RESTRICT) | Sucursal |
| id_producto | integer | No | — | `pk_inventario`, `fk_inventario_producto` (CASCADE) | Producto |
| existencia | integer | No | 0 | `ck_inventario_existencia` (≥ 0) | Piezas disponibles. La actualizan los triggers de venta y compra |
| stock_minimo | integer | No | 0 | `ck_inventario_stock` | Punto de reorden |
| stock_maximo | integer | No | — | `ck_inventario_stock` | Tope de existencia |
| ubicacion | varchar(10) | Sí | — | | Pasillo y anaquel (p. ej. A-03) |

Restricción de tabla `ck_inventario_stock`: `stock_minimo >= 0 AND stock_maximo >= stock_minimo`.

## venta
Encabezado del ticket. Tabla transaccional principal. **Particionada por `LIST (id_sucursal)`**: `venta_izc`, `venta_tla`, `venta_eca`, `venta_nau`, `venta_tul`. ~60 000 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_sucursal | smallint | No | — | `pk_venta`, `fk_venta_sucursal` (RESTRICT) | Sucursal del ticket y llave de partición |
| folio | integer | No | — | `pk_venta`, `ck_venta_folio` (> 0) | Consecutivo dentro de la sucursal (RN-16) |
| fecha_hora | timestamp(0) | No | `localtimestamp(0)` | | Momento de la venta |
| id_cliente | integer | Sí | — | `fk_venta_cliente` (RESTRICT) | Cliente; nulo = público en general |
| id_empleado | integer | No | — | `fk_venta_empleado` (RESTRICT) | Vendedor que atendió |
| forma_pago | varchar(13) | No | 'EFECTIVO' | `ck_venta_forma_pago` (EFECTIVO, TARJETA, TRANSFERENCIA, CREDITO) | Forma de pago |
| canal | varchar(9) | No | 'MOSTRADOR' | `ck_venta_canal` (MOSTRADOR, TELEFONO, DOMICILIO) | Cómo se hizo el pedido |

Restricción de tabla `ck_venta_credito`: `forma_pago <> 'CREDITO' OR id_cliente IS NOT NULL`. El total no se guarda: lo calcula la vista `v_ticket`.

## detalle_venta
Renglones del ticket (N:M venta × producto). **Particionada por `LIST (id_sucursal)`**, con las mismas particiones que `venta` (fragmentación derivada). ~150 000 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_sucursal | smallint | No | — | `pk_detalle_venta`, `fk_detalle_venta_venta` (CASCADE) | Sucursal del ticket y llave de partición |
| folio | integer | No | — | `pk_detalle_venta`, `fk_detalle_venta_venta` (CASCADE) | Folio del ticket |
| id_producto | integer | No | — | `pk_detalle_venta`, `fk_detalle_venta_producto` (RESTRICT) | Producto vendido |
| cantidad | integer | No | — | `ck_detalle_venta_cantidad` (> 0) | Piezas vendidas |
| precio_unitario | numeric(12,2) | No | — | `ck_detalle_venta_precio` (> 0) | Precio cobrado por pieza, IVA incluido. Si no se envía, el trigger pone el precio de lista vigente |
| costo_unitario | numeric(12,2) | No | — | `ck_detalle_venta_costo` (> 0) | Costo del producto al momento de la venta (para el margen histórico). Lo pone el trigger |
| descuento_pct | numeric(4,2) | No | 0 | `ck_detalle_venta_descuento` (0 a 30) | Descuento del renglón, en porcentaje |

Importe del renglón (derivado, no se guarda): `cantidad × precio_unitario × (1 − descuento_pct / 100)`.

## compra
Encabezado de la factura de proveedor recibida en una sucursal. ~3 000 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_compra | integer | No | identity | `pk_compra` | Identificador |
| id_proveedor | smallint | No | — | `fk_compra_proveedor` (RESTRICT), `uq_compra_factura` | Proveedor |
| folio_factura | varchar(20) | No | — | `uq_compra_factura` | Folio de la factura del proveedor |
| id_sucursal | smallint | No | — | `fk_compra_sucursal` (RESTRICT) | Sucursal que recibe |
| fecha | date | No | `current_date` | | Fecha de recepción |

## detalle_compra
Renglones de la factura de proveedor. ~10 000 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_compra | integer | No | — | `pk_detalle_compra`, `fk_detalle_compra_compra` (CASCADE) | Compra |
| id_producto | integer | No | — | `pk_detalle_compra`, `fk_detalle_compra_producto` (RESTRICT) | Producto |
| cantidad | integer | No | — | `ck_detalle_compra_cantidad` (> 0) | Piezas recibidas |
| costo_unitario | numeric(12,2) | No | — | `ck_detalle_compra_costo` (> 0) | Costo facturado por pieza |

## traspaso
Movimiento de mercancía entre sucursales. ~500 filas.

| Columna | Tipo | Nulo | Default | Restricciones | Descripción |
|---|---|---|---|---|---|
| id_traspaso | integer | No | identity | `pk_traspaso` | Identificador |
| id_sucursal_origen | smallint | No | — | `fk_traspaso_origen` (RESTRICT), `ck_traspaso_sucursales` | Sucursal que envía |
| id_sucursal_destino | smallint | No | — | `fk_traspaso_destino` (RESTRICT), `ck_traspaso_sucursales` | Sucursal que recibe |
| id_producto | integer | No | — | `fk_traspaso_producto` (RESTRICT) | Producto |
| cantidad | integer | No | — | `ck_traspaso_cantidad` (> 0) | Piezas |
| fecha | date | No | `current_date` | | Fecha de solicitud |
| estatus | varchar(10) | No | 'SOLICITADO' | `ck_traspaso_estatus` (SOLICITADO, ENVIADO, RECIBIDO) | Estado del traspaso |

Restricción de tabla `ck_traspaso_sucursales`: `id_sucursal_origen <> id_sucursal_destino`.

## Acciones referenciales (ON DELETE)

| Llave foránea | Acción | Justificación |
|---|---|---|
| detalle_venta → venta | CASCADE | Composición: un renglón no existe sin su ticket. Al borrar el ticket, el trigger de borrado repone el inventario |
| detalle_compra → compra | CASCADE | Composición |
| compatibilidad → producto | CASCADE | La compatibilidad describe al producto; si el producto se elimina (solo es posible cuando no tiene historial), sobra |
| inventario → producto | CASCADE | Igual que la anterior |
| folio_sucursal → sucursal | CASCADE | El contador es parte de la sucursal |
| venta → cliente | RESTRICT | La información fiscal de una venta se conserva al menos 5 años; un cliente con ventas no se borra |
| detalle_venta, detalle_compra, traspaso → producto | RESTRICT | Un producto con historial no se borra: se da de baja con `activo = false` |
| venta → empleado | RESTRICT | Igual: baja lógica con `activo` |
| todas → sucursal, categoria, proveedor, marca y modelo | RESTRICT | Catálogos con historial; borrarlos dejaría huérfanos o perdería el historial |

## Trazabilidad: regla de negocio → restricción

| RN | Restricción o mecanismo | Tabla |
|---|---|---|
| RN-01 | `uq_producto_sku`, `uq_producto_fabricante_parte` | producto |
| RN-02 | `ck_producto_precio` | producto |
| RN-03 | `ck_inventario_existencia`, `ck_inventario_stock` | inventario |
| RN-04 | Trigger `trg_detalle_venta_inventario` (en `03_vistas_triggers.sql`) + `ck_inventario_existencia` | detalle_venta, inventario |
| RN-05 | Trigger `trg_detalle_compra_inventario` | detalle_compra, inventario |
| RN-06 | `ck_venta_credito` | venta |
| RN-07 | `ck_cliente_credito` | cliente |
| RN-08 | Trigger `trg_detalle_venta_precio` + `ck_detalle_venta_descuento` | detalle_venta |
| RN-09 | `ck_detalle_venta_cantidad`, `ck_detalle_compra_cantidad`, `ck_traspaso_cantidad` | detalle_venta, detalle_compra, traspaso |
| RN-10 | `pk_detalle_venta` | detalle_venta |
| RN-11 | `uq_compra_factura` | compra |
| RN-12 | `ck_compatibilidad_anios` | compatibilidad |
| RN-13 | Trigger `trg_detalle_venta_precio` (rechaza producto inactivo) | detalle_venta |
| RN-14 | `ck_traspaso_sucursales` | traspaso |
| RN-15 | `ck_cliente_rfc`, `ck_proveedor_rfc`, `ck_cliente_telefono`, `ck_proveedor_telefono` | cliente, proveedor |
| RN-16 | `pk_venta` + `folio_sucursal` | venta, folio_sucursal |
