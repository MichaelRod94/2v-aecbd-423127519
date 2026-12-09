# Análisis de requerimientos · Refaccionaria automotriz

## 1. Descripción del negocio

**AutoPartes Norte** (nombre ficticio) es una cadena de refaccionarias automotrices con cinco sucursales en la zona norte del Valle de México. Vende refacciones de reemplazo para autos particulares y comerciales ligeros: frenos, suspensión, afinación, enfriamiento, eléctrico, filtros y lubricantes. Opera desde la matriz en Cuautitlán Izcalli. Las sucursales de Tlalnepantla, Ecatepec y Naucalpan llevan varios años abiertas, y la de Tultitlán abrió en diciembre de 2025.

Atiende dos mercados:
- **Talleres mecánicos y flotillas.** Compran casi a diario, por teléfono o en mostrador. Pueden recibir la pieza a domicilio, tienen descuento por volumen y, si el dueño lo autoriza, crédito con un límite y un plazo en días.
- **Público en general.** Compra en mostrador y paga de contado (efectivo, tarjeta o transferencia). Normalmente no se le pide registro.

**Cómo opera cada sucursal.** Cada sucursal tiene su propio inventario, sus mínimos y máximos por producto y su propia numeración de tickets (folio). El vendedor identifica la pieza de dos maneras:
- Por el vehículo del cliente (marca, modelo y año). El catálogo indica con qué modelos y rango de años es compatible cada producto.
- Por el número de parte del fabricante.

Después revisa la existencia en su sucursal, registra el ticket con uno o varios renglones y cobra. Cada venta descuenta la existencia de esa sucursal.

Las compras se hacen a distribuidores: cada factura de proveedor se recibe en una sucursal y suma existencias. Si una sucursal se queda sin una pieza que otra tiene de sobra, se pide un traspaso entre sucursales.

Los precios de lista son únicos para toda la cadena e **incluyen IVA**. El precio cobrado en cada renglón queda registrado, porque los precios de lista cambian con el tiempo.

**Quién usa el sistema**

| Actor | Uso |
|---|---|
| Vendedor de mostrador | Busca piezas por vehículo o número de parte, consulta existencias y registra ventas. Puede cubrir turnos en otra sucursal |
| Gerente de sucursal | Revisa los productos bajo mínimo, registra compras y su recepción, solicita traspasos y autoriza crédito y descuentos especiales |
| Dueño / administrador | Mantiene el catálogo y los precios, carga las listas de precios de los proveedores y analiza los resultados de la cadena en el tablero |
| Cliente (particular, taller o flotilla) | Actor externo: no opera el sistema; el vendedor registra la venta por él |

**Fuera del alcance:** facturación electrónica (CFDI), cotizaciones, cuentas por cobrar y abonos, devoluciones y garantías, corte de caja y comisiones. Se documentan como limitaciones en el informe.

## 2. Reglas de negocio

