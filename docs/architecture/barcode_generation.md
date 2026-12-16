# Generación de códigos de variantes

Implementación de generación del 1 de diciembre de 2026. La impresión se añadió
en [un flujo independiente](barcode_printing.md), con trazabilidad de emisión v14.

## Interfaz y procedencia

El editor compartido ofrece GENERAR junto a ESCANEAR. Generar requiere campo vacío;
reemplazar exige confirmación independiente. Una operación en curso bloquea doble
pulsación; los errores conservan los demás datos. Generar consume inmediatamente,
incluso antes de existir la variante. Cancelar no devuelve el número. Guardar usa
ProductoCommandService → producto_creado/producto_actualizado → proyección, sin
escrituras Drift desde UI.

barcode_source: generated, scanned, manual o unknown; null sin código. Los datos
y eventos anteriores sin origen se interpretan como unknown, nunca por prefijo.
Los eventos sin barcode pueden omitir el origen: equivale a null y conserva los
roundtrips legados. Un origen no null sin código se rechaza. Se compara junto al
código en snapshots y eventos.

El registro de emisión acredita generated. Escanear nuevamente el mismo generado
conserva su origen. Editar manualmente consulta la procedencia del nuevo valor;
una captura externa queda manual, asignación mediante lector queda scanned.
Leer en Caja un código ya asignado no escribe su origen. CSV numérico nuevo usa
manual; si en altas y actualizaciones resuelve una emisión generated. Editar/importar el mismo
código conserva su origen y reconoce emisiones registradas.
Pull y recuperación transportan ambos datos y acreditan las emisiones oficiales.
Un escritor antiguo no puede degradar silenciosamente un generado a unknown.

## Generación con si en la carga masiva CSV

`codigo_barras` admite `si` en altas y actualizaciones, normalizado con NFKC, espacios
exteriores y mayúsculas/minúsculas, en todos los formatos CSV admitidos. No cambia
encabezados ni el significado de códigos numéricos y vacíos. En actualizaciones,
reemplaza el código existente, incluso si no hay otros cambios. La eliminación
de producto y el retiro de variante rechazan la intención por línea;
se conserva la exclusión de toda la actualización si una fila es inválida.

El parser representa la intención con `generarCodigoBarras` y deja `codigoBarras`
null; la palabra nunca llega al dominio ni a eventos/proyecciones. La revisión y
el diálogo muestran cuántas variantes válidas recibirán código. Leer, releer y
cancelar antes de confirmar no consumen ni reservan. No genera para filas excluidas.

Después de confirmar, `ArticuloImportBatchService` llama secuencialmente al mismo
`BarcodeGenerationService` antes de iniciar la transacción de cada lote. Las
llamadas no se paralelizan porque el generador comparte su operación en curso.
Una asociación en memoria conserva código/variante durante esa ejecución; la UI
bloquea doble confirmación y no regenera al reconstruirse. El command service
acredita `barcode_source=generated` con el registro de emisión existente.

Se conservan máximo 500 filas, agrupación y lotes de 50 productos. Una falla de
guardado revierte todo el lote y permite los siguientes; el consumo anterior,
fuera de esa transacción, no se devuelve. Una falla de generación impide guardar
el lote completo, incluidas filas manuales, y detiene los restantes. El reporte
conserva lotes completados, lote fallido, motivo y productos sin procesar; la UI
muestra «Carga detenida». Una nueva carga es otra ejecución y puede consumir otros
códigos. Las reservas individuales inciertas mantienen su request id y su protección
actual: no hay reserva alternativa ni fallback offline.

Standalone retorna por generación SQLite sin conectividad ni HTTP; server_sync
usa singles online y bloques acreditados offline con sus errores existentes.
Guardar conserva comandos, eventos, refs declaradas/validadas en ambos modos,
not_required/cero event_refs en standalone y referencias persistidas en server_sync.
Exportar lee el catálogo guardado: contiene números definitivos, nunca la palabra `si`.
No hay cambios de esquema, impresión, nuevo endpoint ni asignador adicional.

