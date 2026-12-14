# Declaración de uso de IA

## Herramientas

| Herramienta | Modelo | Forma de uso |
|---|---|---|
| Claude (chat en claude.ai) | Claude Opus 5.5 | Conversación para analizar el negocio y el diseño de la base de datos. |
| Claude Code (CLI y app de escritorio) | Claude Opus 5.5 | Asistente agéntico con acceso al repositorio: leía los archivos, proponía y escribía cambios y ejecutaba comandos en mi equipo. |

## Por qué la IA entró primero en el diseño

El enunciado prohíbe usar un ORM y exige que el esquema salga de `sql/01` a `sql/09` sobre una base vacía. Eso hace al proyecto *database first*: la base de datos es la fuente de verdad y la API se adapta a ella. Por eso usé la IA primero para revisar el análisis y el modelo, y solo después para el código.

## Para qué la usé

| Módulo | Herramienta | Uso |
|---|---|---|
| A. Análisis y normalización | Claude | Análisis colaborativo de mi plan de negocio para encontrar huecos en la aplicación que propuse (procesos y datos que faltaban). Revisión de la normalización hasta FNBC y definición de las reglas de negocio que después se volvieron restricciones. |
| B. Implementación física y consultas | Claude Code | Revisión de la arquitectura a nivel de SQL: DDL, llaves compuestas, consultas de negocio, índices y lectura de los planes de ejecución. |
| C. API | Claude Code | Asesoría sobre FastAPI con psycopg 3 sin ORM: consultas parametrizadas, importación en una sola transacción y códigos 404, 409 y 422. |
| D. Distribución y concurrencia | Claude Code | Revisión de la fragmentación por sucursal, los savepoints, el 2PC y el script que provoca los fenómenos de concurrencia. |
| E. OLAP y conocimiento | Claude Code | Revisión del esquema estrella, el ETL re-ejecutable y la vista materializada; apoyo con la configuración de Metabase. |
| F. Entrega y reproducibilidad | Claude Code | Asesoría para levantar todo con Docker (PostgreSQL 16, API y Metabase) y revisión del README. |
| Informe | Claude Code | Apoyo con la estructura y la redacción. Las decisiones y las cifras son mías y salen de `evidencias/`. |

En los módulos B a F, Claude Code también escribió borradores de SQL, Python y documentación. Ninguno entró al repositorio sin que yo lo leyera, lo ejecutara y lo corrigiera.

## Qué verifiqué yo y cómo

- Ejecuté `sql/01` a `sql/09` en orden sobre una base vacía, con `ON_ERROR_STOP=1`, en un PostgreSQL 16 local y en el contenedor `postgres:16.16`.
- Comparé las huellas md5 de `venta` y `detalle_venta` en los dos servidores: coinciden (están en el README).
- Leí cada plan de ejecución de `evidencias/05_indices_salida.txt`, incluido el caso en que el índice no se usa.
- Corrí las pruebas de la API (`api/test_api.py`) y probé en `/docs` la exportación JSON y XML y el lote de importación que falla sin dejar rastro.
- Corrí `evidencias/concurrencia.py` y revisé su salida en los tres niveles de aislamiento.
- Revisé cada cifra de `docs/hallazgos.md` y del informe contra las salidas de `evidencias/`.
- Cloné el repositorio en limpio y lo levanté con `docker compose` siguiendo solo el README.

## Lo que decidí yo

- La idea del negocio y la propuesta original de la aplicación.
- Dejar mi stack habitual (.NET con Entity Framework) y usar Python, FastAPI y psycopg 3 para cumplir la regla de no usar ORM.
- Aceptar, corregir o rechazar cada propuesta antes de llevarla al repositorio.

## Dónde no usé IA

- En la defensa: la presento sin asistentes, como pide el enunciado.
