# Impresión de códigos generados

Implementación: 2026-12-01. Entrada: Inventario → Artículos → **Imprimir códigos de barras**.
El PDF para clientes y el CSV conservan sus accesos y formatos independientes.

## Lectura y selección

`BarcodePrintCatalog` es un puerto de aplicación. Su adaptador Drift lee, en una
transacción, todas las asignaciones actuales de artículos y variantes activos.
`BarcodePrintSelection` detecta duplicados en ese catálogo completo, incluidos
códigos manuales/escaneados, antes de filtrar por procedencia, categoría, fecha o
texto. Todos los propietarios de un código ambiguo se excluyen y la pantalla
identifica nombre, categoría, código e ID de los registros que requieren revisión.
No se decide la procedencia por prefijos: se exige `barcode_source=generated`,
emisión acreditada y `first_variant_id` correspondiente a la variante actual.
Las emisiones canceladas sin asignar y códigos reemplazados/retirados no aparecen;
no se borran emisiones ni claims, ni se devuelve numeración.

Filtros por intersección: Todas las fechas / Hoy / rango inclusivo, categorías y
búsqueda de artículo, variante o código. Dentro de categorías se usa unión; null
representa Sin categoría y todas las categorías es una opción distinta. Inicialmente
se seleccionan todos los resultados. Cada cambio de filtros restablece la selección
a todos sus resultados. Seleccionar/desmarcar todos y casillas individuales solo
afectan esa lectura. Antes de generar se revalida la selección contra el catálogo
actual y el día actual: cambios de asignación, baja, nombre, categoría, fecha o
ambigüedad obligan a revisar la selección; nunca se omiten filas silenciosamente.
Los conteos son de códigos/variantes, no de artículos.

`BarcodePrintFilter` y la selección admiten reloj inyectable. Los límites son dos
medianoches del calendario local construidas por separado y convertidas a UTC:
inicio inclusivo y día posterior al final exclusivo. No se suman 24 horas. El
rango se interpreta como días del calendario elegido en el dispositivo.

## Fecha de emisión

La autoridad es `barcode_local_issues.generated_at_ms` / `barcode_issues.generated_at_ms`:
milisegundos UTC seguros, nullable. La proyección `product_variants.barcode_generated_at_ms`
es una copia para transporte y recuperación, no una fecha de creación/edición.
Los command services la consultan en el registro de emisión y la incluyen en el
contrato tipado `ProductoCreadoVariante`; los handlers la conservan. Cambiar nombre,
precio, categoría o volver a imprimir no emite otro código ni cambia la fecha.

- Standalone: reloj local al consumir el contador y registrar la emisión.
- Server online: instante del single original, conservado en reserva, emisión y
  recibo externo. El servidor devuelve `generated_at_ms` numérico; los reintentos,
  respuestas demoradas y restauración del contador conservan ese mismo instante.
- Bloque offline: reservar/recibir un bloque no crea ni fecha sus emisiones. Cada
  consumo efectivo toma el reloj local UTC y transporta ese instante en el evento.
  El servidor acredita propiedad del bloque y rechaza cambiar la fecha ya conocida.
- Legados: ausente/null significa desconocida. No se deduce de producto, evento,
  reserva de bloque, migración o llegada. Todos los históricos conservan null si
  no existe evidencia explícita; aparecen solo en Todas las fechas. Recibos de
  servidores anteriores sin fecha siguen admitidos como desconocidos.

`SyncEvent.payload` sigue siendo `Map<String,Object?>`. El campo opcional
`barcode_generated_at_ms` se serializa solo cuando es conocido; se rechazan tipos,
rangos y origen incompatibles. Comparaciones de snapshots e identidad de eventos
incluyen el nuevo dato. Pull acredita emisiones con el valor recibido; nunca usa
la hora de llegada. Snapshot/restore físico conserva todo el registro. Paquetes
lógicos y bootstrap transportan la copia de variante y reconstruyen la emisión;
datasets antiguos sin campo se aceptan con null. La vinculación conserva la fecha
al copiar emisiones desde la baseline. No se amplía la recuperación de consumos
offline borrados sin sincronizar, ni las reglas de congelamiento/no reutilización.

## PDF y salida

`BarcodeCatalogPdf` implementa `BarcodePrintRenderer`, separado de la lectura y
la UI. Sigue geometría de `generar_catalogo_barras.py`: margen de 10 mm, separación
3 mm, barras de 11 mm, tarjetas completas, título Catálogo de caja, categorías
alfabéticas, nombres completos, Sin categoría al final y encabezados de continuación.
El pie muestra páginas y tamaño real (100 %); no hay precios. Papel inicial Carta,
2 columnas; A4 y 3/4 columnas están disponibles cuando todos los códigos caben.

Se mide el patrón Code 128 real de `barcode`, con zonas blancas de diez módulos
a cada lado; módulo entre 0.254 y 0.33 mm. No se estiran las barras por debajo del
mínimo para forzar columnas. Una incompatibilidad informa el código y pide menos
columnas. El código permanece textual, incluidos ceros iniciales y 32 dígitos.
Nombres imposibles de alojar completos producen error explícito, sin truncamiento.
La planificación determina páginas antes de dibujar y evita títulos huérfanos.

