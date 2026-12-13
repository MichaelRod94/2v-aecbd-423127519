# Análisis OLAP y hallazgos

Fuentes: `sql/08_estrella_etl.sql` (modelo estrella, ETL y cubo) y `sql/09_olap.sql` (consultas O1–O11).
Las salidas completas están en `evidencias/08_estrella_salida.txt` y `evidencias/09_olap_salida.txt`.
Los datos van de diciembre de 2024 a noviembre de 2026. Los importes están en pesos, con IVA, y
el margen bruto es importe − costo.

## 1. Modelo estrella

| Elemento | Decisión |
|---|---|
| Granularidad | Un renglón de ticket: (sucursal, folio, producto). Es lo más fino del OLTP, así que se puede subir a ticket, día, mes, categoría o sucursal sin perder el producto |
| Hecho `dw.fact_venta` | Medidas aditivas: cantidad, importe, costo y margen (columna generada). Folio, canal y forma de pago quedan como dimensiones degeneradas |
| Dimensiones | `dim_tiempo` (día, día de la semana, quincena, mes, trimestre, año), `dim_sucursal`, `dim_producto` (categoría y modelos compatibles desnormalizados) y `dim_cliente` (tipo, sucursal de alta, límite de crédito; el miembro 0 es el público en general) |
| ETL | Procedimiento `dw.etl()`, todo con `INSERT … SELECT`. Dimensiones con `ON CONFLICT DO UPDATE` (SCD tipo 1) y hechos con `ON CONFLICT DO NOTHING`, así que es incremental |
| Cubo | Vista materializada `dw.cubo_ventas_mes`: mes × sucursal × categoría × tipo de cliente, 3 369 filas. Se actualiza al final de `dw.etl()` |

**Re-ejecución.** 08 corre el ETL dos veces seguidas. La primera tarda 9.6 s y la segunda 3.0 s, y
los conteos quedan iguales: 730 días, 5 sucursales, 164 productos, 2 501 clientes, 130 692 hechos y
3 369 celdas del cubo. La estrella cuadra con el OLTP: diferencia de 0 renglones y 0.00 pesos.

**Estrella frente a cubo.** La misma pregunta (importe y margen por sucursal y mes, 108 filas)
devuelve el mismo resultado en los tres lugares; la comparación con `EXCEPT` en ambos sentidos da 0 filas.

| Fuente | Qué recorre | Tiempo de ejecución |
|---|---|---|
| OLTP (`venta` + `detalle_venta`) | 52 537 tickets y 130 692 renglones en 10 particiones, más un ordenamiento a disco | 695 ms |
| Estrella | 130 692 hechos con 2 joins a dimensiones pequeñas | 216 ms |
| Cubo materializado | 3 369 filas preagregadas | 1 ms |

El cubo es unas 200 veces más rápido que la estrella porque ya hizo el trabajo; a cambio, solo
responde por las cuatro dimensiones con que se agregó y hay que refrescarlo. Por eso las consultas que
bajan a producto, cliente o día (O2, O5, O6, O7) usan la estrella, y las que se quedan en mes, sucursal
y tipo de cliente (O3, O4, O8) usan el cubo.

## 2. Consultas y operaciones OLAP

| Consulta | Operación OLAP | Construcción | Pregunta |
|---|---|---|---|
| O1 | Drill-down y roll-up (año › trimestre › mes) | `ROLLUP` + `GROUPING` | General |
| O2 | Roll-up de día a mes del año + ranking | `RANK() OVER` | PN-01 |
| O3 | Roll-up en todas las direcciones | `CUBE` | PN-02 |
| O4 | Pivot (sucursales en columnas) + variación contra el mes anterior | `FILTER`, `LAG()`, participación con `SUM() OVER` | PN-02 |
| O5, O5b | Drill-down a producto y mes + slice a los últimos 6 meses | `LAG(…, 12)` | PN-03 |
| O6 | Drill-down a cliente, roll-up a sucursal | `ROW_NUMBER()`, `ROLLUP` | PN-04 |
| O7 | Dos cortes en una pasada + pivot por tipo de cliente | `GROUPING SETS`, `FILTER` | PN-05 |
| O8, O8b | Slice enero-noviembre + acumulado del año | `SUM() OVER (PARTITION BY anio ORDER BY mes)`, `ROLLUP` | General |
| O9 | Dice: 2 categorías × 2 sucursales × 2026 | `WHERE` en tres dimensiones + pivot | PN-01 |
| O10 | Ranking + slice por periodo | `RANK() OVER` | Hallazgo 4 |
| O11 | Drill-down a cliente-mes, roll-up por tipo | `ROLLUP` | Hallazgo 5 |

