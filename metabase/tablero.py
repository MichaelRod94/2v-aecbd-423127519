"""Arma el tablero de Metabase sobre el almacén dw (solo hace falta si se pierde la base H2).

El tablero ya viene guardado en metabase/metabase.db/. Para reconstruirlo desde cero:
    docker compose stop metabase
    Remove-Item -Recurse -Force metabase/metabase.db
    docker compose up -d metabase      # esperar ~1 min a que http://localhost:3000 responda
    python metabase/tablero.py

Usa la API de Metabase: crea la cuenta de administrador, conecta la base, crea seis preguntas
en SQL y las acomoda en un tablero con un filtro por sucursal. Solo biblioteca estándar.
"""

import json
import urllib.request

URL = "http://localhost:3000/api"
ADMIN = {"email": "admin@refaccionaria.test", "password": "Tablero-423127519"}  # cuenta local, ver README
SUCURSALES = ["ECA", "IZC", "NAU", "TLA", "TUL"]
FILTRO = "[[AND sucursal = {{sucursal}}]]"  # Metabase quita el bloque si el filtro está vacío
MESES = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]

sesion = None


def api(metodo, ruta, cuerpo=None):
    req = urllib.request.Request(URL + ruta, method=metodo, data=json.dumps(cuerpo).encode() if cuerpo else None,
                                 headers={"Content-Type": "application/json", **({"X-Metabase-Session": sesion} if sesion else {})})
    with urllib.request.urlopen(req) as r:
        texto = r.read()
        return json.loads(texto) if texto else None


# Cada pregunta: (nombre, tipo de gráfica, SQL, ajustes de visualización, ¿responde al filtro?)
PREGUNTAS = [
    ("Ene–nov 2026 contra 2025", "scalar", f"""
SELECT round(100 * (sum(importe) FILTER (WHERE anio = 2026)
                    / sum(importe) FILTER (WHERE anio = 2025) - 1), 1) AS cambio_pct
FROM dw.cubo_ventas_mes
WHERE anio IN (2025, 2026) AND mes <= 11 {FILTRO}""",
     {"column_settings": {'["name","cambio_pct"]': {"suffix": " %"}}}, True),

    ("Ingreso y margen por mes", "line", f"""
SELECT make_date(anio, mes, 1) AS mes, round(sum(importe)) AS ingreso, round(sum(margen)) AS margen
FROM dw.cubo_ventas_mes
WHERE true {FILTRO}
GROUP BY 1 ORDER BY 1""",
     {"graph.dimensions": ["mes"], "graph.metrics": ["ingreso", "margen"]}, True),

    ("Participación de cada sucursal en el ingreso mensual", "bar", """
SELECT make_date(anio, mes, 1) AS mes, sucursal, round(sum(importe)) AS ingreso
FROM dw.cubo_ventas_mes
GROUP BY 1, 2 ORDER BY 1, 2""",
     {"graph.dimensions": ["mes", "sucursal"], "graph.metrics": ["ingreso"],
      "stackable.stack_type": "normalized"}, False),  # compara sucursales: no se filtra

    ("Margen por tipo de cliente (%)", "row", f"""
SELECT tipo_cliente, round(100 * sum(margen) / sum(importe), 1) AS margen_pct
FROM dw.cubo_ventas_mes
WHERE true {FILTRO}
GROUP BY 1 ORDER BY 2 DESC""",
     {"graph.dimensions": ["tipo_cliente"], "graph.metrics": ["margen_pct"],
      "graph.x_axis.title_text": "Tipo de cliente", "graph.y_axis.title_text": "Margen %"}, True),

    ("Estacionalidad: unidades por categoría y mes (100 = promedio de la categoría)", "table", f"""
WITH m AS (
    SELECT categoria, mes, sum(unidades)::numeric / count(DISTINCT anio) AS unidades
    FROM dw.cubo_ventas_mes
    WHERE true {FILTRO}
    GROUP BY 1, 2
), i AS (
    SELECT categoria, mes, round(100 * unidades / avg(unidades) OVER (PARTITION BY categoria)) AS indice
    FROM m
)
SELECT categoria, {", ".join(f"max(indice) FILTER (WHERE mes = {n}) AS {m}" for n, m in enumerate(MESES, 1))}
FROM i GROUP BY 1 ORDER BY 1""",
     {"table.column_formatting": [{"columns": MESES, "type": "range", "colors": ["#FFFFFF", "#509EE3"],
                                   "min_type": None, "max_type": None, "highlight_row": False}]}, True),

    ("Talleres frecuentes perdidos y activos", "bar", f"""  -- perdido: más de 90 días sin comprar
WITH por_suc AS (  -- la sucursal donde más compra cada taller
    SELECT f.id_cliente, f.id_sucursal,
           row_number() OVER (PARTITION BY f.id_cliente ORDER BY sum(f.importe) DESC) AS orden
    FROM dw.fact_venta f JOIN dw.dim_cliente c USING (id_cliente)
    WHERE c.tipo = 'TALLER'
    GROUP BY f.id_cliente, f.id_sucursal
), taller AS (
    SELECT f.id_cliente, min(t.fecha) AS primera, max(t.fecha) AS ultima,
           count(DISTINCT (f.id_sucursal, f.folio)) AS tickets
    FROM dw.fact_venta f
    JOIN dw.dim_tiempo t USING (id_tiempo)
    JOIN dw.dim_cliente c USING (id_cliente)
    WHERE c.tipo = 'TALLER'
    GROUP BY f.id_cliente
), frecuente AS (
    SELECT s.clave AS sucursal, (SELECT max(fecha) FROM dw.dim_tiempo) - x.ultima AS dias_sin_comprar
    FROM taller x
    JOIN por_suc ps ON ps.id_cliente = x.id_cliente AND ps.orden = 1
    JOIN dw.dim_sucursal s ON s.id_sucursal = ps.id_sucursal
    WHERE x.tickets >= 6 AND x.tickets >= greatest((x.ultima - x.primera) / 30.4, 1)
)
SELECT sucursal, count(*) FILTER (WHERE dias_sin_comprar > 90) AS perdidos,
       count(*) FILTER (WHERE dias_sin_comprar <= 90) AS activos
FROM frecuente
WHERE true {FILTRO}
GROUP BY 1 ORDER BY 2 DESC""",
     {"graph.dimensions": ["sucursal"], "graph.metrics": ["perdidos", "activos"],
      "stackable.stack_type": "stacked",
      "series_settings": {"perdidos": {"color": "#ED6E6E"}, "activos": {"color": "#C7CDD4"}}}, True),
]