Verificación y estado operativo: [CSV](../testing/csv_import_verification.md).

## Formato y asignación

Son datos numéricos internos para Code 128, no GTIN comerciales de GS1. Siempre
TEXT, 32 dígitos con ceros conservados:

- Servidor: 2900000000000000 + contador de 16 posiciones.
- Standalone: 2901 + namespace aleatorio local de 12 posiciones + contador de 16.

Cada contador admite 1..9 999 999 999 999 999. El siguiente valor marca agotamiento;
no vuelve a cero. No se usa MAX(barcode)+1. Standalone no garantiza unicidad frente
a etiquetas históricas después de borrar toda la instalación, identidad y datos.

POST /sync/barcodes/reserve recibe installation_id, request_id UUID y kind
(single/block). Devuelve block_id, installation_id, range_start, range_end, kind y
barcode para single. Rangos en texto. El binding operativo valida la instalación;
el servidor sin baseline conserva su contrato LAN legado. Instalación es la
identidad persistida, nunca el identificador de hardware.

PostgreSQL comparte un único asignador entre singles y bloques exclusivos de 1000.
Advisory lock, exclusión GiST y transacciones protegen concurrencia. Se permiten
bloques sucesivos por instalación. Online genera un single sin consumir el bloque
local; repone al quedar 100 o menos durante una generación online. Offline avanza
contador y registra emisión en una transacción SQLite; sin bloques informa el error.
La disponibilidad ya observada y conectividad local evitan HTTP por pulsación sin
conexión conocida.

Cada intención remota se persiste antes del HTTP y conserva UUID al reintentar,
incluido reinicio. Una respuesta incierta individual no provoca otra asignación ni
fallback offline. Se aplica espera de 30 segundos tras fallo, liberable por cambio
de conectividad. La reposición incierta queda pendiente y no autoriza ese bloque.

Standalone retorna exclusivamente por SQLite antes de consultar conectividad o
red. No inicia health, preflight, push, pull ni WebSocket. Los comandos declaran y
validan LocalEventRef; no se persisten event_refs y los eventos usan not_required.
La migración no cambia estados de entrega ni promueve historia standalone a sync.

## Unicidad y legado

No hay un índice único retroactivo sobre barcode. La migración conserva duplicados,
asigna unknown y registra propietarios históricos de variantes, incluidas inactivas
y códigos reemplazados en before/after de eventos. Pueden conservar su código al
editar otros datos. Una nueva variante no puede tomar un código de otra variante
activa. Desde SQLite v20 y AllowInactiveBarcodeReassignment1797379200000, un código
que todavía figura en una variante inactiva puede reasignarse si no existe otro
propietario activo (considerando también la actividad del producto). Se conservan
las asociaciones históricas y los eventos; no se reactiva el origen. Una reserva
histórica sin variante que conserve el código no se libera automáticamente.

Esto incluye códigos generados: se conservan la fecha de emisión, la procedencia y
first_variant_id como primer propietario, y se acredita el nuevo propietario en
claims. El bloqueo transaccional PostgreSQL permite un único nuevo ganador. La
API publica barcode_reassignment_v1 solo con la migración instalada; Flutter
comprueba la capacidad almacenada por endpoint antes de capturar la reasignación
en server_sync. Standalone no consulta capacidades ni red. Ver
[pruebas de reasignación](../testing/inactive_barcode_reassignment.md).
La primera asignación de una emisión no se libera al retirarla. Los prefijos
internos 2900/2901 de 32 dígitos están protegidos frente a captura manual/importación,
pero no acreditan generated. La base de edición del producto evita sobrescrituras
silenciosas entre tablets.

Consulta PostgreSQL de solo lectura del 2026-12-01: 105 códigos duplicados y 221
variantes afectadas. No se eliminaron ni reasignaron. Normalizarlos requiere una
decisión de negocio separada; la transición no depende de esa limpieza.

## Respaldos y recuperación

