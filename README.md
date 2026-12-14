# 2v-aecbd-423127519 · Refaccionaria automotriz

Proyecto de segunda vuelta del Seminario de Análisis y Extracción de Conocimientos de Bases de Datos (clave 10645), FES Cuautitlán, UNAM.

| | |
|---|---|
| Alumno | Michael Rodríguez Reséndiz |
| Número de cuenta | 423127519 |
| Dominio asignado | Refaccionaria automotriz (último dígito 9) |

## Requisitos previos

| Qué | Versión probada | Para qué |
|---|---|---|
| Docker Desktop (o Docker Engine) con Compose v2 | Docker Desktop 4.68, Engine 29.3.1, Compose 5.1.1 | Levantar la base, la API y el tablero |
| Puertos libres en 127.0.0.1 | 5434, 8000 y 3000 | PostgreSQL, API y Metabase |
| Python (opcional) | 3.14 | Solo para correr las pruebas de la API y `evidencias/concurrencia.py` desde el equipo |

Las imágenes llevan versión fija: `postgres:16.16`, `metabase/metabase:v0.65.7.4` y `python:3.14-slim` (base de la API). Ya descargadas ocupan unos 2.8 GB, casi todo de Metabase.

## Cómo levantar el proyecto desde cero

```powershell
git clone https://github.com/MichaelRod94/2v-aecbd-423127519.git 2v-aecbd-423127519
cd 2v-aecbd-423127519
docker compose up -d
docker compose ps
```

Al terminar, `db` aparece como `healthy` y los otros dos servicios como `running`. Al primer arranque ocurre esto:

1. **`db`** (PostgreSQL 16.16) crea la base `proyecto` y ejecuta `sql/01_ddl.sql` … `sql/09_olap.sql` en orden numérico. `sql/` se monta en `/docker-entrypoint-initdb.d`, y la imagen corre cada script con `psql -v ON_ERROR_STOP=1`. Mientras dura la carga, el servidor solo acepta conexiones locales, así que no aparece como `healthy` hasta que termina.
2. **`api`** se construye con `api/Dockerfile` y arranca cuando `db` ya está `healthy`.
3. **`metabase`** abre la base H2 que viene en `metabase/metabase.db/`. Esa base ya trae la conexión a PostgreSQL, las preguntas y el tablero.

La salida de los scripts se ve con `docker compose logs db`. En `07_transacciones.sql` aparecen dos `ERROR` a propósito, los dos por el `CHECK` de existencia del inventario. El primero se deshace con `ROLLBACK TO SAVEPOINT` y la venta continúa. El segundo hace que esa sucursal vote «abortar» en el 2PC. El script los rodea con `\set ON_ERROR_STOP off`.

**Volver a correr los scripts en orden.** `01` borra y vuelve a crear todo, incluido el schema `dw`:

```powershell
Get-ChildItem sql\*.sql | ForEach-Object { docker compose exec -T db psql -U postgres -d proyecto -v ON_ERROR_STOP=1 -f "/docker-entrypoint-initdb.d/$($_.Name)" }
```

```bash
for f in sql/*.sql; do docker compose exec -T db psql -U postgres -d proyecto -v ON_ERROR_STOP=1 -f "/docker-entrypoint-initdb.d/$(basename "$f")"; done
```

**Empezar con la base vacía:** `docker compose down -v` borra el volumen de datos y después `docker compose up -d` vuelve a cargar todo.

**Consola SQL:** `docker compose exec db psql -U postgres -d proyecto`. Desde el equipo, con cualquier cliente: host `127.0.0.1`, puerto `5434`, usuario `postgres`, contraseña `aecbd`.

### Qué cambia respecto al `docker-compose.yml` de partida

| Cambio | Motivo |
|---|---|
| Usuario `postgres` y puerto `5434`, solo en 127.0.0.1 | Evita chocar con un PostgreSQL local en 5432 y no expone la base a la red |
| `sql/` montado en `/docker-entrypoint-initdb.d` | Los scripts corren solos y en orden sobre la base vacía |
| `max_prepared_transactions=10` | `sql/07` usa `PREPARE TRANSACTION` (2PC); con el valor por defecto, 0, falla |
| `TZ=America/Mexico_City` | Zona horaria del negocio para `now()` y para las bitácoras |
| `healthcheck` en `db` | La API y Metabase esperan a que termine la carga |
| Servicio `api` | FastAPI en el puerto 8000 |
| Metabase con versión fija y `metabase/` como volumen | El tablero viaja en el repositorio (base H2) |

