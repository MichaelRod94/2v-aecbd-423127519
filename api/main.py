"""API de la refaccionaria: catálogo de productos, intercambio JSON/XML y reporte de ventas.

Sin ORM: cada operación es SQL escrito a mano y parametrizado (los valores viajan
separados del texto de la consulta, así que no hay inyección SQL). Las reglas de negocio
viven en la base de datos; la API traduce sus errores a códigos HTTP:

    23505 unique_violation, 23503 foreign_key_violation  -> 409
    23514 check_violation, 23502 not_null_violation, 22xxx -> 422
    id inexistente                                          -> 404

Ejecutar:  uvicorn main:app --reload   (desde la carpeta api/)
"""

import os
import xml.etree.ElementTree as ET
from datetime import date
from decimal import Decimal
from typing import Literal

import psycopg
from fastapi import Depends, FastAPI, HTTPException, Query, Request, Response
from fastapi.responses import JSONResponse
from psycopg import errors
from psycopg.rows import dict_row
from pydantic import BaseModel, TypeAdapter, ValidationError

DSN_LOCAL = "host=localhost port=5433 dbname=proyecto user=postgres"  # contraseña: pgpass

app = FastAPI(title="Refaccionaria AutoPartes Norte", version="1.0")


def conexion():
    # simplificación: una conexión por petición; un pool (psycopg_pool) si hubiera carga real
    with psycopg.connect(os.environ.get("DATABASE_URL", DSN_LOCAL),
                         row_factory=dict_row, autocommit=True) as conn:
        yield conn


@app.exception_handler(psycopg.IntegrityError)
@app.exception_handler(psycopg.DataError)
def error_de_base(_: Request, e: psycopg.Error):
    conflicto = isinstance(e, (errors.UniqueViolation, errors.ForeignKeyViolation))
    return JSONResponse(status_code=409 if conflicto else 422, content={
        "detail": e.diag.message_primary,
        "detalle": e.diag.message_detail,
        "restriccion": e.diag.constraint_name,
        "sqlstate": e.sqlstate,
    })


# Productos (CRUD) ---------------------------------------------------------------

class ProductoIn(BaseModel):
    """Los formatos y rangos (SKU, precio >= costo, longitudes) los valida la base de datos."""
    sku: str
    fabricante: str
    numero_parte: str
    descripcion: str
    id_categoria: int
    unidad: Literal["PZA", "JGO", "LT", "KIT"] = "PZA"
    costo: Decimal
    precio_lista: Decimal
    activo: bool = True


COLUMNAS = "id_producto, sku, fabricante, numero_parte, descripcion, id_categoria, unidad, costo, precio_lista, activo"
INSERTAR = f"""
    INSERT INTO producto (sku, fabricante, numero_parte, descripcion, id_categoria, unidad, costo, precio_lista, activo)
    VALUES (%(sku)s, %(fabricante)s, %(numero_parte)s, %(descripcion)s, %(id_categoria)s, %(unidad)s,
            %(costo)s, %(precio_lista)s, %(activo)s)
    RETURNING {COLUMNAS}"""


@app.get("/productos")
def listar_productos(pagina: int = Query(1, ge=1), tamanio: int = Query(20, ge=1, le=100),
                     conn=Depends(conexion)):
    total = conn.execute("SELECT count(*) AS n FROM producto").fetchone()["n"]
    datos = conn.execute(f"SELECT {COLUMNAS} FROM producto ORDER BY id_producto LIMIT %s OFFSET %s",
                         (tamanio, (pagina - 1) * tamanio)).fetchall()
    return {"pagina": pagina, "tamanio": tamanio, "total": total, "datos": datos}


# Va antes de /productos/{id_producto}: si no, «exportar» se tomaría como un id.
@app.get("/productos/exportar", responses={200: {"content": {"application/xml": {}}}})
def exportar_productos(formato: Literal["json", "xml"] = "json", conn=Depends(conexion)):
    filas = conn.execute(f"SELECT {COLUMNAS} FROM producto ORDER BY id_producto").fetchall()
    if formato == "json":
        return filas
    raiz = ET.Element("productos")
    for fila in filas:
        nodo = ET.SubElement(raiz, "producto")
        for columna, valor in fila.items():
            ET.SubElement(nodo, columna).text = str(valor).lower() if isinstance(valor, bool) else str(valor)
    return Response(ET.tostring(raiz, encoding="utf-8", xml_declaration=True), media_type="application/xml")


@app.get("/productos/{id_producto}")
def obtener_producto(id_producto: int, conn=Depends(conexion)):
    fila = conn.execute(f"SELECT {COLUMNAS} FROM producto WHERE id_producto = %s", (id_producto,)).fetchone()
    if fila is None:
        raise HTTPException(404, f"No existe el producto {id_producto}")
    return fila


