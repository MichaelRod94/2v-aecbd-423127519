"""Reproduce tres fenómenos de concurrencia con dos sesiones simultáneas (T1 y T2) en
READ COMMITTED, REPEATABLE READ y SERIALIZABLE, y escribe la línea de tiempo paso a paso
en evidencias/concurrencia_salida.md. Explicación en docs/concurrencia.md.

Uso, desde la raíz del repo:   .venv\\Scripts\\python.exe evidencias\\concurrencia.py
Base: la variable DATABASE_URL o la local. Al final de cada escenario deja los datos como estaban.
"""

import os
import pathlib
import threading
from datetime import datetime

import psycopg

DSN = os.environ.get("DATABASE_URL", "host=localhost port=5433 dbname=proyecto user=postgres")
NIVELES = ("READ COMMITTED", "REPEATABLE READ", "SERIALIZABLE")
SALIDA = pathlib.Path(__file__).with_name("concurrencia_salida.md")
SUC, PROD = 4, 5  # inventario de Naucalpan, producto 5 (no lo toca 07_transacciones.sql)
LEER = f"SELECT existencia FROM inventario WHERE id_sucursal = {SUC} AND id_producto = {PROD}"

md, resumen, paso = [], {}, 0
admin = psycopg.connect(DSN, autocommit=True)


def fila(columna, sql, resultado):
    global paso
    paso += 1
    t1, t2 = (f"`{sql}`", "") if columna == 1 else ("", f"`{sql}`")
    md.append(f"| {paso} | {datetime.now():%H:%M:%S.%f}"[:-3] + f" | {t1} | {t2} | {resultado} |")


def fallo(r):
    return str(r).startswith("ERROR")


class Sesion:
    def __init__(self, columna):
        self.columna = columna
        self.conn = psycopg.connect(DSN, autocommit=True)  # BEGIN y COMMIT explícitos

    def _ejecuta(self, sql):
        try:
            cur = self.conn.execute(sql)
            return cur.fetchone()[0] if cur.description else cur.statusmessage
        except psycopg.Error as e:
            return f"ERROR {e.sqlstate}: {e.diag.message_primary}"

    def __call__(self, sql):
        r = self._ejecuta(sql)
        fila(self.columna, sql, r)
        return r

    def lanza(self, sql):
        """Sentencia que se queda esperando un candado de la otra sesión: corre en otro hilo."""
        caja = {}
        self.hilo = threading.Thread(target=lambda: caja.update(r=self._ejecuta(sql)))
        self.hilo.start()
        self.hilo.join(1.0)
        fila(self.columna, sql, "…bloqueada, espera el candado de la otra sesión" if self.hilo.is_alive() else caja["r"])
        self.caja = caja

    def recoge(self):
        self.hilo.join()
        fila(self.columna, "(se libera el candado y continúa)", self.caja["r"])
        return self.caja["r"]


t1, t2 = Sesion(1), Sesion(2)


def escenario(titulo, historia, funcion):
    md.append(f"\n## {titulo}\n\n{historia}\n")
    for nivel in NIVELES:
        md.append(f"\n### {nivel}\n\n| # | Hora | T1 | T2 | Resultado |\n|---|---|---|---|---|")
        conclusion, corto = funcion(nivel)
        md.append(f"\n**Resultado:** {conclusion}\n")
        resumen[(titulo, nivel)] = corto


# 1. Lectura no repetible --------------------------------------------------------------