| RN | Regla | Se garantiza con |
|---|---|---|
| RN-01 | Cada producto tiene un SKU único y no puede haber dos productos con el mismo fabricante y número de parte | `UNIQUE (sku)`, `UNIQUE (fabricante, numero_parte)` |
| RN-02 | El costo de un producto es mayor que cero y su precio de lista nunca es menor que su costo | `CHECK (costo > 0 AND precio_lista >= costo)` |
| RN-03 | La existencia de un producto en una sucursal nunca es negativa, y el stock máximo es mayor o igual que el mínimo, que es mayor o igual que cero | `CHECK` en `inventario` |
| RN-04 | Cada renglón de venta descuenta su cantidad de la existencia en la sucursal del ticket; si la existencia no alcanza, la venta se rechaza | Trigger en `detalle_venta` + RN-03 |
| RN-05 | Cada renglón de compra suma su cantidad a la existencia de la sucursal que recibe la factura | Trigger en `detalle_compra` |
| RN-06 | Toda venta a crédito tiene un cliente identificado; una venta sin cliente es una venta a público en general | `CHECK (forma_pago <> 'CREDITO' OR id_cliente IS NOT NULL)` |
| RN-07 | Solo talleres y flotillas pueden tener un límite de crédito mayor que cero | `CHECK (limite_credito = 0 OR tipo IN ('TALLER','FLOTILLA'))` |
| RN-08 | Si un renglón de venta no indica precio, se usa el precio de lista vigente del producto; el descuento de un renglón va de 0 a 30 % | Trigger `BEFORE INSERT` + `CHECK (descuento_pct BETWEEN 0 AND 30)` |
| RN-09 | Las cantidades vendidas, compradas y traspasadas son enteros positivos | `CHECK (cantidad > 0)` |
| RN-10 | Un producto aparece una sola vez en un ticket; si se llevan más piezas, aumenta la cantidad del renglón | `PRIMARY KEY (id_sucursal, folio, id_producto)` |
| RN-11 | Una factura de proveedor no puede registrarse dos veces | `UNIQUE (id_proveedor, folio_factura)` |
| RN-12 | El rango de años de una compatibilidad es válido: 1960 ≤ año inicial ≤ año final ≤ 2027 | `CHECK` en `compatibilidad` |
| RN-13 | No se puede vender un producto dado de baja | Trigger `BEFORE INSERT` en `detalle_venta` |
| RN-14 | Un traspaso tiene una sucursal de origen distinta de la de destino | `CHECK (id_sucursal_origen <> id_sucursal_destino)` |
| RN-15 | El RFC de clientes y proveedores cumple el formato del SAT (12 caracteres para persona moral, 13 para persona física) y los teléfonos tienen 10 dígitos | `CHECK` con expresión regular |
| RN-16 | Cada sucursal numera sus tickets con un folio consecutivo propio que no se repite dentro de la sucursal | `PRIMARY KEY (id_sucursal, folio)` + contador `folio_sucursal` |

## 3. Preguntas de negocio

El módulo de análisis (modelo estrella, consultas OLAP y tablero) debe responder:

| PN | Pregunta |
|---|---|
| PN-01 | ¿En qué meses del año alcanza su pico de ventas cada categoría de producto? |
| PN-02 | ¿Qué sucursal genera más ingreso y más margen bruto, y cómo cambia mes a mes su participación en el total de la cadena? |
| PN-03 | ¿Qué productos muestran una caída sostenida de unidades vendidas frente al mismo mes del año anterior? |
| PN-04 | ¿Cuántos talleres que compraban con frecuencia dejaron de comprar por más de 90 días, y en qué sucursal se concentra el ingreso que se dejó de recibir? |
| PN-05 | ¿Cómo se reparte el ingreso entre talleres, flotillas y público en general por sucursal y por día de la semana? |

## 4. Justificación del SGBD: PostgreSQL frente a MySQL 8

| Criterio | PostgreSQL 16 | MySQL 8 (InnoDB) | Peso para este proyecto |
|---|---|---|---|
| Particionamiento declarativo con llaves foráneas | Admite FK desde y hacia tablas particionadas | No admite FK en tablas particionadas | Alto: la venta y su detalle se particionan por sucursal sin perder integridad referencial |
| Agregación OLAP | `ROLLUP`, `CUBE` y `GROUPING SETS` | Solo `WITH ROLLUP` | Alto: el análisis multidimensional los requiere |
| Vistas materializadas | Nativas (`MATERIALIZED VIEW` + `REFRESH`) | No existen; se simulan con tablas y eventos | Alto: cubo materializado |
| Índices parciales y de expresión | Ambos | De expresión desde 8.0.13; parciales no | Medio |
| Aislamiento SERIALIZABLE | Serializable Snapshot Isolation: las lecturas no bloquean y se detectan anomalías | Convierte las lecturas en lecturas con bloqueo | Medio: comparación de niveles de aislamiento |
| DDL transaccional | Un `CREATE` o `ALTER` puede revertirse con `ROLLBACK` | Cada DDL hace commit implícito | Medio: scripts que fallan no dejan el esquema a medias |
| Consultas entre servidores | `postgres_fdw` con *pushdown* de filtros y joins | Motor FEDERATED, limitado y desactivado por defecto | Medio: escenario distribuido por sucursal |
| Licencia | PostgreSQL License (permisiva) | GPL o licencia comercial | Bajo |

PostgreSQL cubre de forma nativa todo lo que el sistema necesita: integridad referencial sobre tablas particionadas, operadores OLAP y vistas materializadas. Con MySQL habría que renunciar a llaves foráneas o simular las otras dos funciones.