@app.post("/productos", status_code=201)
def crear_producto(p: ProductoIn, conn=Depends(conexion)):
    return conn.execute(INSERTAR, p.model_dump()).fetchone()


@app.put("/productos/{id_producto}")
def modificar_producto(id_producto: int, p: ProductoIn, conn=Depends(conexion)):
    fila = conn.execute(f"""
        UPDATE producto
           SET sku = %(sku)s, fabricante = %(fabricante)s, numero_parte = %(numero_parte)s,
               descripcion = %(descripcion)s, id_categoria = %(id_categoria)s, unidad = %(unidad)s,
               costo = %(costo)s, precio_lista = %(precio_lista)s, activo = %(activo)s
         WHERE id_producto = %(id_producto)s
        RETURNING {COLUMNAS}""", p.model_dump() | {"id_producto": id_producto}).fetchone()
    if fila is None:
        raise HTTPException(404, f"No existe el producto {id_producto}")
    return fila


@app.delete("/productos/{id_producto}", status_code=204)
def borrar_producto(id_producto: int, conn=Depends(conexion)):
    # Un producto con ventas o compras no se borra (FK RESTRICT -> 409): se da de baja con PUT activo=false.
    if conn.execute("DELETE FROM producto WHERE id_producto = %s", (id_producto,)).rowcount == 0:
        raise HTTPException(404, f"No existe el producto {id_producto}")


# Importación por lote (JSON o XML, todo o nada) -------------------------------------

LOTE = TypeAdapter(list[ProductoIn])
EJEMPLO_XML = """<productos>
  <producto><sku>FRE-9001</sku><fabricante>Brembo</fabricante><numero_parte>P-9001</numero_parte>
    <descripcion>Balata delantera cerámica</descripcion><id_categoria>1</id_categoria>
    <costo>420.00</costo><precio_lista>590.00</precio_lista></producto>
</productos>"""


@app.post("/productos/lote", status_code=201, openapi_extra={"requestBody": {"required": True, "content": {
    "application/json": {"schema": {"type": "array", "items": {"$ref": "#/components/schemas/ProductoIn"}}},
    "application/xml": {"schema": {"type": "string"}, "example": EJEMPLO_XML},
}}})
async def importar_lote(request: Request, conn=Depends(conexion)):
    """Alta de una lista de productos. Si una sola fila falla, no entra ninguna."""
    # simplificación: async para leer el cuerpo crudo (JSON o XML); las inserciones bloquean el event loop
    # mientras dura el lote. run_in_threadpool si llegaran lotes grandes en paralelo.
    cuerpo = await request.body()
    try:
        if "xml" in request.headers.get("content-type", ""):
            filas = [{campo.tag: campo.text for campo in nodo} for nodo in ET.fromstring(cuerpo)]
            productos = LOTE.validate_python(filas)
        else:
            productos = LOTE.validate_json(cuerpo)
    except ET.ParseError as e:
        raise HTTPException(422, f"XML mal formado: {e}")
    except ValidationError as e:
        raise HTTPException(422, e.errors(include_url=False, include_context=False))

    with conn.transaction():  # BEGIN … COMMIT; ante cualquier error, ROLLBACK de todo el lote
        insertados = [conn.execute(INSERTAR, p.model_dump()).fetchone() for p in productos]
    return {"insertados": len(insertados), "productos": insertados}


# Reporte -------------------------------------------------------------------------

@app.get("/reportes/ventas-sucursal")
def ventas_por_sucursal(desde: date, hasta: date, id_sucursal: int | None = None, conn=Depends(conexion)):
    """Consulta C10 de sql/04_consultas.sql: ingreso, tickets, ticket promedio y peso de cada
    forma de pago por sucursal entre dos fechas (ambas incluidas)."""
    if desde > hasta:
        raise HTTPException(422, "desde debe ser anterior o igual a hasta")
    return conn.execute("""
        SELECT sucursal, forma_pago, tickets, ingreso,
               round(ingreso / tickets, 2) AS ticket_promedio,
               round(100 * ingreso / sum(ingreso) OVER (PARTITION BY sucursal), 1) AS peso_pct
        FROM (
            SELECT s.clave AS sucursal, v.forma_pago,
                   count(DISTINCT v.folio) AS tickets,
                   round(sum(d.cantidad * d.precio_unitario * (1 - d.descuento_pct / 100)), 2) AS ingreso
            FROM venta v
            JOIN sucursal s USING (id_sucursal)
            JOIN detalle_venta d USING (id_sucursal, folio)
            WHERE v.fecha_hora >= %(desde)s AND v.fecha_hora < %(hasta)s::date + 1
              AND (%(suc)s::smallint IS NULL OR v.id_sucursal = %(suc)s)
            GROUP BY s.clave, v.forma_pago
        ) t
        ORDER BY sucursal, ingreso DESC""", {"desde": desde, "hasta": hasta, "suc": id_sucursal}).fetchall()