Flutter mantiene barcode-consumption.json en Application Support, fuera del backup
SQLite. Se escribe y vacía a disco ANTES del consumo. Un fallo puede desperdiciar
números; no los vuelve disponibles. Restaurar una base antigua toma el mayor
contador del registro externo y SQLite. Una base copiada sin ese registro no puede
gastar bloques ni reproducir solicitudes previas. Standalone crea otro namespace.

NestJS usa POS_BARCODE_FENCE_FILE; por defecto runtime/barcode-allocation-fence.json
relativo al directorio de trabajo. Debe ser persistente, escribible por la cuenta
del servicio y exclusivo de ese asignador. Se conserva fuera del restore PostgreSQL.
Registra allocator_id, máximo y reservas/respuestas, sin credenciales. Se escribe
antes del commit; al arrancar/reservar reconstruye reservas perdidas por rollback
de PostgreSQL sin retroceder el máximo. Si falta con numeración usada, o pertenece
a otro asignador, falla conservando datos. Conservar este archivo al actualizar o
reubicar el servicio. No se admite clonar el estado completo, credenciales y archivos
externos a dos equipos: offline no hay una autoridad que distinga esas copias.

Reinstalar borrando base e identidad crea otra instalación. El servidor conserva
sus antiguos bloques y nunca los reasigna. Se recuperan los códigos sincronizados
junto a sus variantes. Los consumidos offline borrados sin sincronizar pierden su
asociación; conservar la reserva evita reutilizarlos, pero no recupera esa asociación.

Una recuperación lógica desde una tablet no acredita todas las reservas de otras
tablets ni del servidor. Materializa código/origen y emisiones oficiales, conserva
reservas existentes y deja frozen el asignador para nuevas reservas. Requiere
restaurar/verificar el registro global completo; no reconstruye un contador desde
las variantes ni ofrece ignorar la protección. Restore físico PostgreSQL conserva
rangos y reintentos mediante su registro externo.

Bootstrap SQLite y publicación lógica PostgreSQL reconstruyen también la ocupación
de códigos retirados a partir de eventos anteriores y posteriores, sin reescribir
los eventos. Restaurar únicamente las variantes actuales no libera esos códigos.

## Migraciones y verificaciones

SQLite v13 es aditiva desde huellas completas acreditadas v8–v12; conserva archivos
desconocidos y sidecars. Agrega origen, cinco tablas técnicas, backfill y triggers.
Las tablas de asignación no son proyecciones: no usan CommonFields ni refs propios.
PostgreSQL registra CreateBarcodeAllocation1796083200000 para aplicación explícita;
agrega columna, cuatro tablas, exclusión, constraints, trigger y nueva huella de
recuperación. down se rechaza para no borrar reservas. La implementación original
no migró la base operativa. En la revisión CSV del 2026-12-01, la conexión
`pos_nest` ya registra `CreateBarcodeAllocation1796083200000`, las cuatro tablas
técnicas y `product_variants.barcode_source text NULL`; allocator.frozen=false.
Esta tarea solo hizo consultas SELECT. Esa evidencia acredita la instalación en
la base conectada, no el despliegue del endpoint ni su archivo externo persistente.
La migración concede SELECT/INSERT/UPDATE sobre las tablas técnicas a los roles
que ya tienen esos tres permisos sobre variantes; no concede DELETE ni acceso
a PUBLIC. Configurar el archivo externo persistente antes de arrancar el servicio.

Pruebas específicas: online/offline/standalone, doble pulsación, cancelación,
reposición, agotamiento, concurrencia, respuestas perdidas, idempotencia, rollback,
contadores restaurados, clones de base sin registro externo, origen por comando,
escaneo, escritura, importación y legado, migración conservadora y colisiones.
PostgreSQL real se ensayó exclusivamente en un cluster desechable, puerto 55439.
El ER distingue SQLite definido/ensayado y PostgreSQL instalado con cambios pendientes.

La suite Flutter conserva una falla previa en physical_barcode_assignment_test.dart:
“segundo plano conserva asignación y exige reanudar antes de agregar”. Se reprodujo
también con HEAD f4a1692 en una copia temporal sin estos cambios. No se omitió ni
relajó. Los fakes y widgets no acreditan lectores/cámara físicos ni impresión.

