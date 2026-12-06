# CSV simplificado de productos

La plantilla descargable y el catálogo exportado comparten el formato público
simplificado. Se identifica por el encabezado exacto, sin `version_csv` visible.
No cambia el esquema SQLite/PostgreSQL ni los contratos de eventos.

```csv
product_id,variant_id,categoria,nombre_articulo,tipo_venta,unidad_venta,nombre_variante,precio_venta,precio_oferta,precio_coste,seguimiento_existencias,existencias,existencias_objetivo,codigo_barras,proveedor_actual,eliminar_variante
```

- Ambos IDs vacíos crean productos. Ambos IDs exportados identifican ediciones;
  los nombres y barcodes no sustituyen la identidad del producto/variante.
- `codigo_barras=si` solicita un código por variante nueva o existente al confirmar;
  admite espacios exteriores y cualquier combinación de mayúsculas/minúsculas.
  No se admite al retirar variantes. Revisar/cancelar antes de confirmar no
  consume. Se muestran las variantes válidas por generar; una falla de generación
  detiene la carga antes de guardar ese lote. Los consumidos no se reutilizan.
  Ver [contrato y verificación CSV](csv_import_verification.md).
- `precio_oferta` vacío retira la oferta; debe ser positivo y <= precio de venta.
- `existencias` inicializa inventario en altas. En el formato simplificado,
  al actualizar con seguimiento activo indica el saldo físico final deseado;
  vacío conserva y cero vacía el saldo. Sobre recursos existentes registra
  `manual_adjustment` por la diferencia, sin reescribir movimientos anteriores.
  Se captura identidad, unidad, cantidad y evento del saldo durante la revisión;
  si una venta o movimiento cambia esa base, rechaza el lote y exige revisar.
  Activar seguimiento permite indicar existencias sobre el recurso recuperado
  o inicializar el nuevo. Sin seguimiento no modifica saldos. Los CSV históricos
  conservan su interpretación informativa en actualizaciones.
- `existencias_objetivo` usa la misma unidad de inventario que `existencias`,
  aunque la unidad de venta sea distinta. En kg, `1.5` representa 1.5 kg y se
  convierte internamente a 1500 átomos. Cero es válido; vacío conserva y
  `RETIRAR` elimina el objetivo. No mueve inventario ni sustituye el mínimo.
- `proveedor_actual` vacío conserva; un nombre identifica un proveedor existente
  y lo establece como actual; `RETIRAR` elimina la asignación.
  `precio_coste` se guarda como coste estándar y como cotización de ese proveedor,
  creando la relación si falta. Si el coste está vacío usa su cotización existente;
  si tampoco hay cotización, exige un coste. Cambiar proveedor con el mismo coste
  también actualiza su cotización. Otros proveedores y sus precios se conservan.
  No crea proveedores. Nombres se comparan con NFKC,
  trim y minúsculas. El mismo nombre del actual conserva su ID incluso ante
  homónimos; cualquier otra coincidencia múltiple se rechaza. Para sustituirlo
  por un homónimo, distinguir primero los nombres o usar la app/formato antiguo.
- Un proveedor cuyo nombre literal es `RETIRAR` se exporta como `=RETIRAR`;
  nombres que empiezan con `=` llevan otro `=`. El importador elimina solo ese
  primer carácter de escape al resolver el nombre.
- Configurar proveedor u objetivo requiere variante existente. El objetivo
  requiere unidad de inventario disponible y se revalida al aplicar, incluida
  concurrencia posterior a la revisión. Una configuración dormida sin unidad se
  exporta con objetivo vacío y se conserva al editar otros datos.
- `categoria` permite asignar una categoría existente por nombre; vacío la retira.
- `seguimiento_existencias=si/no` activa/desactiva seguimiento en variantes
  existentes. Activar recupera el recurso recordado con su unidad y saldo;
  si nunca tuvo uno crea un recurso en piezas o en la
  unidad de venta medida. El objetivo puede establecerse en la misma operación.
  Desactivar conserva recurso, saldo y objetivo dormido. Una historia ambigua
  requiere selección explícita desde el editor; el CSV no adivina identidades.
  Si se indica `existencias`, aplica la cantidad en la misma transacción.
- `eliminar_variante=si` retira la variante; al retirar todas las activas elimina
  el producto completo mediante el evento de eliminación existente. Ignora los
  datos comerciales/proveedor/objetivo de esas filas y conserva inventario e
  historial. La revisión identifica la eliminación del producto completo.
  Omitir filas no elimina nada.
