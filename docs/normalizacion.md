# Normalización · del registro de ventas en hoja de cálculo a FNBC

## 1. Tabla plana de partida

Antes de tener sistema, cada sucursal lleva sus ventas en una hoja de cálculo, un renglón por producto vendido. Los dos tickets del ejemplo tienen el **mismo folio (1021)** porque cada sucursal numera por su cuenta.

| folio | fecha_hora | sucursal | direccion_sucursal | vendedor | cliente | rfc_cliente | tipo_cliente | forma_pago | sku | fabricante | numero_parte | descripcion | categoria | aplica_a | cantidad | precio_unitario | descuento_pct | importe | total_ticket |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1021 | 2025-03-14 10:32 | Tlalnepantla | Av. Gustavo Baz 120 | Juan Pérez | Taller Hermanos Ruiz | THR1503124K7 | TALLER | CREDITO | FRE-0102 | Wagner | ZD1080 | Balata delantera cerámica | FRE Frenos | Nissan Tsuru 1992-2017, Nissan Sentra 2000-2006 | 2 | 685.00 | 10 | 1233.00 | 2687.40 |
| 1021 | 2025-03-14 10:32 | Tlalnepantla | Av. Gustavo Baz 120 | Juan Pérez | Taller Hermanos Ruiz | THR1503124K7 | TALLER | CREDITO | AFI-0040 | NGK | BKR6EIX | Bujía de iridio | AFI Afinación | Nissan Tsuru 1992-2017, Volkswagen Jetta 2008-2014 | 4 | 189.00 | 10 | 680.40 | 2687.40 |
| 1021 | 2025-03-14 10:32 | Tlalnepantla | Av. Gustavo Baz 120 | Juan Pérez | Taller Hermanos Ruiz | THR1503124K7 | TALLER | CREDITO | LUB-0007 | Mobil | M1-5W30-1L | Aceite sintético 5W-30, 1 L | LUB Lubricantes | (universal) | 4 | 215.00 | 10 | 774.00 | 2687.40 |
| 1021 | 2025-03-15 17:05 | Naucalpan | Av. 16 de Septiembre 45 | Ana López | | | | EFECTIVO | AFI-0040 | NGK | BKR6EIX | Bujía de iridio | AFI Afinación | Nissan Tsuru 1992-2017, Volkswagen Jetta 2008-2014 | 4 | 189.00 | 0 | 756.00 | 3591.00 |
| 1021 | 2025-03-15 17:05 | Naucalpan | Av. 16 de Septiembre 45 | Ana López | | | | EFECTIVO | FRE-0102 | Wagner | ZD1080 | Balata delantera cerámica | FRE Frenos | Nissan Tsuru 1992-2017, Nissan Sentra 2000-2006 | 1 | 685.00 | 0 | 685.00 | 3591.00 |
| 1021 | 2025-03-15 17:05 | Naucalpan | Av. 16 de Septiembre 45 | Ana López | | | | EFECTIVO | ELE-0011 | LTH | L-42-500 | Batería 12 V 42 placas | ELE Eléctrico | Nissan Tsuru 1992-2017, Chevrolet Aveo 2008-2017 | 1 | 2150.00 | 0 | 2150.00 | 3591.00 |

20 columnas, 6 filas. Problemas visibles:
- `aplica_a` es **multivaluado y compuesto**: una lista de vehículos, cada uno con marca, modelo y rango de años.
- `categoria` es **compuesto**: clave y nombre en una sola celda.
- `importe` y `total_ticket` son **derivados**: se calculan a partir de otras columnas.
- Las ventas a público en general dejan vacíos los datos del cliente.

## 2. Anomalías