`BarcodePrintDocument` congela bytes, páginas y selección. Vista previa, Guardar PDF
e Imprimir usan esos mismos bytes y no repaginan al abrir el diálogo del sistema.
`SystemBarcodePrintOutput` usa `file_picker` para guardar y `printing` para rasterizar
y abrir la impresión nativa. `false` de impresión/guardado es cancelación normal.
Los botones se bloquean durante cada operación; hay errores recuperables de lectura,
generación, vista previa, guardado e impresión y estados vacíos.

No hay escritura de productos, eventos de impresión, nueva generación de códigos,
consumo de numeración ni servicios remotos para crear el PDF. No cambia push/pull,
refs ni delivery_status: standalone conserva not_required, sin event_refs ni red.

## Esquemas y plataformas

SQLite v14: migración aditiva y transaccional desde las huellas completas admitidas
v8–v13. Agrega dos columnas nullable, sin backfill temporal. La huella fresca v14
se acredita con DDL capturado en memoria; se admiten las variantes físicas de ALTER
y CREATE. Desconocidos conservan archivo y sidecars. Restore migra solo staging
validado y mantiene sustitución con diario. No se usó ninguna base del usuario.

PostgreSQL: `AddBarcodeGenerationDate1796169600000` agrega las fechas de emisión,
reserva single y copia de variante, todas nullable, sin valores de migración.
Registrada en AppModule; requiere aplicación explícita antes del backend actualizado.
No se aplicó al servidor conectado: SELECT de metadatos confirmó que falta el campo.
El ER distingue código SQLite, captura PostgreSQL instalada y migración pendiente.

Se reutilizan pdf/file_picker; se agregan printing y dependencia directa barcode
(ya era transitiva de pdf). macOS declara impresión y archivos elegidos con lectura/
escritura; iOS ya usa frameworks; Windows registra el plugin nativo. Android y macOS
compilan. iOS y Windows requieren builds/diálogos en sus entornos; no se declara
prueba física. Hay runner web, pero la app actual no compila para web por dart:ffi
(SQLite nativo); este trabajo no convierte la arquitectura a una base web.

Evidencia y límites: [verificación](../testing/barcode_printing.md).


## Corrección de fidelidad al generador de referencia (2026-12-01)

El render inicial usaba Helvetica y posiciones de cajas de texto de widgets;
ReportLab utiliza Vera/VeraBd y baselines explícitas. Se incluyen ahora esas
mismas fuentes como assets locales, con su licencia Bitstream, y se dibujan en
coordenadas físicas iguales al script. Se conservan altura de barras, módulo,
zonas blancas, mínimos de legibilidad y límites de columnas. Los nombres siguen
la composición del script: espacios normalizados y sin repetir una variante
cuyo nombre es igual al artículo.

El codificador se alinea con ReportLab para cadenas numéricas: conjunto B para
dígitos sin pareja, C para pares y solo B en el caso especial de tres dígitos.
La elección anterior podía usar A y producir un patrón visual distinto aunque
representara el mismo número. Se conserva íntegro el valor del código asignado.
La prueba de referencia incluye 67 casos de 1 a 32 dígitos y verifica cada ancho
de barra/espacio contra ReportLab. Las fuentes se cargan offline y su caché se
normaliza a Future ordinario para renders repetidos y errores recuperables.

Se generaron PDFs con el script original y con el POS para los mismos 40 códigos,
Carta y dos columnas. Sus 2284 barras coinciden en patrón y geometría en las tres
páginas, con diferencia numérica máxima de 0.00009 puntos de serialización PDF.
Se inspeccionaron las tres páginas del resultado corregido y la referencia.
La leyenda mantiene «códigos / variantes» para respetar el conteo solicitado.
No hubo cambios de esquema, backend, códigos emitidos ni reglas de generación.


Aplicación operativa autorizada (2026-12-01, México): la migración PostgreSQL de
fecha de emisión quedó instalada en la conexión pos_nest/public. Se verificaron
respaldo restaurable, conservación de 53 tablas/2017 variantes, columnas nullable,
fechas históricas desconocidas y huella/revisión 12. Los pendientes de migración
mencionados antes corresponden al estado previo. No se consumieron códigos para
probar. La API estaba detenida al terminar y requiere reiniciar el proceso Nest.
Evidencia detallada: pos-nest/docs/barcode_generation.md y manifiesto privado del
respaldo de esta operación. El ER vigente fue renovado contra lo instalado.


## Códigos cortos (2026-12-02)

La generación actual usa 12 dígitos con servidor y 18 en modo independiente;
ambos formatos caben en cuatro columnas Carta/A4 con los mínimos de módulo y
zonas blancas existentes. La impresión conserva el identificador íntegro y la
geometría del script. No se reduce el grosor mínimo para alojar códigos largos.
La muestra `output/pdf/codigos_cortos_cuatro_columnas.pdf` contiene 41 códigos
ficticios en dos páginas, incluidas ambas longitudes. No se modificaron códigos
asignados: si una selección incluye códigos anteriores de 32 dígitos, seguirá
siendo necesario usar dos columnas. Detalle de transición: [generación](barcode_generation.md).
