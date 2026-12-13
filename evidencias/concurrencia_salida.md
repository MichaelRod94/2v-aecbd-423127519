# Evidencia de concurrencia

Generada por `evidencias/concurrencia.py` el 2026-12-12 19:03, contra PostgreSQL 16. T1 y T2 son dos conexiones distintas abiertas al mismo tiempo; la columna Hora muestra el orden real.

## 1. Lectura no repetible

T1 es el gerente que revisa dos veces la existencia del producto 5 en Naucalpan; entre una lectura y otra, T2 registra una venta de 1 pieza.


### READ COMMITTED

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 1 | 19:03:51.883 | `BEGIN ISOLATION LEVEL READ COMMITTED` |  | BEGIN |
| 2 | 19:03:51.886 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 3 | 19:03:51.897 |  | `UPDATE inventario SET existencia = existencia - 1 WHERE id_sucursal = 4 AND id_producto = 5` | UPDATE 1 |
| 4 | 19:03:51.898 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 25 |
| 5 | 19:03:51.898 | `COMMIT` |  | COMMIT |

**Resultado:** T1 leyó 26 y luego 25 dentro de la misma transacción: **lectura no repetible**.


### REPEATABLE READ

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 6 | 19:03:51.901 | `BEGIN ISOLATION LEVEL REPEATABLE READ` |  | BEGIN |
| 7 | 19:03:51.901 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 8 | 19:03:51.902 |  | `UPDATE inventario SET existencia = existencia - 1 WHERE id_sucursal = 4 AND id_producto = 5` | UPDATE 1 |
| 9 | 19:03:51.902 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 10 | 19:03:51.902 | `COMMIT` |  | COMMIT |

**Resultado:** T1 leyó 26 las dos veces: ve la foto del inicio de su transacción. No ocurre.


### SERIALIZABLE

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 11 | 19:03:51.903 | `BEGIN ISOLATION LEVEL SERIALIZABLE` |  | BEGIN |
| 12 | 19:03:51.903 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 13 | 19:03:51.904 |  | `UPDATE inventario SET existencia = existencia - 1 WHERE id_sucursal = 4 AND id_producto = 5` | UPDATE 1 |
| 14 | 19:03:51.904 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 15 | 19:03:51.904 | `COMMIT` |  | COMMIT |

**Resultado:** T1 leyó 26 las dos veces: ve la foto del inicio de su transacción. No ocurre.


## 2. Actualización perdida

Dos vendedores de Naucalpan venden el producto 5 al mismo tiempo. Cada uno lee la existencia, resta en la aplicación (T1 vende 1, T2 vende 2) y escribe el valor calculado.