| Tipo | Ejemplo con los datos de la tabla |
|---|---|
| **Inserción** | No se puede registrar un producto nuevo (ni sus vehículos compatibles) hasta que se venda. Tampoco se puede dar de alta un taller antes de su primera compra, ni la sucursal de Tultitlán antes de su primer ticket |
| **Actualización** | Si Tlalnepantla cambia de dirección, hay que modificar todos sus renglones. Si se corrige la descripción de AFI-0040 solo en la fila 2, la fila 4 queda contradictoria. Al corregir una cantidad hay que recalcular `total_ticket` en todas las filas del ticket |
| **Borrado** | Si se borra el ticket 1021 de Naucalpan (filas 4–6), desaparece la batería ELE-0011, su número de parte y su compatibilidad con el Aveo. Si se borran las ventas del Taller Hermanos Ruiz, se pierde su RFC |

## 3. Dependencias funcionales

Se expresan sobre los atributos atómicos: `categoria` se separa en `clave_categoria` y `nombre_categoria`, y cada vehículo de `aplica_a` en `marca_vehiculo`, `modelo`, `anio_desde` y `anio_hasta`.

| DF | Dependencia |
|---|---|
| DF-1 | sucursal → direccion_sucursal |
| DF-2 | (sucursal, folio) → fecha_hora, vendedor, cliente, forma_pago |
| DF-3 | cliente → rfc_cliente, tipo_cliente |
| DF-4 | rfc_cliente → cliente (cuando el cliente tiene RFC) |
| DF-5 | sku → fabricante, numero_parte, descripcion, clave_categoria |
| DF-6 | (fabricante, numero_parte) → sku |
| DF-7 | clave_categoria → nombre_categoria |
| DF-8 | (sucursal, folio, sku) → cantidad, precio_unitario, descuento_pct |
| DF-9 | (sku, marca_vehiculo, modelo) → anio_desde, anio_hasta |
| DF-10 | (cantidad, precio_unitario, descuento_pct) → importe (derivada) |
| DF-11 | (sucursal, folio) → total_ticket (derivada: suma de importes) |

**Dependencias que no existen** (las descartan las reglas del negocio):
- `folio ↛ …`: el folio 1021 existe en dos sucursales (RN-16). La llave del ticket es (sucursal, folio).
- `sku ↛ precio_unitario`: el mismo producto se vende a distinto precio según la fecha y el descuento (RN-08). El precio cobrado es un hecho del renglón.
- `vendedor ↛ sucursal`: un vendedor puede cubrir turnos en otra sucursal (ver FNBC).
- `modelo ↛ marca_vehiculo`: el nombre de un modelo puede repetirse entre marcas; el vehículo se identifica por (marca, modelo).

## 4. Primera forma normal (1FN)

1. Se atomiza `categoria` en `clave_categoria` y `nombre_categoria`.
2. El grupo repetitivo `aplica_a` pasa a su propia relación, con la llave del producto más la del vehículo.
3. No se almacenan los atributos derivados (`importe`, `total_ticket`); la vista `v_ticket` los calcula.
4. Llave de los renglones: (sucursal, folio, sku). El folio solo no basta.

**RENGLON_TICKET** (<u>sucursal, folio, sku</u>, direccion_sucursal, fecha_hora, vendedor, cliente, rfc_cliente, tipo_cliente, forma_pago, fabricante, numero_parte, descripcion, clave_categoria, nombre_categoria, cantidad, precio_unitario, descuento_pct). Son las mismas 6 filas, ahora con valores atómicos.

**APLICACION** (<u>sku, marca_vehiculo, modelo</u>, anio_desde, anio_hasta)

| sku | marca_vehiculo | modelo | anio_desde | anio_hasta |
|---|---|---|---|---|
| FRE-0102 | Nissan | Tsuru | 1992 | 2017 |
| FRE-0102 | Nissan | Sentra | 2000 | 2006 |
| AFI-0040 | Nissan | Tsuru | 1992 | 2017 |
| AFI-0040 | Volkswagen | Jetta | 2008 | 2014 |
| ELE-0011 | Nissan | Tsuru | 1992 | 2017 |
| ELE-0011 | Chevrolet | Aveo | 2008 | 2017 |