## 3. Respuestas a las preguntas de negocio

### PN-01 · ¿En qué meses alcanza su pico cada categoría? (O2, O9)

| Categoría | Meses pico (unidades sobre el promedio de la categoría) |
|---|---|
| Eléctrico y baterías | diciembre +56 %, febrero +30 %, enero +25 % |
| Afinación | diciembre +43 %, abril +23 % |
| Enfriamiento | mayo +30 %, abril +28 %, marzo +17 % |
| Carrocería y plumas | septiembre +29 %, julio +27 %, agosto +20 % |
| Suspensión | agosto +27 %, junio +25 %, julio +24 % |
| Lubricantes, frenos y filtros | sin temporada propia: su mejor mes (octubre o diciembre) queda solo 11–20 % arriba del promedio |

Se mide en unidades, promediando los dos años, para que la inflación no favorezca a los meses
recientes. O9 lo confirma en el subcubo de TLA y ECA en 2026: suspensión y plumas suben de junio a
septiembre en ambas sucursales.

### PN-02 · ¿Qué sucursal genera más ingreso y margen, y cómo cambia su participación? (O3, O4)

Tlalnepantla: 66.8 M de ingreso y 15.9 M de margen, el 32.9 % de la cadena en ambos. Le siguen
Izcalli (27.2 %), Ecatepec (19.3 %), Naucalpan (15.4 %) y Tultitlán (5.3 %, con solo 12 meses abierta).

- **Mes a mes:** TLA se mantiene entre 30 % y 36 % todo el periodo. Ecatepec baja de 20–25 % en 2025 a
  13–16 % desde abril de 2026. Tultitlán abre en diciembre de 2025 con 1.8 % y se estabiliza en 14–16 %
  desde julio de 2026.
- **Margen porcentual:** va de 23.4 % (Izcalli) a 24.8 % (Tultitlán). No depende de la sucursal sino
  de a quién le vende: un peso vendido a un taller deja 21.3 % de margen y uno vendido al público,
  30.8 %. Izcalli tiene el margen más bajo porque el 79.4 % de su ingreso viene de empresas; Tultitlán,
  el más alto, con 63.8 %.

### PN-03 · ¿Qué productos caen de forma sostenida contra el mismo mes del año anterior? (O5, O5b)

Con la regla «menos unidades que el mismo mes del año anterior en cada uno de los últimos 6 meses»,
salen 15 productos:

- 2 descontinuados, que caen 100 %.
- 12 activos que son piezas para Tsuru o Sedán: filtros, radiadores, bombas de agua, rótulas y
  terminales, entre −22 % y −46 %.
- 1 aditivo universal (LUB-0018, −19 %). No tiene una causa evidente; conviene vigilarlo otro trimestre
  antes de actuar.

Como grupo, las 36 piezas activas para Tsuru o Sedán vendieron 27.4 % menos en junio-noviembre de
2026 que en el mismo periodo de 2025, mientras el resto del catálogo creció 4.7 %.

### PN-04 · ¿Cuántos talleres frecuentes dejaron de comprar más de 90 días y dónde se concentra el ingreso perdido? (O6)

Talleres frecuentes son los que tienen 6 o más tickets y al menos uno al mes en promedio mientras
estuvieron activos: 296. De ellos, **64 (21.6 %) llevan más de 90 días sin comprar**. Su ingreso mensual
sumaba 1.80 M, y desde su última compra la cadena ha dejado de recibir unos 15.6 M (ingreso mensual
promedio × meses sin comprar).

| Sucursal principal | Frecuentes | Perdidos | % | Ingreso no recibido |
|---|---|---|---|---|
| Ecatepec | 61 | 27 | 44.3 % | 6.42 M (41 %) |
| Izcalli | 58 | 11 | 19.0 % | 2.85 M |
| Tlalnepantla | 92 | 11 | 12.0 % | 2.74 M |
| Naucalpan | 41 | 10 | 24.4 % | 2.67 M |
| Tultitlán | 44 | 5 | 11.4 % | 0.93 M |