### Tablero (Metabase)

Abrir <http://localhost:3000> y entrar con la cuenta local del contenedor: usuario `admin@refaccionaria.test`, contraseña `Tablero-423127519`. El tablero **Ventas de la refaccionaria (dic 2024 – nov 2026)** está en «Nuestros análisis» y lee del almacén `dw`:

| Visualización | Tipo | Pregunta de negocio |
|---|---|---|
| Ingreso de ene–nov 2026 contra 2025 | Indicador | PN-02 |
| Ingreso y margen por mes | Línea | PN-02 |
| Participación de cada sucursal en el ingreso mensual | Barras apiladas al 100 % | PN-02 |
| Margen por tipo de cliente | Barras horizontales | PN-02, PN-05 |
| Talleres frecuentes perdidos y activos | Barras apiladas | PN-04 |
| Estacionalidad: unidades por categoría y mes | Tabla con mapa de calor | PN-01 |

El filtro **Sucursal** se aplica a todas las visualizaciones menos la de participación, que compara las sucursales entre sí. Las capturas están en `evidencias/tablero.png` (sin filtro) y `evidencias/tablero_filtro_eca.png` (Ecatepec).

Si se pierde la base H2, `metabase/tablero.py` arma el tablero de nuevo con la API de Metabase; los pasos están al inicio del archivo. Ese archivo también contiene el SQL de cada visualización.

## Tiempo de carga de datos

Medido en una laptop con Intel Core i7-1255U, 32 GB de RAM, Windows 11 y Docker Desktop sobre WSL2:

| Operación | Tiempo |
|---|---|
| `docker compose up -d` con la base vacía, hasta que `db` aparece como `healthy` (initdb y `sql/01` a `09`) | **40.5 s** |
| Volver a correr `sql/01` a `09` sobre la base existente | **15.0 s** |
| Arranque de Metabase hasta que responde | ~40 s |

Tiempo de cada script en la segunda corrida:

| Script | s | Script | s | Script | s |
|---|---|---|---|---|---|
| 01_ddl | 0.7 | 04_consultas | 0.8 | 07_transacciones | 0.5 |
| 02_carga | 4.9 | 05_indices | 0.8 | 08_estrella_etl | 4.7 |
| 03_vistas_triggers | 0.5 | 06_particiones | 0.9 | 09_olap | 1.3 |

**Reproducibilidad.** La carga empieza con `setseed(0.423127519)`. Las huellas md5 de `venta` (`9192dc65c504647bf60516067f1f6dd7`) y de `detalle_venta` (`30bda790a9356b71b858665b62f34fe2`) salen iguales en este contenedor y en un PostgreSQL 16.16 instalado directamente en Windows. Para comprobarlas:

```sql
SELECT md5(string_agg(id_sucursal || '|' || folio || '|' || fecha_hora || '|' || coalesce(id_cliente, 0) || '|' || id_empleado || '|' || forma_pago, ',' ORDER BY id_sucursal, folio)) FROM venta;
SELECT md5(string_agg(id_sucursal || '|' || folio || '|' || id_producto || '|' || cantidad || '|' || precio_unitario || '|' || descuento_pct, ',' ORDER BY id_sucursal, folio, id_producto)) FROM detalle_venta;
```

## Cómo probar la API

La documentación interactiva está en <http://localhost:8000/docs>. Desde ahí se prueba cada endpoint. Los mismos casos con `curl` (en Windows PowerShell 5.1 hay que escribir `curl.exe`, porque `curl` es un alias de `Invoke-WebRequest`):

```powershell
curl.exe "http://localhost:8000/productos?pagina=1&tamanio=5"
curl.exe "http://localhost:8000/productos/1"
curl.exe "http://localhost:8000/productos/99999"
curl.exe "http://localhost:8000/productos/exportar?formato=json"
curl.exe "http://localhost:8000/productos/exportar?formato=xml"
curl.exe "http://localhost:8000/reportes/ventas-sucursal?desde=2026-11-01&hasta=2026-11-30&id_sucursal=1"
curl.exe -X POST "http://localhost:8000/productos/lote" -H "Content-Type: application/json" --data-binary "@api/ejemplos/lote_ok.json"
curl.exe -X POST "http://localhost:8000/productos/lote" -H "Content-Type: application/json" --data-binary "@api/ejemplos/lote_falla.json"
curl.exe -X POST "http://localhost:8000/productos/lote" -H "Content-Type: application/xml" --data-binary "@api/ejemplos/lote_mal_formado.xml"
```

