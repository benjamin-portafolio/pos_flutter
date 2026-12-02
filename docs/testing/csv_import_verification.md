# Verificación de importación CSV

Actualización: 2026-12-02. Las secciones de oferta/eliminación
conservan evidencia histórica; el formato público vigente es el
[simplificado de 16 columnas](csv_simplificado_verificacion.md).

## Generación CSV — 2026-12-02

Validación del cambio `GENERAR` → `si` y generación al actualizar: `dart analyze`
sin problemas; 90 pruebas aprobadas en `articulo_import_barcode_generation_test.dart`
y `bulk_import_screen_test.dart`. Incluye los seis formatos con IDs, variantes con
y sin código previo, reemplazo sin otros cambios y procedencia generated en ambos
modos. La suite global Windows se interrumpió tras 1.755 pruebas aprobadas y 75
fallidas fuera de estos archivos, con rutas de fixtures ausentes, acceso a archivos,
apertura de SQLite y tiempos de espera; no se declara regresión global verde.

`codigo_barras=si` permite altas y actualizaciones con códigos generados en los siete contratos
exactos admitidos (10, 12, oferta legada, oferta/eliminación, variantes, reposición
v2 y simplificado). Se conservan separadores coma/punto y coma, códigos numéricos,
vacíos, límite 500 filas y lotes de 50 productos. No hay nuevos encabezados,
migraciones ni modificaciones NestJS. Contrato detallado:
[generación](../architecture/barcode_generation.md#generación-con-si-en-la-carga-masiva-csv).

Ejemplo en el formato público:

```csv
product_id,variant_id,categoria,nombre_articulo,tipo_venta,unidad_venta,nombre_variante,precio_venta,precio_oferta,precio_coste,seguimiento_existencias,existencias,existencias_objetivo,codigo_barras,proveedor_actual,eliminar_variante
,,,Camiseta,unidad,,Chica,25,,,no,,,si,,
,,,Camiseta,unidad,,Grande,30,,,no,,,si,,
```

La revisión anuncia dos variantes por generar sin consumir códigos. Solo confirmar
inicia generación secuencial antes de la transacción; se guarda con los comandos
y eventos existentes y origen generated acreditado. Cancelar antes de confirmar
no escribe; fallar después de consumir no devuelve números. Las eliminaciones con si se rechazan por línea. No genera para filas excluidas.
La falla de generación conserva el avance ya guardado y detiene los lotes restantes;
no relaja reintentos inciertos ni consume un bloque como fallback. Exportar devuelve
los códigos definitivos.

Cobertura nueva: `test/application/import/articulo_import_barcode_generation_test.dart`
(ampliada a actualizaciones con y sin código previo), incluidos dos recorridos de pantalla con el generador real, más
revisión/cancelación/doble confirmación y estado detenido en
`bulk_import_screen_test.dart`. Ensaya generación y procedencia reales con SQLite
independiente, archivo de consumo temporal, comandos/eventos/proyecciones reales
y gateway/conectividad simulados. Incluye ambos modos, siete formatos/dos
separadores, múltiples variantes, archivos mixtos, exclusión, ediciones/retiros,
500/501 filas, exportación y reimportación, rollback completo sin devolver emisiones,
fallo de emisión después de un lote completo, offline sin bloque/con bloque y
respuesta incierta con reintento del mismo UUID. En standalone acredita cero
consultas/suscripciones de conectividad, cero HTTP, not_required, refs declaradas
y ninguna fila event_refs.

Comandos de verificación desde pos_flutter:

```sh
dart analyze
flutter test test/application/import test/data/local/import test/data/local/export test/presentation/pages/gestion_inventario/carga_masiva test/application/barcodes test/presentation/pages/gestion_inventario/inventory_management_screen_test.dart --reporter expanded
flutter test --reporter expanded
```

Regresión del alcance: **349 pruebas aprobadas**, sin fallos ni omisiones.
`dart analyze`: sin incidencias. La ejecución global completa terminó en 4:21 con
**3802 aprobadas, 41 omitidas y 1 fallo**; no se declara suite verde. El fallo es
`physical_barcode_assignment_test.dart:756`, «segundo plano conserva asignación y
exige reanudar antes de agregar»: espera una partida y obtiene dos. Coincide con
el caso [documentado previamente](barcode_generation.md#suite-completa-flutter);
no se modificó ni omitió. Las omisiones no acreditan las integraciones que requieren
su entorno propio.

Evidencia conservada: [resultados y dependencias](evidence/csv_barcode_generation/resultados.json),
[análisis](evidence/csv_barcode_generation/dart-analyze.log),
[regresión comprimida](evidence/csv_barcode_generation/regression.log.gz) y
[suite global comprimida](evidence/csv_barcode_generation/flutter-test.log.gz).

Dependencias verificadas: Flutter HEAD `2f8c9c4` conserva el generador y su registro
de emisión; NestJS HEAD `0e9440a` declara `POST /sync/barcodes/reserve` y la migración
anterior. SELECT sobre la base conectada `pos_nest` ya acredita
`CreateBarcodeAllocation1796083200000`, las cuatro tablas técnicas, columna
`product_variants.barcode_source` (text nullable) y asignador sin congelar. Esto
actualiza la observación anterior de migración pendiente. No se ejecutaron
migraciones, reservas ni escrituras en esa base. El ER conserva la captura histórica
de la implementación anterior: esta ampliación no cambia estructuras.

Para operar online se requiere desplegar el endpoint anterior contra la base
migrada y conservar `POS_BARCODE_FENCE_FILE` persistente/escribible/exclusivo. Su
ubicación en el servidor activo y un roundtrip real de reserva no se acreditan con
estas pruebas; no se llamó al endpoint operativo para consumir códigos de ensayo.
Server_sync offline necesita un bloque anterior acreditado; standalone no depende
del servidor. No se acreditan impresión ni hardware físico.

## Histórico: oferta y eliminación

```csv
product_id,variant_id,categoria,nombre_articulo,tipo_venta,unidad_venta,nombre_variante,precio_venta,precio_coste,seguimiento_existencias,existencias,codigo_barras,precio_oferta,eliminar_producto
,,,Producto nuevo,unidad,,,25,,no,0,,20,
P_EXISTENTE,V_EXISTENTE,,Producto existente,unidad,,,25,,no,0,,,
P_ELIMINAR,,,,,,,,,,,,,si
```

Los IDs del ejemplo deben sustituirse por IDs reales exportados. La segunda fila
de datos retira oferta, categoría y barcode, y deja costo desconocido; se revisan
las diferencias antes de confirmar. La tercera elimina el producto completo por
ID, sin exigir datos comerciales. `catalogo_columnas.csv` se genera desde
`ArticuloCatalogCsv.notasColumnas()` y documenta las 14 columnas nuevas.

Se mantienen los contratos anteriores exactos de 10, 12 y 14 columnas con
`accion_oferta`. Sin columnas de oferta se conserva; con acción se mantienen las
reglas originales. El nuevo vacío retira. No se aceptan encabezados ambiguos.

Pruebas nuevas en `articulo_import_identity_test.dart` y
`articulo_import_deletion_test.dart`: igualdad/cambio/retirada de oferta,
ausencia de columna, acciones legadas, altas, validación de importes, IDs,
pertenencia, eliminación de múltiples variantes, campos vacíos, contradicciones,
base obsoleta, producto inactivo, rollback y exportación/importación intacta.
Los ensayos usan SQLite aislado en standalone y server_sync; comprueban
`not_required` sin event_refs y `pending` con referencias, respectivamente.

## Verificación de esta actualización (2026-11-10)

- `dart analyze`: **No issues found!** en la revisión final.
- Suite enfocada final: **237 aprobadas**, sin fallos:

  ```sh
  flutter test test/data/local/import test/data/local/export/drift_articulo_catalog_export_service_test.dart test/application/import test/application/commands/articulos/offer_catalog_test.dart test/presentation/pages/gestion_inventario/carga_masiva test/architecture/import_boundaries_test.dart --reporter expanded
  ```

  Incluye 15 pruebas de integración de eliminación: ambos modos, producto con
  dos variantes, fila comercial vacía, evento/referencias/estado de entrega,
  base obsoleta, producto inactivo, rollback después de proyección, rollback
  del lote mixto y rechazo de historial standalone en server_sync. Los tests
  de parser cubren la oferta nueva y los formatos legados; revisión visual por
  widget muestra el producto completo y ambas variantes.
- `flutter test --reporter expanded`: ejecución global finalizada en 4:48,
  **3343 aprobadas, 36 omitidas y 5 fallidas**. Cuatro fallos corresponden a
  `offer_catalog_test.dart` (expectativas anteriores de exportación/acción,
  en ambos modos). Se ajustaron durante esa ejecución: la prueba del formato
  actual usa oferta sin acción y la de acciones construye explícitamente el
  encabezado legado. Las cuatro pasan en la suite enfocada final de 237.
  La ejecución global no se repitió tras ese ajuste.
- El quinto fallo global es `product_supplier_ui_flow_test.dart`, caso
  «seleccionar, guardar, reabrir, cambiar precio y retirar último desde UI»:
  `pumpAndSettle timed out` en el helper `click`, llamado desde la línea 272.
  Ese flujo no se modificó; no se declara verde la suite global ni se atribuye
  el timeout a una causa no investigada.
- `git diff --check`: sin errores. Sin cambios de tablas para esta tarea,
  no se necesita regenerar Drift. Se conservan los cambios locales previos del
  proyecto, incluidos los de recuperación y sus fixtures.

## Archivos de esta actualización

Producción:

- `lib/application/import/articulo_csv_contract.dart`: cuatro encabezados explícitos.
- `lib/application/import/articulo_import_eliminacion.dart`: producto completo y líneas revisadas.
- `lib/application/import/articulo_catalog_import_service.dart`: clasificación/conteos de eliminaciones.
- `lib/application/import/articulo_import_batch_service.dart`: ejecución y reporte por lote.
- `lib/application/import/articulo_import_progreso.dart`: conteo de eliminados.
- `lib/application/commands/articulos/producto_command_service.dart`: eliminaciones en la transacción existente del lote.
- `lib/application/commands/articulos/producto_import_lote_result.dart`: resultado de eliminaciones.
- `lib/data/local/import/articulo_import_csv.dart`: oferta nueva, identidad, agrupación y contradicciones.
- `lib/data/local/export/articulo_catalog_csv.dart`: catálogo, plantilla y notas de columnas.
- `lib/presentation/pages/gestion_inventario/carga_masiva/bulk_import_review.dart`: instrucciones y productos completos a eliminar.
- `lib/presentation/pages/gestion_inventario/carga_masiva/bulk_import_screen.dart`: integración de confirmación y aplicación.
- `lib/presentation/pages/gestion_inventario/carga_masiva/bulk_import_progress.dart`: progreso de eliminaciones.

Pruebas:

- `test/data/local/import/articulo_import_identity_test.dart`.
- `test/data/local/export/drift_articulo_catalog_export_service_test.dart`.
- `test/application/import/articulo_import_deletion_test.dart` (nuevo).
- `test/application/commands/articulos/offer_catalog_test.dart`.
- `test/presentation/pages/gestion_inventario/carga_masiva/bulk_import_review_test.dart` (nuevo).
- `test/presentation/pages/gestion_inventario/carga_masiva/bulk_import_screen_test.dart`.
- `test/presentation/pages/gestion_inventario/carga_masiva/bulk_import_persistence_test.dart` (conservando modificaciones locales previas).
- `test/presentation/pages/gestion_inventario/inventory_management_screen_test.dart` (firma del doble de pruebas).

Documentación: este archivo y `docs/offer_pricing_catalog.md`.
No se modifican backend, protocolo remoto ni tablas Drift para este cambio.

La evidencia anterior se conserva abajo como registro de la revisión del parser
(2026-10-21); no describe por sí sola el resultado de la suite actual.

## Comportamiento

- Detecta coma o punto y coma comparando los encabezados del contrato de 10/12
  columnas y hasta 20 registros de datos. El encabezado tiene prioridad.
- Revisa la sintaxis y el número de columnas de **todos** los registros antes de
  consultar el catálogo. Un error estructural rechaza el archivo entero, incluso
  cuando la interfaz permite importar solo productos con datos de negocio válidos.
- Usa un parser de estados sobre el texto completo, sin dividir por líneas ni
  reemplazar delimitadores. Respeta comillas, comillas escapadas, campos vacíos y
  saltos de línea citados. Rechaza comillas incompletas o mal colocadas.
- Admite UTF-8 con/sin BOM y CRLF/LF. Mantiene los campos como texto, incluidos
  códigos de barras con ceros iniciales.
- En caso de empate en la detección, la pantalla ofrece coma o punto y coma y
  repite la validación completa. La elección se conserva al confirmar la carga.
  Elegir un delimitador nunca permite saltarse la validación del encabezado.
- Conserva las reglas numéricas existentes: precios y cantidades admiten coma
  decimal dentro de un campo. En CSV por comas debe estar entre comillas. Los
  formatos no admitidos, como `1.234,50`, siguen produciendo errores de negocio.
- No cambia comandos de guardado, lotes, eventos, sincronización, event_refs ni
  esquema Drift. La exportación continúa generando CSV por comas.

## Archivo de referencia

Se leyó `C:\Users\Benjamin\Downloads\Verdura.csv` como UTF-8 mediante Dart y se
procesó con el importador real, sin abrir una base de datos. Resultado:
**52 registros, 10 columnas en todos, 52 filas válidas y cero errores**.

El catálogo simulado contenía la categoría `verdura` y unidades `piece`/`kg`.
También se verificó que la ausencia de la categoría produce el error habitual.
Esto valida el archivo frente a ese catálogo simulado; en un catálogo real siguen
aplicándose las comprobaciones existentes de categorías, nombres e identidades.
Los programas temporales de comprobación se eliminaron.

## Pruebas

- `dart analyze`: **No issues found!**
- Suite enfocada: **174 pruebas aprobadas**:

  ```powershell
  flutter test test/data/local/import test/application/import test/presentation/pages/gestion_inventario/carga_masiva test/architecture/import_boundaries_test.dart --reporter expanded
  ```

  Incluye ambos delimitadores, 10/12 columnas, BOM, LF/CRLF, separadores y saltos
  citados, escapes, vacíos, ceros iniciales, errores numéricos, comillas inválidas,
  estructura inconsistente, selección de delimitador y rechazo sin lecturas ni
  escrituras SQLite. Los tests de lotes/persistencia cubren ambos modos y sus
  eventos/event_refs existentes.

- `flutter test --reporter expanded`: suite global ejecutada, **sin cierre verde**.
  Esa ejecución registró 2640 aprobadas, 24 omitidas y 76 fallidas. Dos fallos eran
  de las pruebas nuevas de interfaz por buscar un botón aún no construido por la
  lista desplazable: se corrigió el desplazamiento de las pruebas y ambas pasan
  en la suite enfocada final. No se repitió toda la suite global después.
  Los demás fallos observados incluyen fixtures externos con rutas de macOS
  inexistentes en Windows, borrado de bases temporales bloqueadas, impresión y
  pruebas de interfaz de Caja/proveedores. No se modificaron esos módulos.
- `git diff --check`: sin errores.
- Sin cambios de tablas: no se requiere regeneración Drift.

## Archivos modificados

Producción:

- `lib/data/local/import/csv_records_parser.dart`: nuevo parser CSV de texto.
- `lib/data/local/import/articulo_import_csv.dart`: detección y validación estructural completa.
- `lib/application/import/articulo_catalog_import_service.dart`: selección opcional y estado de ambigüedad.
- `lib/application/import/articulo_import_solicitud.dart`: propaga la ambigüedad antes de consultar el catálogo.
- `lib/application/import/articulo_import_preparation_service.dart`: propaga selección y reporte.
- `lib/presentation/pages/gestion_inventario/carga_masiva/bulk_import_screen.dart`: elección mínima del separador, revalidación y ayuda de UTF-8.

Pruebas:

- `test/data/local/import/csv_records_parser_test.dart` (nuevo).
- `test/data/local/import/articulo_import_csv_test.dart`.
- `test/data/local/import/articulo_import_identity_test.dart`.
- `test/data/local/import/drift_articulo_import_preparation_test.dart`.
- `test/presentation/pages/gestion_inventario/carga_masiva/bulk_import_screen_test.dart`.

Los tests anteriores que admitían importación parcial con columnas inconsistentes
se actualizaron al bloqueo estructural solicitado. Los errores de negocio
conservan su tratamiento anterior.

`pubspec.lock` ya tenía cambios al iniciar la tarea; no se agregaron dependencias.

## Evidencia local

Logs completos conservados fuera del repositorio en:

C:\Users\Benjamin\AppData\Local\Temp\pos_csv_verification_20261021_fm8fel45