### PN-05 · ¿Cómo se reparte el ingreso entre talleres, flotillas y público por sucursal y día? (O7)

- **Peso de las empresas:** talleres y flotillas generan el 74.3 % del ingreso; solo los talleres,
  el 70 %.
- **Por sucursal:** la mezcla va de 79.4 % de empresas en Izcalli a 63.8 % en Tultitlán.
- **Por día:**
  - De lunes a jueves las empresas son el 78–79 % del día.
  - El sábado bajan a 59.5 %, y ese día es el de más venta al público y a particulares (8.1 M y 2.8 M).
  - El domingo no compran talleres ni flotillas: solo 3.2 M de particulares y público.

## 4. Hallazgos

Cada hallazgo sigue el formato dato → interpretación → recomendación. Los patrones P1–P7 se
sembraron a propósito en `sql/02_carga.sql`; los hallazgos 4 y 5 no se programaron.

### Hallazgo 1 · Ecatepec está perdiendo a sus talleres (sembrado: P4)

- **Dato:**
  - Ecatepec perdió 27 de sus 61 talleres frecuentes (44.3 %, contra 11–24 % en las demás sucursales)
    y concentra el 41 % del ingreso no recibido de la cadena (O6).
  - Su participación cayó de 20–25 % a 13–16 % (O4), y vendió 30.2 % menos en enero-noviembre de
    2026 que en 2025 (O8b).
- **Interpretación:**
  - Es una pérdida concentrada en una sucursal y en un periodo (a partir de 2026), no un desgaste
    general: apunta a una causa local, como la llegada de un competidor.
  - Naucalpan también cae 15.3 % con 10 de 41 talleres perdidos, pero sin una ruptura tan marcada.
- **Recomendación:**
  - Sacar del drill-down de O6 la lista de los 27 talleres de Ecatepec, ordenada por ingreso mensual, y
    visitarlos para saber a dónde se fueron.
  - Ofrecer condiciones de crédito o descuento por volumen a los que tengan mayor ingreso.
  - Medir cada mes el porcentaje de talleres perdidos por sucursal en el tablero.

### Hallazgo 2 · La demanda es estacional por categoría (sembrado: P1)

- **Dato:** baterías +56 % en diciembre; enfriamiento +28–30 % en abril y mayo; suspensión
  +24–27 % y plumas +20–29 % de junio a septiembre (O2, O9).
- **Interpretación:** el mínimo de inventario de cada sucursal es fijo todo el año, así que en
  temporada alta se agota antes y fuera de temporada inmoviliza dinero.
- **Recomendación:**
  - Volver estacional el `stock_minimo` y subirlo un mes antes de cada temporada: eléctrico en
    noviembre, enfriamiento en febrero, suspensión y plumas en mayo.
  - `v_reorden` (script 03) ya usa ese campo, así que no hay que cambiar nada más.

### Hallazgo 3 · Las piezas para Tsuru y Sedán van a la baja (sembrado: P3)

- **Dato:** las 36 piezas activas para Tsuru o Sedán vendieron 27.4 % menos que un año antes,
  mientras el resto del catálogo creció 4.7 % (O5b). Doce de ellas caen en cada uno de los últimos 6
  meses (O5).
- **Interpretación:** son modelos que ya no se fabrican y la flota en circulación se está renovando;
  la caída no se va a revertir.
- **Recomendación:** bajar el `stock_maximo` de esas 36 piezas al nivel de venta actual, no surtirlas
  en Tultitlán y pasar ese presupuesto de compra a piezas de modelos con venta creciente.

### Hallazgo 4 · Se descontinuó uno de los productos más vendidos de Frenos (no sembrado)

- **Dato:**
  - El cilindro maestro FRE-0020 era el 4.º de 24 productos de Frenos en unidades. Vendía unas 127
    piezas al mes y dejó de venderse en junio de 2026, cuando se marcó como inactivo (O10).
  - Sus tres equivalentes (FRE-0017, FRE-0018 y FRE-0019) no absorbieron esa demanda: vendieron 745
    piezas en junio-noviembre de 2025 y 680 en el mismo periodo de 2026.