La suite completa no está verde: la ejecución secuencial terminó con 3714 pruebas
aprobadas, 41 omitidas y 32 fallos reportados, tras un timeout y errores posteriores
del binding de Flutter en el archivo de asignación física. El primer caso que
agotó tiempo pasa aislado; no se ha demostrado que todos los fallos sean previos.
Resultados por alcance y comandos reproducibles: [verificación](../testing/barcode_generation.md).


## Ampliación para impresión (2026-12-01)

El contrato de variantes transporta `barcode_generated_at_ms` opcional (UTC ms);
las emisiones locales y remotas conservan la fecha efectiva. La reserva single
incluye `generated_at_ms`, estable ante reintentos y recuperada desde el recibo
externo. Los bloques no se fechan hasta consumir cada código. SQLite evoluciona a
v14; PostgreSQL agrega `AddBarcodeGenerationDate1796169600000`, pendiente de
aplicación en la conexión inspeccionada. Los párrafos v13 anteriores documentan
la entrega de generación original. Detalle, formato del PDF y compatibilidad:
[impresión](barcode_printing.md), [verificación](../testing/barcode_printing.md).


## Formatos cortos vigentes (revisión 2026-12-02)

Las nuevas solicitudes server_sync envían `format_version=2`: Code 128 interno de
12 dígitos (`2900` + contador de ocho dígitos), máximo 99 999 999, con bloques de
100 por dispositivo y reposición al quedar diez o menos. El contador global es el
mismo y nunca se reinicia; el máximo cuenta también números reservados, retirados
y consumidos. La ocupación manual/histórica se consulta antes de reservar.

Los recibos y clientes anteriores sin versión siguen siendo formato 1: 32 dígitos
y bloques de 1000. Una solicitud incierta conserva su versión y request_id hasta
resolverla; un reintento devuelve el recibo original aunque cambie la preferencia
de formato. Al confirmar un bloque corto, el dispositivo retira el remanente de
sus bloques largos y avanza también su registro externo; no vuelve a repartirlo.
Antes de esa confirmación, los bloques largos conservan su uso offline. Un servidor
antiguo puede responder con formato 1; la app lo conserva sin inventar un código
corto. Para obtener el formato nuevo deben actualizarse servidor y aplicación.

Standalone genera 18 dígitos: `29`, namespace aleatorio de doce dígitos y contador
de cuatro. Cada segmento admite 9999 emisiones; después crea otro namespace.
Conserva la entropía del namespace anterior y las protecciones de restore/clonado.
Las filas antiguas del asignador y todas las emisiones previas permanecen intactas.
Los prefijos reservados protegen la ocupación; nunca acreditan por sí solos el origen.

SQLite v15 agrega `format_version` a bloques locales y solicitudes, con default 1
para el historial, y amplía los triggers de ocupación. La migración acredita las
huellas físicas anteriores y conserva datos y fechas; se ensayó también rollback.
Es necesario cerrar y abrir completamente el POS para migrar, no solo hot reload.
No se abrió ni migró una base SQLite persistente del usuario durante los ensayos.

PostgreSQL registra `AddCompactBarcodes1796256000000`: versión de reserva, tamaño
según versión, límite compacto y protección de los nuevos espacios. Se instaló en
`pos_nest/public` el 1 de diciembre, hora de México, después de verificar un pg_dump
restaurado en instancia aislada. Se conservaron las 53 tablas, 1691 productos,
2017 variantes, 7140 eventos, valores anteriores, contador 1002 y archivo externo.
`server_state` permanece active, revisión 13. Esta evidencia corresponde a esta
conexión; no acredita otros servidores o instalaciones.

Los códigos ya asignados **no se acortan ni reemplazan**. Los anteriores de 32
dígitos siguen requiriendo dos columnas; la muestra de cuatro columnas utiliza
códigos nuevos. Evidencia y comandos: [verificación de formatos cortos](../testing/compact_barcodes.md).