### READ COMMITTED

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 16 | 19:03:51.905 | `BEGIN ISOLATION LEVEL READ COMMITTED` |  | BEGIN |
| 17 | 19:03:51.905 |  | `BEGIN ISOLATION LEVEL READ COMMITTED` | BEGIN |
| 18 | 19:03:51.905 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 19 | 19:03:51.905 |  | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` | 26 |
| 20 | 19:03:51.905 | `UPDATE inventario SET existencia = 25 WHERE id_sucursal = 4 AND id_producto = 5` |  | UPDATE 1 |
| 21 | 19:03:52.917 |  | `UPDATE inventario SET existencia = 24 WHERE id_sucursal = 4 AND id_producto = 5` | …bloqueada, espera el candado de la otra sesión |
| 22 | 19:03:52.919 | `COMMIT` |  | COMMIT |
| 23 | 19:03:52.919 |  | `(se libera el candado y continúa)` | UPDATE 1 |
| 24 | 19:03:52.920 |  | `COMMIT` | COMMIT |

**Resultado:** Se vendieron 1 + 2 piezas pero la existencia quedó en 24, no en 23: **la venta de T1 se perdió**.


### REPEATABLE READ

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 25 | 19:03:52.921 | `BEGIN ISOLATION LEVEL REPEATABLE READ` |  | BEGIN |
| 26 | 19:03:52.921 |  | `BEGIN ISOLATION LEVEL REPEATABLE READ` | BEGIN |
| 27 | 19:03:52.921 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 28 | 19:03:52.922 |  | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` | 26 |
| 29 | 19:03:52.922 | `UPDATE inventario SET existencia = 25 WHERE id_sucursal = 4 AND id_producto = 5` |  | UPDATE 1 |
| 30 | 19:03:53.929 |  | `UPDATE inventario SET existencia = 24 WHERE id_sucursal = 4 AND id_producto = 5` | …bloqueada, espera el candado de la otra sesión |
| 31 | 19:03:53.930 | `COMMIT` |  | COMMIT |
| 32 | 19:03:53.936 |  | `(se libera el candado y continúa)` | ERROR 40001: no se pudo serializar el acceso debido a un update concurrente |
| 33 | 19:03:53.937 |  | `COMMIT` | ROLLBACK |
| 34 | 19:03:53.937 |  | `BEGIN ISOLATION LEVEL REPEATABLE READ` | BEGIN |
| 35 | 19:03:53.937 |  | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` | 25 |
| 36 | 19:03:53.937 |  | `UPDATE inventario SET existencia = 23 WHERE id_sucursal = 4 AND id_producto = 5` | UPDATE 1 |
| 37 | 19:03:53.938 |  | `COMMIT` | COMMIT |

**Resultado:** El UPDATE de T2 falló con 40001 al confirmarse T1; T2 reintentó y la existencia quedó en 23 = 26 − 3. No se pierde nada.


### SERIALIZABLE

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 38 | 19:03:53.939 | `BEGIN ISOLATION LEVEL SERIALIZABLE` |  | BEGIN |
| 39 | 19:03:53.939 |  | `BEGIN ISOLATION LEVEL SERIALIZABLE` | BEGIN |
| 40 | 19:03:53.939 | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` |  | 26 |
| 41 | 19:03:53.939 |  | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` | 26 |
| 42 | 19:03:53.940 | `UPDATE inventario SET existencia = 25 WHERE id_sucursal = 4 AND id_producto = 5` |  | UPDATE 1 |
| 43 | 19:03:54.947 |  | `UPDATE inventario SET existencia = 24 WHERE id_sucursal = 4 AND id_producto = 5` | …bloqueada, espera el candado de la otra sesión |
| 44 | 19:03:54.947 | `COMMIT` |  | COMMIT |
| 45 | 19:03:54.948 |  | `(se libera el candado y continúa)` | ERROR 40001: no se pudo serializar el acceso debido a un update concurrente |
| 46 | 19:03:54.948 |  | `COMMIT` | ROLLBACK |
| 47 | 19:03:54.949 |  | `BEGIN ISOLATION LEVEL SERIALIZABLE` | BEGIN |
| 48 | 19:03:54.949 |  | `SELECT existencia FROM inventario WHERE id_sucursal = 4 AND id_producto = 5` | 25 |
| 49 | 19:03:54.949 |  | `UPDATE inventario SET existencia = 23 WHERE id_sucursal = 4 AND id_producto = 5` | UPDATE 1 |
| 50 | 19:03:54.949 |  | `COMMIT` | COMMIT |

**Resultado:** El UPDATE de T2 falló con 40001 al confirmarse T1; T2 reintentó y la existencia quedó en 23 = 26 − 3. No se pierde nada.


## 3. Anomalía de serialización (write skew)

El taller 3 tiene límite de crédito de 28000.00. Regla: lo comprado a crédito en el mes no puede rebasar el límite. Compra 16800 a crédito en Tlalnepantla (T1) y otros 16800 en Naucalpan (T2) al mismo tiempo; cada sesión revisa el disponible antes de vender.


### READ COMMITTED

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 51 | 19:03:54.951 | `BEGIN ISOLATION LEVEL READ COMMITTED` |  | BEGIN |
| 52 | 19:03:54.951 |  | `BEGIN ISOLATION LEVEL READ COMMITTED` | BEGIN |
| 53 | 19:03:54.974 | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` |  | 28000.00 |
| 54 | 19:03:54.996 |  | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` | 28000.00 |
| 55 | 19:03:55.004 | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (2, fn_siguiente_folio(2::smallint), '2026-12-12 10:00', 3, 7, 'CREDITO') RETURNING folio` |  | 17365 |
| 56 | 19:03:55.008 | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (2, 17365, 1, 1, 16800)` |  | INSERT 0 1 |
| 57 | 19:03:55.021 |  | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (4, fn_siguiente_folio(4::smallint), '2026-12-12 10:00', 3, 17, 'CREDITO') RETURNING folio` | 7931 |
| 58 | 19:03:55.029 |  | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (4, 7931, 1, 1, 16800)` | INSERT 0 1 |
| 59 | 19:03:55.030 | `COMMIT` |  | COMMIT |
| 60 | 19:03:55.030 |  | `COMMIT` | COMMIT |

**Resultado:** Cada sesión vio 28000.00 disponible y autorizó 16800; las dos confirmaron y el disponible quedó en -5600.00: **se rebasó el límite** aunque cada transacción, sola, era correcta.


### REPEATABLE READ

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 61 | 19:03:55.057 | `BEGIN ISOLATION LEVEL REPEATABLE READ` |  | BEGIN |
| 62 | 19:03:55.057 |  | `BEGIN ISOLATION LEVEL REPEATABLE READ` | BEGIN |
| 63 | 19:03:55.058 | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` |  | 28000.00 |
| 64 | 19:03:55.059 |  | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` | 28000.00 |
| 65 | 19:03:55.060 | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (2, fn_siguiente_folio(2::smallint), '2026-12-12 10:00', 3, 7, 'CREDITO') RETURNING folio` |  | 17365 |
| 66 | 19:03:55.060 | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (2, 17365, 1, 1, 16800)` |  | INSERT 0 1 |
| 67 | 19:03:55.061 |  | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (4, fn_siguiente_folio(4::smallint), '2026-12-12 10:00', 3, 17, 'CREDITO') RETURNING folio` | 7931 |
| 68 | 19:03:55.061 |  | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (4, 7931, 1, 1, 16800)` | INSERT 0 1 |
| 69 | 19:03:55.062 | `COMMIT` |  | COMMIT |
| 70 | 19:03:55.062 |  | `COMMIT` | COMMIT |

**Resultado:** Cada sesión vio 28000.00 disponible y autorizó 16800; las dos confirmaron y el disponible quedó en -5600.00: **se rebasó el límite** aunque cada transacción, sola, era correcta.


### SERIALIZABLE

| # | Hora | T1 | T2 | Resultado |
|---|---|---|---|---|
| 71 | 19:03:55.065 | `BEGIN ISOLATION LEVEL SERIALIZABLE` |  | BEGIN |
| 72 | 19:03:55.065 |  | `BEGIN ISOLATION LEVEL SERIALIZABLE` | BEGIN |
| 73 | 19:03:55.067 | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` |  | 28000.00 |
| 74 | 19:03:55.068 |  | `SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) WHERE c.id_cliente = 3 GROUP BY c.limite_credito` | 28000.00 |
| 75 | 19:03:55.069 | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (2, fn_siguiente_folio(2::smallint), '2026-12-12 10:00', 3, 7, 'CREDITO') RETURNING folio` |  | 17365 |
| 76 | 19:03:55.069 | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (2, 17365, 1, 1, 16800)` |  | INSERT 0 1 |
| 77 | 19:03:55.070 |  | `INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) VALUES (4, fn_siguiente_folio(4::smallint), '2026-12-12 10:00', 3, 17, 'CREDITO') RETURNING folio` | 7931 |
| 78 | 19:03:55.070 |  | `INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) VALUES (4, 7931, 1, 1, 16800)` | INSERT 0 1 |
| 79 | 19:03:55.071 | `COMMIT` |  | COMMIT |
| 80 | 19:03:55.071 |  | `COMMIT` | ERROR 40001: no se pudo serializar el acceso debido a dependencias read/write entre transacciones |

**Resultado:** T1 confirmó (COMMIT); T2 no pudo (ERROR 40001: no se pudo serializar el acceso debido a dependencias read/write entre transacciones). El disponible quedó en 11200.00: SERIALIZABLE detectó que el resultado no equivale a ninguna ejecución en serie.


## Resumen

| Fenómeno | READ COMMITTED | REPEATABLE READ | SERIALIZABLE |
|---|---|---|---|
| 1. Lectura no repetible | ocurre | no ocurre | no ocurre |
| 2. Actualización perdida | ocurre | error 40001 y reintento | error 40001 y reintento |
| 3. Anomalía de serialización (write skew) | ocurre | ocurre | error 40001 en T2 |