def no_repetible(nivel):
    original = admin.execute(LEER).fetchone()[0]
    t1(f"BEGIN ISOLATION LEVEL {nivel}")
    a = t1(LEER)
    t2(f"UPDATE inventario SET existencia = existencia - 1 WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
    b = t1(LEER)
    t1("COMMIT")
    admin.execute(f"UPDATE inventario SET existencia = {original} WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
    if a != b:
        return f"T1 leyó {a} y luego {b} dentro de la misma transacción: **lectura no repetible**.", "ocurre"
    return f"T1 leyó {a} las dos veces: ve la foto del inicio de su transacción. No ocurre.", "no ocurre"


# 2. Actualización perdida -------------------------------------------------------------

def perdida(nivel):
    original = admin.execute(LEER).fetchone()[0]
    t1(f"BEGIN ISOLATION LEVEL {nivel}")
    t2(f"BEGIN ISOLATION LEVEL {nivel}")
    a = t1(LEER)
    b = t2(LEER)
    t1(f"UPDATE inventario SET existencia = {a - 1} WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
    t2.lanza(f"UPDATE inventario SET existencia = {b - 2} WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
    t1("COMMIT")
    r = t2.recoge()
    t2("COMMIT")  # si su UPDATE falló, la transacción está abortada y COMMIT responde ROLLBACK
    if fallo(r):  # la aplicación reintenta: vuelve a leer y ya ve la venta de T1
        t2(f"BEGIN ISOLATION LEVEL {nivel}")
        c = t2(LEER)
        t2(f"UPDATE inventario SET existencia = {c - 2} WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
        t2("COMMIT")
    final = admin.execute(LEER).fetchone()[0]
    admin.execute(f"UPDATE inventario SET existencia = {original} WHERE id_sucursal = {SUC} AND id_producto = {PROD}")
    if final != original - 3:
        return (f"Se vendieron 1 + 2 piezas pero la existencia quedó en {final}, no en {original - 3}: "
                f"**la venta de T1 se perdió**.", "ocurre")
    return (f"El UPDATE de T2 falló con 40001 al confirmarse T1; T2 reintentó y la existencia "
            f"quedó en {final} = {original} − 3. No se pierde nada.", "error 40001 y reintento")


# 3. Anomalía de serialización (write skew) con el límite de crédito -------------------

taller, limite = admin.execute(
    "SELECT id_cliente, limite_credito FROM cliente WHERE tipo = 'TALLER' AND limite_credito >= 10000 "
    "ORDER BY id_cliente LIMIT 1").fetchone()
monto = round(limite * 6 / 10)
pieza = admin.execute(
    "SELECT min(i.id_producto) FROM inventario i JOIN inventario j USING (id_producto) "
    f"WHERE i.id_sucursal = 2 AND j.id_sucursal = 4 AND i.existencia > 0 AND j.existencia > 0 AND id_producto <> {PROD}"
).fetchone()[0]
vendedor = dict(admin.execute(
    "SELECT id_sucursal_base, min(id_empleado) FROM empleado WHERE puesto = 'VENDEDOR' GROUP BY 1").fetchall())
DISPONIBLE = (f"SELECT c.limite_credito - coalesce(sum(d.cantidad * d.precio_unitario), 0) "
              f"FROM cliente c LEFT JOIN venta v ON v.id_cliente = c.id_cliente AND v.forma_pago = 'CREDITO' "
              f"AND v.fecha_hora >= '2026-12-01' LEFT JOIN detalle_venta d USING (id_sucursal, folio) "
              f"WHERE c.id_cliente = {taller} GROUP BY c.limite_credito")


def vende_a_credito(sesion, sucursal):
    folio = sesion(f"INSERT INTO venta (id_sucursal, folio, fecha_hora, id_cliente, id_empleado, forma_pago) "
                   f"VALUES ({sucursal}, fn_siguiente_folio({sucursal}::smallint), '2026-12-12 10:00', "
                   f"{taller}, {vendedor[sucursal]}, 'CREDITO') RETURNING folio")
    if not fallo(folio):
        sesion(f"INSERT INTO detalle_venta (id_sucursal, folio, id_producto, cantidad, precio_unitario) "
               f"VALUES ({sucursal}, {folio}, {pieza}, 1, {monto})")


def credito(nivel):
    t1(f"BEGIN ISOLATION LEVEL {nivel}")
    t2(f"BEGIN ISOLATION LEVEL {nivel}")
    d1 = t1(DISPONIBLE)
    d2 = t2(DISPONIBLE)
    vende_a_credito(t1, 2)  # Tlalnepantla: {monto} <= disponible, autoriza
    vende_a_credito(t2, 4)  # Naucalpan: también ve el disponible completo y autoriza
    r1 = t1("COMMIT")
    r2 = t2("COMMIT")
    final = admin.execute(DISPONIBLE).fetchone()[0]
    admin.execute(f"DELETE FROM venta WHERE id_cliente = {taller} AND fecha_hora >= '2026-12-01'")
    admin.execute("UPDATE folio_sucursal f SET ultimo_folio = (SELECT max(folio) FROM venta v "
                  "WHERE v.id_sucursal = f.id_sucursal) WHERE id_sucursal IN (2, 4)")
    if final < 0:
        return (f"Cada sesión vio {d1} disponible y autorizó {monto}; las dos confirmaron y el disponible "
                f"quedó en {final}: **se rebasó el límite** aunque cada transacción, sola, era correcta.", "ocurre")
    return (f"T1 confirmó ({r1}); T2 no pudo ({r2}). El disponible quedó en {final}: SERIALIZABLE detectó "
            f"que el resultado no equivale a ninguna ejecución en serie.", "error 40001 en T2")


md.append(f"# Evidencia de concurrencia\n\nGenerada por `evidencias/concurrencia.py` el "
          f"{datetime.now():%Y-%m-%d %H:%M}, contra PostgreSQL {admin.info.server_version // 10000}. "
          f"T1 y T2 son dos conexiones distintas abiertas al mismo tiempo; la columna Hora muestra el orden real.")
escenario("1. Lectura no repetible",
          f"T1 es el gerente que revisa dos veces la existencia del producto {PROD} en Naucalpan; "
          f"entre una lectura y otra, T2 registra una venta de 1 pieza.", no_repetible)
escenario("2. Actualización perdida",
          f"Dos vendedores de Naucalpan venden el producto {PROD} al mismo tiempo. Cada uno lee la existencia, "
          f"resta en la aplicación (T1 vende 1, T2 vende 2) y escribe el valor calculado.", perdida)
escenario("3. Anomalía de serialización (write skew)",
          f"El taller {taller} tiene límite de crédito de {limite}. Regla: lo comprado a crédito en el mes no "
          f"puede rebasar el límite. Compra {monto} a crédito en Tlalnepantla (T1) y otros {monto} en "
          f"Naucalpan (T2) al mismo tiempo; cada sesión revisa el disponible antes de vender.", credito)

md.append("\n## Resumen\n\n| Fenómeno | " + " | ".join(NIVELES) + " |\n|---|---|---|---|")
for titulo in dict.fromkeys(t for t, _ in resumen):
    md.append(f"| {titulo} | " + " | ".join(resumen[(titulo, n)] for n in NIVELES) + " |")

SALIDA.write_text("\n".join(md) + "\n", encoding="utf-8")
print("\n".join(md))