LUB-0007 no tiene filas: «universal» significa que no tiene restricción de vehículo, no que sea compatible con un vehículo llamado «universal».

## 5. Segunda forma normal (2FN)

En RENGLON_TICKET hay dependencias **parciales** de la llave (sucursal, folio, sku):
- DF-1: depende solo de `sucursal`.
- DF-2 (y, a través de `cliente`, DF-3): dependen solo de (sucursal, folio).
- DF-5 (y, a través de `clave_categoria`, DF-7): dependen solo de `sku`.

APLICACION ya está en 2FN: los años dependen de la llave completa.

**SUCURSAL** (<u>sucursal</u>, direccion_sucursal)

| sucursal | direccion_sucursal |
|---|---|
| Tlalnepantla | Av. Gustavo Baz 120 |
| Naucalpan | Av. 16 de Septiembre 45 |

**VENTA** (<u>sucursal, folio</u>, fecha_hora, vendedor, cliente, rfc_cliente, tipo_cliente, forma_pago)

| sucursal | folio | fecha_hora | vendedor | cliente | rfc_cliente | tipo_cliente | forma_pago |
|---|---|---|---|---|---|---|---|
| Tlalnepantla | 1021 | 2025-03-14 10:32 | Juan Pérez | Taller Hermanos Ruiz | THR1503124K7 | TALLER | CREDITO |
| Naucalpan | 1021 | 2025-03-15 17:05 | Ana López | | | | EFECTIVO |

**PRODUCTO** (<u>sku</u>, fabricante, numero_parte, descripcion, clave_categoria, nombre_categoria)

| sku | fabricante | numero_parte | descripcion | clave_categoria | nombre_categoria |
|---|---|---|---|---|---|
| FRE-0102 | Wagner | ZD1080 | Balata delantera cerámica | FRE | Frenos |
| AFI-0040 | NGK | BKR6EIX | Bujía de iridio | AFI | Afinación |
| LUB-0007 | Mobil | M1-5W30-1L | Aceite sintético 5W-30, 1 L | LUB | Lubricantes |
| ELE-0011 | LTH | L-42-500 | Batería 12 V 42 placas | ELE | Eléctrico |

**DETALLE_VENTA** (<u>sucursal, folio, sku</u>, cantidad, precio_unitario, descuento_pct)

| sucursal | folio | sku | cantidad | precio_unitario | descuento_pct |
|---|---|---|---|---|---|
| Tlalnepantla | 1021 | FRE-0102 | 2 | 685.00 | 10 |
| Tlalnepantla | 1021 | AFI-0040 | 4 | 189.00 | 10 |
| Tlalnepantla | 1021 | LUB-0007 | 4 | 215.00 | 10 |
| Naucalpan | 1021 | AFI-0040 | 4 | 189.00 | 0 |
| Naucalpan | 1021 | FRE-0102 | 1 | 685.00 | 0 |
| Naucalpan | 1021 | ELE-0011 | 1 | 2150.00 | 0 |

**APLICACION**: sin cambios.

## 6. Tercera forma normal (3FN)

Quedan dos dependencias **transitivas**:
- En VENTA: (sucursal, folio) → cliente → rfc_cliente, tipo_cliente (DF-3).
- En PRODUCTO: sku → clave_categoria → nombre_categoria (DF-7).

**CLIENTE** (<u>cliente</u>, rfc_cliente, tipo_cliente)

| cliente | rfc_cliente | tipo_cliente |
|---|---|---|
| Taller Hermanos Ruiz | THR1503124K7 | TALLER |

**VENTA** (<u>sucursal, folio</u>, fecha_hora, vendedor, cliente, forma_pago): `cliente` queda como referencia opcional; vacío significa público en general.

**CATEGORIA** (<u>clave_categoria</u>, nombre_categoria)

