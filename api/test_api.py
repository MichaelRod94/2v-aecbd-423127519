"""Pruebas de la API contra la base proyecto_test.

La primera vez carga 01, 02 y 03 en proyecto_test (~20 s); después la reutiliza.
Para forzar la recarga (si cambió el esquema):  $env:RECARGAR = '1'; pytest
Los productos de prueba usan SKU del rango 9000 (ninguno de la carga llega ahí) y se
borran antes y después de cada prueba.
"""

import json
import os
import pathlib
import xml.etree.ElementTree as ET

import psycopg
import pytest
from fastapi.testclient import TestClient

DSN = os.environ.get("TEST_DATABASE_URL", "host=localhost port=5433 dbname=proyecto_test user=postgres")
os.environ["DATABASE_URL"] = DSN  # la API se conecta a la base de pruebas

from main import app  # noqa: E402

AQUI = pathlib.Path(__file__).parent
api = TestClient(app)


def ejemplo(nombre):
    return (AQUI / "ejemplos" / nombre).read_bytes()


def total_productos():
    with psycopg.connect(DSN) as conn:
        return conn.execute("SELECT count(*) FROM producto").fetchone()[0]


@pytest.fixture(scope="session", autouse=True)
def base():
    with psycopg.connect(DSN, autocommit=True) as conn:
        lista = conn.execute("SELECT to_regprocedure('fn_siguiente_folio(smallint)') IS NOT NULL").fetchone()[0]
        if os.environ.get("RECARGAR") or not lista:
            for script in ("01_ddl.sql", "02_carga.sql", "03_vistas_triggers.sql"):
                conn.execute((AQUI.parent / "sql" / script).read_text(encoding="utf-8"))


@pytest.fixture(autouse=True)
def limpia():
    borrar = "DELETE FROM producto WHERE sku LIKE '%-9___'"
    with psycopg.connect(DSN, autocommit=True) as conn:
        conn.execute(borrar)
    yield
    with psycopg.connect(DSN, autocommit=True) as conn:
        conn.execute(borrar)


NUEVO = {"sku": "FRE-9101", "fabricante": "Prueba", "numero_parte": "T-9101",
         "descripcion": "Balata de prueba", "id_categoria": 1, "costo": 100, "precio_lista": 150}


def test_listado_paginado():
    r = api.get("/productos", params={"pagina": 2, "tamanio": 10})
    assert r.status_code == 200
    cuerpo = r.json()
    assert cuerpo["total"] == 164
    assert [p["id_producto"] for p in cuerpo["datos"]] == list(range(11, 21))
    assert api.get("/productos", params={"pagina": 99}).json()["datos"] == []
    assert api.get("/productos", params={"tamanio": 500}).status_code == 422


def test_crud_completo():
    r = api.post("/productos", json=NUEVO)
    assert r.status_code == 201
    id_ = r.json()["id_producto"]
    assert api.get(f"/productos/{id_}").json()["sku"] == "FRE-9101"

    r = api.put(f"/productos/{id_}", json=NUEVO | {"precio_lista": 175.5})
    assert r.status_code == 200 and r.json()["precio_lista"] == 175.5

    assert api.delete(f"/productos/{id_}").status_code == 204
    assert api.get(f"/productos/{id_}").status_code == 404


def test_404_en_id_inexistente():
    assert api.get("/productos/999999").status_code == 404
    assert api.put("/productos/999999", json=NUEVO).status_code == 404
    assert api.delete("/productos/999999").status_code == 404


@pytest.mark.parametrize("cambio, estado, restriccion", [
    ({"sku": "FRE-0001"}, 409, "uq_producto_sku"),            # SKU repetido
    ({"id_categoria": 99}, 409, "fk_producto_categoria"),     # categoría inexistente
    ({"precio_lista": 50}, 422, "ck_producto_precio"),         # precio menor que el costo
    ({"sku": "freno-1"}, 422, "ck_producto_sku"),              # formato de SKU
    ({"descripcion": "x" * 151}, 422, None),                   # más largo que varchar(150)
])
def test_errores_de_la_base(cambio, estado, restriccion):
    r = api.post("/productos", json=NUEVO | cambio)
    assert r.status_code == estado, r.json()
    assert r.json()["restriccion"] == restriccion


def test_tipo_invalido_lo_rechaza_fastapi():
    r = api.post("/productos", json=NUEVO | {"costo": "barato"})
    assert r.status_code == 422 and r.json()["detail"][0]["loc"] == ["body", "costo"]


def test_no_se_borra_un_producto_con_ventas():
    r = api.delete("/productos/1")
    assert r.status_code == 409 and r.json()["sqlstate"] == "23503"


def test_exportar_json_y_xml():
    assert len(api.get("/productos/exportar").json()) == 164
    r = api.get("/productos/exportar", params={"formato": "xml"})
    assert r.headers["content-type"] == "application/xml"
    assert len(ET.fromstring(r.content).findall("producto")) == 164
    assert api.get("/productos/exportar", params={"formato": "csv"}).status_code == 422


def test_lote_json():
    r = api.post("/productos/lote", content=ejemplo("lote_ok.json"), headers={"content-type": "application/json"})
    assert r.status_code == 201 and r.json()["insertados"] == 2


def test_lote_xml():
    r = api.post("/productos/lote", content=ejemplo("lote_ok.xml"), headers={"content-type": "application/xml"})
    assert r.status_code == 201
    assert [p["sku"] for p in r.json()["productos"]] == ["FRE-9003", "SUS-9004"]


def test_lote_es_todo_o_nada():
    antes = total_productos()
    r = api.post("/productos/lote", content=ejemplo("lote_falla.json"), headers={"content-type": "application/json"})
    assert r.status_code == 409 and r.json()["restriccion"] == "uq_producto_sku"
    assert total_productos() == antes  # las dos primeras filas, que eran válidas, tampoco entraron


def test_lote_invalido():
    r = api.post("/productos/lote", content=ejemplo("lote_mal_formado.xml"), headers={"content-type": "application/xml"})
    assert r.status_code == 422 and "XML mal formado" in r.json()["detail"]
    sin_costo = [{k: v for k, v in NUEVO.items() if k != "costo"}]
    r = api.post("/productos/lote", content=json.dumps(sin_costo), headers={"content-type": "application/json"})
    assert r.status_code == 422 and r.json()["detail"][0]["loc"] == [0, "costo"]


def test_reporte_ventas_por_sucursal():
    r = api.get("/reportes/ventas-sucursal", params={"desde": "2026-11-01", "hasta": "2026-11-30"})
    assert r.status_code == 200
    filas = r.json()
    assert {f["sucursal"] for f in filas} == {"IZC", "TLA", "ECA", "NAU", "TUL"}
    for suc in ("IZC", "TLA"):
        assert sum(f["peso_pct"] for f in filas if f["sucursal"] == suc) == pytest.approx(100, abs=0.3)

    solo_tla = api.get("/reportes/ventas-sucursal", params={"desde": "2026-11-01", "hasta": "2026-11-30", "id_sucursal": 2})
    assert {f["sucursal"] for f in solo_tla.json()} == {"TLA"}

    assert api.get("/reportes/ventas-sucursal", params={"desde": "2026-12-01", "hasta": "2026-11-01"}).status_code == 422