Respuestas esperadas: 200 en el listado, el detalle, las exportaciones y el reporte; 404 en el producto 99999. `lote_ok.json` responde 201 y, si se manda de nuevo, 409 porque los SKU ya existen. `lote_falla.json` responde 409 y no inserta ninguna fila. `lote_mal_formado.xml` responde 422. Hay un lote XML válido en `api/ejemplos/lote_ok.xml`.

**Pruebas automáticas** (16 casos): corren contra una base aparte, `proyecto_test`. La primera vez cargan en ella `01` a `03`.

```powershell
docker compose exec db createdb -U postgres proyecto_test
python -m venv .venv
.venv\Scripts\pip install -r api/requirements.txt
$env:TEST_DATABASE_URL = 'host=127.0.0.1 port=5434 dbname=proyecto_test user=postgres password=aecbd'
cd api; ..\.venv\Scripts\python -m pytest -q
```

## Mapa del repositorio

| Módulo | Requisito | Archivo |
|---|---|---|
| A | Descripción del negocio, reglas RN-01…, preguntas PN-01…, justificación del SGBD | `docs/requerimientos.md` |
| A | Tabla plana, dependencias funcionales, anomalías, 1FN → 3FN y FNBC | `docs/normalizacion.md` |
| A | Diagrama E/R | `docs/er.png` (fuente: `docs/er.mmd`) |
| A | Diccionario de datos y trazabilidad de regla a restricción | `docs/diccionario.md` |
| B | DDL con PK, FK, CHECK, UNIQUE y DEFAULT | `sql/01_ddl.sql` |
| B | Carga con semilla y volúmenes mínimos | `sql/02_carga.sql` |
| B | Vista y trigger PL/pgSQL | `sql/03_vistas_triggers.sql` |
| B | 10 consultas complejas | `sql/04_consultas.sql` |
| B | Índices, `EXPLAIN (ANALYZE, BUFFERS)` y casos en que no se usan | `sql/05_indices.sql`, `docs/planes.md`, `evidencias/05_indices_salida.txt` |
| C | API: CRUD, reporte, exportación JSON/XML, lote transaccional y códigos de error | `api/main.py`, `api/requirements.txt`, `api/Dockerfile` |
| C | Ejemplos de JSON y XML | `api/ejemplos/` |
| C | Pruebas de la API | `api/test_api.py` |
| D | Fragmentación, replicación y propiedades de corrección | `docs/distribucion.md` |
| D | Particionamiento declarativo y *partition pruning* | `sql/06_particiones.sql`, `evidencias/06_particiones_salida.txt` |
| D | Transacción multitabla con SAVEPOINT y 2PC | `sql/07_transacciones.sql`, `evidencias/07_transacciones_salida.txt`, `docs/distribucion.md` (§6) |
| D | Fenómenos de concurrencia en tres niveles de aislamiento | `docs/concurrencia.md`, `evidencias/concurrencia.py`, `evidencias/concurrencia_salida.md` |
| E | Esquema estrella, ETL re-ejecutable y cubo materializado | `sql/08_estrella_etl.sql`, `evidencias/08_estrella_salida.txt` |
| E | Consultas OLAP con su operación | `sql/09_olap.sql`, `evidencias/09_olap_salida.txt` |
| E | Tablero con 6 visualizaciones y filtro por sucursal | `metabase/` (base H2 y `tablero.py`), `evidencias/tablero.png`, `evidencias/tablero_filtro_eca.png` |
| E | Respuestas PN-01 a PN-05, hallazgos, ROLAP/MOLAP/HOLAP y OLTP frente a OLAP | `docs/hallazgos.md` |
| F | Arranque reproducible | `docker-compose.yml`, este README |
| F | Informe técnico | `docs/informe.pdf` |
| F | Declaración de uso de IA | `docs/uso-ia.md` |
