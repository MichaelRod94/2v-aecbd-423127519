# Distribución de datos

Scripts: [`sql/06_particiones.sql`](../sql/06_particiones.sql) y [`sql/07_transacciones.sql`](../sql/07_transacciones.sql).
Salidas: [`evidencias/06_particiones_salida.txt`](../evidencias/06_particiones_salida.txt) y [`evidencias/07_transacciones_salida.txt`](../evidencias/07_transacciones_salida.txt).

## 1. Escenario

Cada una de las cinco sucursales tiene su propio servidor PostgreSQL:

| Nodo | Sucursal |
|---|---|
| 1 | Cuautitlán Izcalli (IZC, matriz) |
| 2 | Tlalnepantla (TLA) |
| 3 | Ecatepec (ECA) |
| 4 | Naucalpan (NAU) |
| 5 | Tultitlán (TUL) |

**Requisitos de la operación:**
- **Autonomía:** la operación diaria (vender, recibir mercancía, consultar existencias) debe seguir funcionando aunque se caiga el enlace con las demás sucursales.
- **Visión global:** la matriz necesita los reportes de toda la cadena.

## 2. Fragmentación propuesta

Es una **fragmentación horizontal**: primaria sobre las tablas que tienen `id_sucursal` y derivada sobre sus detalles. No se usa fragmentación vertical, porque ninguna tabla tiene grupos de columnas que se consulten en nodos distintos. El catálogo se lee completo en cada sucursal.

| Tabla | Tipo | Predicado del fragmento k (k = 1…5) | Nodo |
|---|---|---|---|
| venta | Horizontal primaria | venta_k = σ<sub>id_sucursal = k</sub>(venta) | k |
| detalle_venta | Horizontal derivada | detalle_venta_k = detalle_venta ⋉<sub>(id_sucursal, folio)</sub> venta_k | k |
| inventario | Horizontal primaria | inventario_k = σ<sub>id_sucursal = k</sub>(inventario) | k |
| folio_sucursal | Horizontal primaria | folio_k = σ<sub>id_sucursal = k</sub>(folio_sucursal) | k |
| compra | Horizontal primaria | compra_k = σ<sub>id_sucursal = k</sub>(compra) | k |
| detalle_compra | Horizontal derivada | detalle_compra_k = detalle_compra ⋉<sub>id_compra</sub> compra_k | k |
| traspaso | Horizontal primaria por origen | traspaso_k = σ<sub>id_sucursal_origen = k</sub>(traspaso) | k |

**Los predicados son minimales y completos:**
- `id_sucursal` toma exactamente los valores 1…5 (FK a `sucursal`), y cada valor define un fragmento.
- No hay predicados que separen filas que siempre se consultan juntas: un ticket y sus renglones caen en el mismo nodo gracias a la fragmentación derivada.

## 3. Qué se replica y qué se fragmenta

La regla es el patrón de acceso. Lo que **escribe** una sola sucursal y **lee** sobre todo esa misma sucursal se fragmenta. Lo que lee cualquier sucursal en cada operación y cambia poco se replica completo en todos los nodos.

| Tabla | Decisión | Patrón de acceso que la justifica |
|---|---|---|
| venta, detalle_venta | Fragmentar | El 100 % de las ventas se registra en la sucursal que cobra, y los reportes diarios de cada gerente solo leen la suya. |
| inventario | Fragmentar | Cada venta y cada compra modifica la existencia **local**. Los triggers de 03 la actualizan en la misma transacción que la venta, y eso solo es barato si está en el mismo nodo. |
| folio_sucursal | Fragmentar | Lo escribe cada venta de esa sucursal y nadie más (RN-16). Se separó de `sucursal` justamente para que el catálogo replicado no cambie con cada venta. |
| compra, detalle_compra | Fragmentar | La factura la recibe y la captura la sucursal que recibe la mercancía. |
| traspaso | Fragmentar por origen | Lo registra quien envía. El destino se entera por la transacción distribuida (sección 6). |
| producto, categoria, marca_vehiculo, modelo_vehiculo, compatibilidad | Replicar | Cada renglón de venta lee el producto (el trigger toma precio y costo) y el mostrador consulta la compatibilidad en cada búsqueda. Se escriben rara vez (altas de catálogo, cambios de precio). |
| cliente | Replicar | El **18.2 %** de los tickets con cliente se cobra en una sucursal distinta a la de su alta, y **2 015** clientes compraron alguna vez fuera de «su» sucursal. Fragmentarlo obligaría a consultar otro nodo en casi una de cada cinco ventas con cliente. |
| empleado | Replicar | El **3.8 %** de las ventas las hace un vendedor que cubre turno en otra sucursal (la FK `fk_venta_empleado` debe validarse localmente). Son 25 filas. |
| sucursal, proveedor | Replicar | Son catálogos pequeños, casi estáticos, y se leen en compras y reportes. |

