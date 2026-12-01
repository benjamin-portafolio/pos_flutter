# Generación de códigos de variantes

Implementación del 1 de diciembre de 2026. Impresión fuera del alcance.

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
manual; GENERAR en altas resuelve una emisión generated. Editar/importar el mismo
código conserva su origen y reconoce emisiones registradas.
Pull y recuperación transportan ambos datos y acreditan las emisiones oficiales.
Un escritor antiguo no puede degradar silenciosamente un generado a unknown.

## GENERAR en la carga masiva CSV

`codigo_barras` admite GENERAR en altas nuevas, normalizado con NFKC, espacios
exteriores y mayúsculas/minúsculas, en todos los formatos CSV admitidos. No cambia
encabezados ni el significado de códigos numéricos y vacíos. Actualizaciones,
eliminación de producto y retiro de variante rechazan la intención por línea;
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
Exportar lee el catálogo guardado: contiene números definitivos, nunca GENERAR.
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
editar otros datos; una nueva variante no puede tomar un código ocupado o retirado.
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