# Posición en la cuadrícula de 24 columnas: (fila, columna, ancho, alto), en el orden de PREGUNTAS
POSICIONES = [(0, 0, 6, 6), (0, 6, 18, 6), (6, 0, 10, 7), (6, 10, 7, 7), (13, 0, 24, 9), (6, 17, 7, 7)]

if __name__ == "__main__":
    token = api("GET", "/session/properties")["setup-token"]
    sesion = api("POST", "/setup", {
        "token": token,
        "user": {"first_name": "Admin", "last_name": "AECBD", "site_name": "Refaccionaria", **ADMIN},
        "prefs": {"site_name": "Refaccionaria", "site_locale": "es", "allow_tracking": False},
    })["id"]
    base = api("POST", "/database", {"engine": "postgres", "name": "Refaccionaria", "details": {
        "host": "db", "port": 5432, "dbname": "proyecto", "user": "postgres", "password": "aecbd"}})["id"]

    filtro = {"id": "sucursal", "name": "Sucursal", "slug": "sucursal", "type": "string/=", "sectionId": "string",
              "values_source_type": "static-list", "values_source_config": {"values": SUCURSALES}}
    tablero = api("POST", "/dashboard", {"name": "Ventas de la refaccionaria (dic 2024 – nov 2026)",
                                         "description": "Fuente: almacén dw (sql/08). Consultas en metabase/tablero.py."})["id"]
    tarjetas = []
    for i, ((nombre, tipo, sql, ajustes, filtrable), (fila, col, ancho, alto)) in enumerate(zip(PREGUNTAS, POSICIONES)):
        etiquetas = {"sucursal": {"id": "sucursal", "name": "sucursal", "display-name": "Sucursal", "type": "text"}} if filtrable else {}
        tarjeta = api("POST", "/card", {"name": nombre, "display": tipo, "visualization_settings": ajustes, "type": "question",
                                        "dataset_query": {"type": "native", "database": base,
                                                          "native": {"query": sql.strip(), "template-tags": etiquetas}}})["id"]
        tarjetas.append({"id": -1 - i, "card_id": tarjeta, "row": fila, "col": col, "size_x": ancho, "size_y": alto,
                         "parameter_mappings": [{"parameter_id": "sucursal", "card_id": tarjeta,
                                                 "target": ["variable", ["template-tag", "sucursal"]]}] if filtrable else []})
    api("PUT", f"/dashboard/{tablero}", {"parameters": [filtro], "dashcards": tarjetas})

    # Comprobación: cada pregunta corre y devuelve filas
    for t in tarjetas:
        filas = api("POST", f"/card/{t['card_id']}/query")["data"]["rows"]
        assert filas, f"la pregunta {t['card_id']} no devolvió filas"
    print(f"Tablero listo: http://localhost:3000/dashboard/{tablero}")