**Cómo se mantendrían las réplicas:**
- La matriz es el único nodo que escribe catálogos (copia primaria).
- Las sucursales reciben los cambios por **replicación lógica** de PostgreSQL (`CREATE PUBLICATION` en la matriz, `CREATE SUBSCRIPTION` en cada nodo).
- Las altas de cliente desde cualquier sucursal se envían a la matriz y regresan replicadas. A cambio de esa latencia, se evitan los conflictos de una réplica con varios escritores.

## 4. Propiedades de corrección

Se demuestran con consultas en `06_particiones.sql`. Los números son de [`evidencias/06_particiones_salida.txt`](../evidencias/06_particiones_salida.txt).

| Propiedad | Definición | Demostración | Resultado |
|---|---|---|---|
| **Completitud** | Toda fila de la relación global está en algún fragmento. | Σ count(venta_k) = count(venta) y lo mismo para detalle_venta. Además, no hay partición DEFAULT: una fila que no cumple ningún predicado se **rechaza** (se probó con la sucursal 6: SQLSTATE 23514). | 52 536 = 52 536; 130 690 = 130 690 |
| **Reconstrucción** | La relación global se obtiene de los fragmentos: venta = ∪ venta_k (y detalle_venta = ∪ detalle_venta_k). | `(∪ venta_k) EXCEPT ALL venta` y `venta EXCEPT ALL (∪ venta_k)`. `EXCEPT ALL` respeta duplicados, así que se compara fila por fila, no solo como conjuntos. | 0 sobran, 0 faltan, en ambas tablas |
| **Disyunción** | Ninguna fila está en dos fragmentos: venta_i ∩ venta_j = ∅ para i ≠ j. | Se agrupan los tickets de la unión de fragmentos y se cuentan los que aparecen más de una vez. Cada fragmento contiene solo su valor (min = max = k). Para la derivada: 0 renglones están en un fragmento distinto al de su ticket. | 0 repetidos; min = max = k en los 5; 0 renglones fuera de su fragmento |

La disyunción de la fragmentación derivada no es casualidad. La FK `(id_sucursal, folio)` obliga a que el renglón tenga la misma `id_sucursal` que su ticket, y por lo tanto va a la partición con el mismo predicado.

## 5. Implementación en PostgreSQL: particionamiento declarativo

En un solo servidor, los fragmentos se simulan con **particiones**:
- `venta` y `detalle_venta` están declaradas con `PARTITION BY LIST (id_sucursal)` en `01_ddl.sql`, una partición por sucursal.
- Se eligió LIST por sucursal y no RANGE por fecha porque la partición debe coincidir con el fragmento del escenario distribuido, que es la sucursal.

**Evidencia de *partition pruning*** (salida completa en `06_particiones_salida.txt`):

| Caso | Plan |
|---|---|
| Sin filtro por sucursal | `Append` con 5 `Seq Scan` (venta_izc … venta_tul). Es la reconstrucción. |
| `WHERE id_sucursal = 2` (constante) | **Poda al planear:** un solo `Seq Scan on venta_tla`; las otras 4 ni aparecen en el plan. |
| `WHERE id_sucursal = $1` en sentencia preparada con plan genérico | **Poda al ejecutar:** el plan tiene las 5, pero muestra `Subplans Removed: 4` y solo ejecuta `venta_eca`. Es lo que ocurre con las consultas parametrizadas de la API. |
| `venta ⋈ detalle_venta` con `enable_partitionwise_join` | Cinco `Hash Join` independientes, `venta_k ⋈ detalle_venta_k`. Es el equivalente local de que **cada nodo resuelva su parte sin mover datos** y que la matriz solo una los resultados agregados. |