- **Interpretación:**
  - Los clientes que pedían ese cilindro no se pasaron a otra marca: se fueron. Son unas 760 piezas
    por semestre perdidas en una categoría que no es estacional.
  - El generador descontinúa productos al azar; que le tocara a uno de los más vendidos no estaba
    previsto. Es justo el tipo de decisión que el almacén permite revisar antes de tomarla.
- **Recomendación:**
  - Reactivar FRE-0020 o conseguir un sustituto directo con el proveedor.
  - Antes de descontinuar un producto, revisar su lugar en la categoría (O10) y no dar de baja uno
    de los primeros cinco sin un reemplazo con existencia.

### Hallazgo 5 · Los límites de crédito no se respetan (no sembrado)

- **Dato:** 213 de los 239 talleres con crédito (89 %) compraron a crédito, en al menos un mes, más
  que su límite. Pasó en 1 769 de 3 929 meses-cliente (45 %), con un exceso acumulado de 26.9 M sobre
  72.5 M vendidos a crédito a talleres. En flotillas solo pasó en 3 de 40 (O11, y C09 en el script 04).
- **Interpretación:**
  - Ni la carga de datos ni el sistema validan el límite al vender, así que el límite es un número
    decorativo.
  - Además está mal calibrado: el límite promedio de un taller es de unos 18 mil pesos, menos de lo
    que muchos compran al mes.
  - Es una aproximación por lo bajo. Sin pagos en el modelo, el saldo real con plazos de hasta 60 días
    sería mayor que la compra de un mes.
- **Recomendación:**
  - Recalibrar el límite de cada taller con su historial (por ejemplo, el percentil 75 de su compra
    mensual a crédito).
  - Validarlo en la venta con un trigger que sume el crédito de los últimos `dias_credito` días.
  - Esa validación tiene que correr en `SERIALIZABLE` o bloquear al cliente con `FOR UPDATE`: con dos
    ventas simultáneas en `READ COMMITTED` o `REPEATABLE READ` se produce el write skew que demuestra
    `docs/concurrencia.md`.

## 5. ROLAP, MOLAP y HOLAP; OLTP frente a OLAP

**ROLAP** guarda y consulta el modelo multidimensional en tablas relacionales: la estrella de
`dw` en PostgreSQL es ROLAP.
- **A favor:** aprovecha SQL completo (ventanas, `ROLLUP`, `CUBE`) y permite bajar hasta el renglón
  de ticket sin límites de tamaño.
- **En contra:** cada consulta agrega en el momento (216 ms contra 1 ms del cubo).

**MOLAP** precalcula el cubo en un motor multidimensional propio (arreglos indexados por
dimensión), como los cubos de Analysis Services o Essbase.
- **A favor:** las respuestas son casi instantáneas.
- **En contra:** el cubo solo contesta lo que se definió al construirlo. Agregar una dimensión o bajar
  a un nivel que no se agregó implica reconstruirlo, y con muchas dimensiones dispersas crece mucho.

**HOLAP** combina las dos: los agregados se guardan precalculados y el detalle se queda relacional.
Es lo que hace este proyecto, dentro de PostgreSQL. `dw.cubo_ventas_mes` es el agregado precalculado
que alimenta el tablero y las consultas por mes, sucursal o tipo de cliente; cuando una pregunta baja
a producto, cliente o día, se responde desde `fact_venta`. Para esta cadena es la opción razonable: el
volumen (130 mil hechos en dos años) no justifica un motor aparte, y el tablero necesita respuestas
inmediatas.

**OLTP frente a OLAP.** El esquema `public` es OLTP:
- Está normalizado hasta 3FN para que cada venta toque pocas filas y no haya anomalías de actualización.
- Lo protegen restricciones y triggers, y atiende muchas transacciones cortas y concurrentes.

El esquema `dw` es OLAP:
- Está desnormalizado a propósito (la categoría vive en el producto, el día de la semana en el tiempo).
- Solo recibe cargas del ETL y atiende pocas consultas largas que recorren todo el historial.

Separarlos evita que un reporte de dos años compita por bloqueos y caché con las ventas del mostrador.
La consulta de la sección 1 lo muestra: en el OLTP tarda tres veces más que en la estrella porque
debe unir 10 particiones y calcular el importe de cada renglón.
