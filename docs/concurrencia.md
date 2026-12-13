# Transacciones y concurrencia

- Transacción con savepoints y 2PC: [`sql/07_transacciones.sql`](../sql/07_transacciones.sql) (salida en [`evidencias/07_transacciones_salida.txt`](../evidencias/07_transacciones_salida.txt)).
- Fenómenos de concurrencia: [`evidencias/concurrencia.py`](../evidencias/concurrencia.py), que abre dos conexiones simultáneas (T1 y T2) y escribe la línea de tiempo completa, con hora y resultado de cada paso, en **[`evidencias/concurrencia_salida.md`](../evidencias/concurrencia_salida.md)**.

## 1. Una venta multitabla con savepoints

En la sucursal TLA, un taller compra a crédito. La transacción toca cuatro tablas:
- `folio_sucursal`, para el folio;
- `venta`;
- `detalle_venta`;
- `inventario`, que actualiza el trigger.

```
BEGIN
  fn_siguiente_folio(2)              -> folio 17364 (bloquea el contador de TLA)
  INSERT venta …                     -> encabezado
  INSERT detalle_venta pieza A × 2   -> el trigger descuenta 2 de inventario
  SAVEPOINT renglon_2
  INSERT detalle_venta pieza B × 50  -> ERROR ck_inventario_existencia (solo hay 9)
  ROLLBACK TO SAVEPOINT renglon_2    -> se deshace solo ese renglón; el ticket sigue vivo
  INSERT detalle_venta pieza B × 2   -> se vende lo que hay
COMMIT
```

**Resultado:**
- El ticket 17364 queda con 2 renglones (total 3 972.00).
- La existencia baja de 26 a 24 (pieza A) y de 9 a 7 (pieza B).
- El contador queda en 17364.

Sin el savepoint, el error del renglón 2 habría abortado **toda** la transacción, y el vendedor habría tenido que recapturar el ticket completo.

## 2. Niveles de aislamiento en PostgreSQL

| Fenómeno | READ COMMITTED | REPEATABLE READ | SERIALIZABLE |
|---|---|---|---|
| Lectura sucia | No ocurre (PostgreSQL nunca la permite) | No | No |
| Lectura no repetible | Ocurre | No | No |
| Lectura fantasma | Ocurre | No (en PostgreSQL, más estricto que el estándar) | No |
| Actualización perdida (leer, calcular, escribir) | Ocurre | Error 40001 | Error 40001 |
| Anomalía de serialización (*write skew*) | Ocurre | Ocurre | Error 40001 |

- **READ COMMITTED** (el nivel por defecto): cada **sentencia** ve lo confirmado al momento de empezar esa sentencia.
- **REPEATABLE READ:** toda la **transacción** ve la foto (*snapshot*) tomada en su primera sentencia. Si intenta modificar una fila que otra transacción cambió y confirmó después de esa foto, recibe `40001 could not serialize access due to concurrent update` («gana el primero que actualiza»).
- **SERIALIZABLE:** además de la foto, usa *Serializable Snapshot Isolation* (SSI). Registra qué leyó cada transacción (candados de predicado `SIREAD`, que no bloquean a nadie) y detecta ciclos de dependencias lectura-escritura entre transacciones concurrentes. Si el resultado no equivale a **ninguna** ejecución en serie, aborta una con `40001`.

En REPEATABLE READ y SERIALIZABLE, la aplicación **debe reintentar** la transacción que recibe 40001.

## 3. Fenómenos reproducidos

Los tres se ejecutaron en los tres niveles. La tabla resume lo observado y la línea de tiempo completa está en [`evidencias/concurrencia_salida.md`](../evidencias/concurrencia_salida.md).

| Fenómeno | READ COMMITTED | REPEATABLE READ | SERIALIZABLE |
|---|---|---|---|
| 1. Lectura no repetible | **ocurre** (26 → 25) | no ocurre (26, 26) | no ocurre (26, 26) |
| 2. Actualización perdida | **ocurre** (queda 24, debía ser 23) | error 40001 y reintento (23) | error 40001 y reintento (23) |
| 3. Anomalía de serialización | **ocurre** (disponible −5 600) | **ocurre** (disponible −5 600) | error 40001 en T2 (disponible 11 200) |

### 3.1 Lectura no repetible

El gerente (T1) revisa dos veces la existencia del producto 5 en Naucalpan. Entre las dos lecturas, un vendedor (T2) vende una pieza y confirma.

| Paso | T1 | T2 |
|---|---|---|
| 1 | `BEGIN ISOLATION LEVEL <nivel>` | |
| 2 | `SELECT existencia …` → 26 | |
| 3 | | `UPDATE … existencia = existencia - 1` (autocommit) |
| 4 | `SELECT existencia …` → **25** en RC; **26** en RR y SERIALIZABLE | |
| 5 | `COMMIT` | |

En READ COMMITTED, el paso 4 toma una foto nueva y ve la venta. En los otros dos niveles, T1 sigue viendo la foto del paso 2. Un reporte que suma varias tablas debe correr en REPEATABLE READ para que todas sus lecturas sean coherentes entre sí.