**Sucursal nueva** (Tecámac, id 6), dentro de una transacción que termina en `ROLLBACK`:
1. Sin partición, la venta se rechaza: «no se encontró una partición de «venta» para el registro».
2. Con `CREATE TABLE venta_tec PARTITION OF venta FOR VALUES IN (6)`, la venta entra a `venta_tec`. La partición nueva hereda automáticamente:
   - los índices de 05
   - los triggers de 03 y las FK
3. Tras el `ROLLBACK` no queda nada: en PostgreSQL el DDL es transaccional.

**Consulta global en el escenario distribuido:** en la matriz, cada `venta_k` sería una *foreign table* de `postgres_fdw` que apunta al nodo k. Un reporte de cadena sería el `UNION ALL` de las cinco, que es exactamente la reconstrucción de la sección 4. `postgres_fdw` empuja los `WHERE` y los agregados al nodo remoto, así que cada sucursal devuelve solo su resumen.

## 6. Commit en dos fases (2PC): traspaso de Tlalnepantla a Naucalpan

Naucalpan pide 5 piezas a Tlalnepantla. La operación toca **dos nodos**:
- En TLA hay que restar 5 a `inventario_2` y registrar el `traspaso`.
- En NAU hay que sumar 5 a `inventario_4`.

Debe ser atómica: o se aplican las dos partes o ninguna. Si no, las piezas desaparecen o se duplican.

**Participantes:**
- **Coordinador:** el servidor de aplicación de TLA, que inicia el traspaso.
- **Participantes:** los nodos 2 y 4. Cada uno abre una transacción local.

**Fase 1, preparación (votación):**
- El coordinador manda a cada participante su parte y luego `PREPARE TRANSACTION 'traspaso_77'`.
- Preparar significa que el nodo:
  - ya verificó sus restricciones (por ejemplo, `ck_inventario_existencia` en TLA);
  - escribió la transacción en disco con sus candados;
  - promete que podrá confirmarla aunque se reinicie.
- Responder «preparado» es votar **sí**. Si algo falla (TLA no tiene existencia), el `PREPARE` termina en `ROLLBACK`, y eso es votar **no**.

**Fase 2, decisión:**
- Si **todos** votaron sí, el coordinador registra la decisión y manda `COMMIT PREPARED 'traspaso_77'` a ambos.
- Si **alguno** votó no o no respondió, manda `ROLLBACK PREPARED` a los que sí prepararon.

**Evidencia** (`07_transacciones.sql`, simulando los dos nodos con dos transacciones preparadas en la misma base):

| Caso | Fase 1 | Fase 2 | Existencias TLA / NAU |
|---|---|---|---|
| Traspaso de 5 | `traspaso_tla` y `traspaso_nau` preparadas (aparecen en `pg_prepared_xacts`) | `COMMIT PREPARED` en ambas | 33 / 15 → 28 / 20 |
| Traspaso de 500 | `traspaso2_nau` preparada; en TLA el UPDATE viola `ck_inventario_existencia` y el `PREPARE` responde `ROLLBACK` (vota no) | `ROLLBACK PREPARED 'traspaso2_nau'` | 28 / 20 sin cambio; 0 preparadas pendientes |

**Fallas y su costo:**
- **Un participante cae antes de votar:** el coordinador no recibe su sí y aborta en todos.
- **Un participante cae después de votar sí:** la transacción preparada sobrevive al reinicio. Al volver, el nodo la encuentra en `pg_prepared_xacts` y pregunta al coordinador qué se decidió.
- **El coordinador cae entre las dos fases:** es la debilidad de 2PC. Los participantes que votaron sí quedan **bloqueados**: no pueden confirmar ni abortar por su cuenta, y siguen reteniendo los candados sobre las filas de `inventario`, así que nadie más puede vender ese producto en TLA ni en NAU. Esto dura hasta que el coordinador regresa (o un administrador decide a mano con `COMMIT/ROLLBACK PREPARED`).
- **Configuración:** por eso PostgreSQL trae `max_prepared_transactions = 0` por defecto. El `docker-compose.yml` lo sube a 10.

**Alternativa en la práctica:** como un traspaso no necesita ser instantáneo, el diseño ya admite hacerlo sin 2PC, como una **saga** con estados (`traspaso.estatus`: SOLICITADO → ENVIADO → RECIBIDO).
- Cada paso es una transacción local en un solo nodo.
- Si algo falla, una transacción compensatoria lo revierte (por ejemplo, devolver las piezas a TLA).
- Se pierde la atomicidad instantánea, pero ningún nodo queda bloqueado esperando a otro.