| clave_categoria | nombre_categoria |
|---|---|
| FRE | Frenos |
| AFI | Afinación |
| LUB | Lubricantes |
| ELE | Eléctrico |

**PRODUCTO** (<u>sku</u>, fabricante, numero_parte, descripcion, clave_categoria)

Esquema en 3FN: SUCURSAL, CLIENTE, VENTA, CATEGORIA, PRODUCTO, DETALLE_VENTA y APLICACION.

Cada descomposición es **sin pérdida**: el atributo común de las dos relaciones resultantes es llave de una de ellas (teorema de Heath). La vista `v_ticket` lo demuestra con datos: al unirlas por sus llaves reconstruye la tabla plana.

## 7. ¿Está en FNBC?

Sí. Una relación está en FNBC si todo determinante de una dependencia no trivial es superllave.

| Relación | Determinantes | ¿Son superllave? |
|---|---|---|
| SUCURSAL | sucursal | Sí |
| CLIENTE | cliente; rfc_cliente | Sí: ambos son llaves candidatas. El RFC admite nulos para particulares sin RFC, y `UNIQUE` permite varios nulos |
| VENTA | (sucursal, folio) | Sí |
| CATEGORIA | clave_categoria | Sí |
| PRODUCTO | sku; (fabricante, numero_parte) | Sí: dos llaves candidatas (RN-01) |
| DETALLE_VENTA | (sucursal, folio, sku) | Sí |
| APLICACION | (sku, marca_vehiculo, modelo) | Sí |

**El caso que separa 3FN de FNBC está en VENTA.** Si un vendedor perteneciera a una sola sucursal, existiría `vendedor → sucursal`. Esa relación seguiría en 3FN, porque `sucursal` forma parte de la llave (es atributo primo), pero violaría FNBC, porque `vendedor` no es superllave. La regla de negocio de que un vendedor puede cubrir turnos en otra sucursal elimina esa dependencia. Por eso VENTA está en FNBC y la sucursal de la venta se registra en cada ticket, no se deduce del vendedor.

## 8. Del esquema normalizado al esquema físico

Estas decisiones no salen de las dependencias funcionales sino del modelado. Se reflejan en `diccionario.md` y `sql/01_ddl.sql`.

- **Llaves sustitutas** (`id_sucursal`, `id_cliente`, `id_producto`, `id_categoria`…). Las llaves naturales se conservan como `UNIQUE`: clave de sucursal, RFC, SKU, (fabricante, número de parte) y clave de categoría.
- **Entidades con existencia propia.**
  - EMPLEADO: un vendedor existe aunque no haya vendido.
  - MARCA_VEHICULO y MODELO_VEHICULO: un modelo puede registrarse antes de tener productos y se evitan variantes como «Nissan» y «NISSAN».
  - APLICACION se convierte en **COMPATIBILIDAD** (id_producto, id_modelo, anio_desde, anio_hasta), con llave (id_producto, id_modelo), porque `id_modelo` ya identifica a la marca y al modelo.
- **Atributos que el ticket no muestra pero el negocio necesita:**
  - producto: costo, precio_lista, unidad, activo.
  - detalle_venta: costo_unitario, para calcular el margen histórico.
  - cliente: teléfono, límite y días de crédito.
  - venta: canal.
- **Tablas que vienen de otros documentos del negocio:**
  - INVENTARIO, de la hoja de existencias por sucursal.
  - PROVEEDOR, COMPRA y DETALLE_COMPRA, de la factura del proveedor.
  - TRASPASO, del vale de traspaso entre sucursales.
  - FOLIO_SUCURSAL, el contador de folios de cada sucursal.
- **Particionamiento.** La llave (sucursal, folio) que salió de la normalización ya contiene la sucursal. Por eso VENTA y DETALLE_VENTA pueden particionarse por lista de sucursal sin agregar columnas ni romper la FNBC.