### 3.2 Actualización perdida

Dos vendedores venden el mismo producto. Cada uno **lee** la existencia, **resta en la aplicación** y **escribe el valor calculado** (T1 vende 1, T2 vende 2).

| Paso | T1 | T2 | RC | RR / SERIALIZABLE |
|---|---|---|---|---|
| 1 | `BEGIN` | `BEGIN` | | |
| 2 | `SELECT` → 26 | `SELECT` → 26 | | |
| 3 | `UPDATE … = 25` | | toma el candado de la fila | igual |
| 4 | | `UPDATE … = 24` | **se bloquea** esperando a T1 | **se bloquea** |
| 5 | `COMMIT` | | | |
| 6 | | (continúa) | `UPDATE 1`: escribe 24 encima del 25 | `ERROR 40001`: la fila cambió después de su foto |
| 7 | | `COMMIT` | final **24**: se perdió la venta de T1 | `ROLLBACK`; reintenta, lee 25, escribe 23 |

En el paso 6 de READ COMMITTED, PostgreSQL relee la fila ya confirmada, pero el valor 24 lo calculó la aplicación con el dato viejo.

**Consecuencia para el diseño:** el trigger de 03 **no** tiene este problema ni siquiera en READ COMMITTED, porque escribe `SET existencia = existencia - NEW.cantidad`. La resta ocurre dentro del UPDATE, sobre la versión de la fila que obtiene tras esperar el candado. La actualización perdida aparece solo con el patrón «leo, calculo fuera, escribo un número fijo».

### 3.3 Anomalía de serialización (*write skew*) con el límite de crédito

Regla: lo comprado a crédito en el mes no puede rebasar el límite del taller.
- El taller 3 tiene un límite de 28 000.
- Compra 16 800 en TLA (T1) y 16 800 en NAU (T2) al mismo tiempo.
- Cada sesión revisa el disponible y, como 16 800 ≤ 28 000, autoriza.

| Paso | T1 (TLA) | T2 (NAU) |
|---|---|---|
| 1 | `BEGIN` | `BEGIN` |
| 2 | disponible → 28 000 | disponible → 28 000 |
| 3 | `INSERT venta` + `detalle` (16 800) en venta_tla | |
| 4 | | `INSERT venta` + `detalle` (16 800) en venta_nau |
| 5 | `COMMIT` | |
| 6 | | `COMMIT` → RC y RR: confirma; **SERIALIZABLE: `ERROR 40001`** |

- **Por qué REPEATABLE READ no basta:** T1 y T2 **no modifican la misma fila** (cada una inserta en su partición), así que no hay conflicto de escritura que detectar. Cada una, sola, respeta la regla; juntas la rompen (disponible −5 600).
- **Por qué SERIALIZABLE sí:**
  - T1 leyó las ventas a crédito del taller, y T2 escribió una que T1 debió ver (dependencia T1 → T2).
  - Simétricamente, T2 leyó y T1 escribió (T2 → T1).
  - Ese ciclo significa que no existe un orden en serie con el mismo resultado. SSI aborta a T2 al confirmar y el disponible queda en 11 200.
- **Alternativa sin SERIALIZABLE:** serializar a mano con `SELECT … FROM cliente WHERE id_cliente = 3 FOR UPDATE` al inicio. La segunda venta esperaría a la primera y vería su compra.
- **Conexión con los datos:** la consulta C09 de `04_consultas.sql` encuentra talleres que ya compraron a crédito por encima de su límite en un mes. El sistema actual no aplica la regla.

## 4. Cómo reproducirlo a mano (dos ventanas de psql)

Para la actualización perdida, abre dos terminales con `psql -d proyecto` (T1 a la izquierda, T2 a la derecha) y ejecuta en este orden:

```sql
-- T1                                              -- T2
BEGIN ISOLATION LEVEL READ COMMITTED;
                                                   BEGIN ISOLATION LEVEL READ COMMITTED;
SELECT existencia FROM inventario
 WHERE id_sucursal = 4 AND id_producto = 5;
                                                   SELECT existencia FROM inventario
                                                    WHERE id_sucursal = 4 AND id_producto = 5;
UPDATE inventario SET existencia = 25
 WHERE id_sucursal = 4 AND id_producto = 5;
                                                   UPDATE inventario SET existencia = 24
                                                    WHERE id_sucursal = 4 AND id_producto = 5;
                                                   -- (se queda esperando)
COMMIT;
                                                   -- (continúa: UPDATE 1)
                                                   COMMIT;
SELECT existencia FROM inventario
 WHERE id_sucursal = 4 AND id_producto = 5;        -- 24: se perdió la venta de T1
```

Repite con `REPEATABLE READ`: en el paso del UPDATE de T2 aparece `ERROR: could not serialize access due to concurrent update`.

Al terminar, regresa la existencia a su valor:

```sql
UPDATE inventario SET existencia = 26 WHERE id_sucursal = 4 AND id_producto = 5;
```