- Se mantienen BOM UTF-8, separadores coma/punto y coma, comillas CSV, límite de
  500 filas, revisión previa, exclusión de productos con errores y lote atómico.

## Compatibilidad y pruebas

Se conservan los formatos de 10, 12, 14 y 16 columnas históricos y el v2 de 22
columnas. Las 16 columnas históricas y las 16 simplificadas se distinguen por
sus nombres/orden completos. Las pruebas de eliminación histórica y reposición
v2 usan una fixture explícita en `test/support/catalogo_csv_v2_fixture.dart`.

`test/application/import/articulo_csv_simplificado_test.dart` cubre ambos modos:
altas desde plantilla real, precios, proveedor por nombre, duplicados, escapes,
conversión kg con venta en g, conservar/retirar/cero, saldo/mínimo/cotizaciones,
configuración dormida, retiro de variante, encabezados inválidos y unidad
modificada entre revisión y aplicación. Verifica `not_required` sin event_refs
en standalone y eventos pendientes con referencias en server_sync.

La ampliación del 2026-12-04 cubre activación y recuperación sin duplicar recursos
ni movimientos, objetivo en la misma operación, asociación y selección de proveedor,
coste compartido incluso si no cambia el coste estándar, categoría, eliminación
de la última variante y rollback atómico de recursos/producto/proveedores.
También cubre saldo final, cero, vacío, ajuste negativo, movimientos concurrentes
y rollback del ajuste si falla el cambio comercial.

La regresión también abarca importación/exportación previas, precios de oferta,
actualización CSV en disco, eliminaciones legadas, lotes y reposición v2.

## Resultado de verificación — 2026-12-04

- `dart analyze`: sin incidencias.
- CSV simplificado y pantalla de revisión (pruebas de widgets): 48 pruebas aprobadas,
  incluidos seguimiento, saldo final, cero/vacío, objetivo, categoría, proveedor,
  coste compartido, última variante, concurrencia y rollback en ambos modos.
- Regresión de preparación por conjuntos, notas de exportación, actualización
  en disco y pantalla persistente: 100 pruebas aprobadas. Las lecturas adicionales
  de memoria/saldo se limitan al simplificado; los formatos anteriores conservan
  sus lecturas y semántica de existencias.
- Sin cambios de esquema, dependencias ni contratos de eventos. Las pruebas usan
  bases aisladas y no aplican el archivo del proveedor a la base del usuario.
- Suite completa Windows (`flutter test --concurrency=2 --reporter expanded`):
  3882 aprobadas, 39 omitidas y 82 fallidas. Incluye fixtures ausentes con rutas
  macOS o `/tmp`, procesos auxiliares que no arrancan en Windows, bloqueo de
  temporales, diferencias de rutas y el fallo de segundo plano de asignación HID
  ya documentado. No se declara la suite general verde.
- La suite completa detectó además que las instrucciones ampliadas alejaban los
  botones del área inicial. Se abrevió la introducción, conservando las reglas
  completas debajo y en la confirmación. Verificación posterior: 66 pruebas de
  carga masiva e inventario aprobadas y `dart analyze` sin incidencias. No se
  repitió la suite completa después de esa corrección de texto y disposición.

## Resultado de verificación — 2026-11-20

- `dart analyze`: sin incidencias.
- Regresión enfocada de importación/exportación, lotes, actualización en disco,
  oferta y reposición: 273 pruebas aprobadas, sin omisiones.
- Interfaz de carga masiva: 41 pruebas aprobadas, incluidas revisión del proveedor
  por nombre y accesibilidad por desplazamiento de las instrucciones.
- Las 22 pruebas del formato simplificado en ambos modos están incluidas en las
  273 anteriores; no se suman de nuevo. Total único del alcance: 314 aprobadas.
- La prueba ajena `physical_barcode_assignment_test.dart`, «segundo plano conserva
  asignación y exige reanudar antes de agregar», falla esperando una partida y
  recibiendo dos. Se reprodujo igual en el árbol modificado y en una copia aislada
  del commit anterior `d8c2c83347b8f6657b0bb26d2b6b76beb709998f` obtenida con
  `git archive`, usando el mismo SDK y dependencias. No se cambió ese flujo.
- Suite general final (`flutter test --reporter expanded`): 3532 aprobadas,
  41 omitidas por requerir entornos de integración HTTP/PostgreSQL aislados y
  1 fallo previo de Caja, el reproducido arriba. No quedaron fallos nuevos del
  alcance CSV. No se acredita ejecución de las 41 integraciones omitidas.
