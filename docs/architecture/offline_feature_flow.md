# Patron para funcionalidades offline-first

Esta guia describe como agregar una funcionalidad local basada en eventos, usando el flujo actual de `espacio_creado` como modelo.

## Objetivo

Cada accion de negocio debe poder ejecutarse localmente sin depender del servidor. La accion se guarda como evento pendiente y se aplica a una tabla local de lectura. La sincronizacion remota queda fuera del flujo salvo que se solicite explicitamente.

## Flujo

```text
UI
  -> FormResult de presentation
  -> Command de application
  -> CommandService
  -> construir payload tipado
  -> crear SyncEvent
  -> LocalEventStore.appendAndApply(event, refs)
  -> guardar events con delivery_status segun modo
  -> guardar event_refs solo en server_sync
  -> EventProcessor.apply(event)
  -> EventHandler decodifica payload tipado
  -> EventHandler idempotente
  -> actualizar tabla Drift local
  -> Repository mapea Drift a modelo de dominio
  -> UI observa Repository
```

## Responsabilidades por capa

`presentation`

- Muestra formularios y pantallas.
- Puede tener `FormResult` para datos crudos del formulario.
- Llama a command services.
- No escribe directamente en Drift.
- Debe asumir que las funcionalidades se incorporan de forma incremental.
- La pantalla principal coordina la navegacion y los casos de uso, mientras
  menus, formularios, selectores y widgets con responsabilidad propia viven en
  archivos separados. No concentrar en una sola pantalla codigo de funciones
  actuales y futuras que deban evolucionar de manera independiente.

`domain`

- Contiene modelos, enums y reglas de negocio.
- No importa `data/local/drift` ni clases generadas por Drift.
- No conoce detalles de SQLite.

`application/commands`

- Agrupa comandos y command services en subcarpetas por funcionalidad:
  `categorias`, `espacios`, `articulos`, `inventario` y `ventas`.
- Cada `Command` contiene los datos de una intencion de cambio; el
  `CommandService` correspondiente coordina su ejecucion. Ambos viven juntos
  dentro de la subcarpeta de su funcionalidad, en archivos separados.
- Mantiene `LocalCommandContext` en la raiz por ser compartido entre servicios.
- Convierte una intencion de negocio en uno o mas eventos.
- Construye el payload tipado del evento y lo serializa con `toJson`.
- Declara las referencias de negocio que necesita el evento.
- Delega el guardado transaccional y la aplicacion local a `LocalEventStore`.
- Usa `LocalCommandContext` para `deviceId` y `userId`.

`application/sync`

- Contiene `SyncEvent`.
- Contiene el puerto `LocalEventStore` y el modelo `LocalEventRef`.
- Contiene puertos de persistencia/proyeccion usados por sync local y remota.
- Contiene `SyncProjection`, la base de campos comunes para DTOs de
  proyeccion usados por handlers.
- Contiene `EventProcessor`.
- Contiene los contratos tipados de payload en `application/sync/payloads`.
- Contiene handlers que aplican eventos a proyecciones locales.
- Cada handler decodifica el payload con el contrato correspondiente antes de
  aplicar reglas o modificar la proyeccion.
- Los handlers dependen de puertos de proyeccion, no de Drift.
- Los handlers deben ser idempotentes.

`data/local/drift`

- Define tablas, DAOs y base local.
- Cada tabla debe documentar su finalidad y el uso de todas las columnas que
  declare. Los campos heredados se documentan en su definicion comun; cualquier
  significado adicional propio del agregado se aclara en la tabla concreta.
- Desde Precio de oferta sesión 2, `prepareAppDatabase` migra la huella física
  v8 acreditada a v9 antes de Drift; rechaza desconocidas sin eliminar archivos.
  Restore migra staging validado y sustituye mediante diario recuperable.
  No usar reset de desarrollo en bases persistentes de ninguno de los dos modos.
- Implementa `LocalEventStore` ocultando `EventsCompanion`, `EventRefsCompanion`
  y transacciones.
- Implementa los puertos de `application/sync` usando Drift.
- No debe contener logica de UI.

`data/repositories`

- Adapta datos Drift a modelos de dominio.
- Es el borde entre persistencia y lectura de la app.

## Archivos de referencia

```text
lib/domain/espacios/espacio.dart
lib/domain/espacios/visibilidad_espacio.dart
lib/application/commands/espacios/crear_espacio_command.dart
lib/application/commands/espacios/espacio_command_service.dart
lib/application/sync/models/sync_event.dart
lib/application/sync/payloads/espacio_creado_payload.dart
lib/application/sync/payloads/categoria_creada_payload.dart
lib/application/sync/payloads/categoria_actualizada_payload.dart
lib/application/sync/payloads/categoria_movida_payload.dart
lib/application/sync/local_event_store.dart
lib/application/sync/event_processor.dart
lib/application/sync/handlers/espacio_event_handler.dart
lib/application/sync/projections/sync_projection.dart
lib/data/local/drift/drift_local_event_store.dart
lib/data/local/drift/tables/espacios.dart
lib/data/local/drift/tables/events.dart
lib/data/local/drift/tables/event_refs.dart
lib/data/local/drift/daos/espacio_dao.dart
lib/data/repositories/espacio_repository_impl.dart
lib/domain/repositories/espacio_repository.dart
```

## Contratos tipados de payload

`SyncEvent` conserva `payload` como `Map<String, Object?>` porque una pagina de
pull, la tabla `events` y el procesador contienen eventos heterogeneos. No se
debe convertir el sobre comun en `SyncEvent<T>`.

Cada `event_type` implementado debe tener un contrato de payload con una clase
principal en su propio archivo dentro de `application/sync/payloads`. El
contrato debe:

- Declarar las constantes `aggregateType` y `eventType`.
- Exponer campos tipados con los datos propios del evento.
- Implementar `fromJson` para validar y normalizar datos locales o remotos.
- Implementar `toJson` para producir la representacion canonica persistida y
  enviada al servidor.
- Aceptar formatos legados solo cuando la compatibilidad sea intencional y
  este probada.
- Ignorar campos adicionales desconocidos para permitir evolucion compatible,
  pero rechazar tipos o valores invalidos en los campos conocidos.

El flujo local usa el mismo contrato que el pull:

```text
CommandService
  -> validar conceptos de dominio
  -> construir XPayload
  -> XPayload.toJson()
  -> SyncEvent.payload

SyncEvent.fromJson()
  -> EventProcessor selecciona handler por eventType
  -> handler llama XPayload.fromJson(event.payload)
  -> handler usa solo campos tipados
  -> proyeccion local
```

El registro del evento y el command service deben usar las constantes del
contrato en vez de repetir literales. Otros consumidores que necesiten campos
especificos, como la revalidacion de pendientes, tambien deben decodificar el
mismo contrato; no deben volver a interpretar el mapa manualmente.

Contratos existentes:

| Evento | Contrato | Campos |
|---|---|---|
| `espacio_creado` | `EspacioCreadoPayload` | `nombre`, `identificacion`, `visibilidad` |
| `categoria_creada` | `CategoriaCreadaPayload` | `name`, `color_key`, `sort_order` |
| `categoria_actualizada` | `CategoriaActualizadaPayload` | `base_event_id`, `changed_fields`, `changes` |
| `categoria_movida` | `CategoriaMovidaPayload` | bases y cambios de `sort_order` de dos categorias |
| `producto_creado` | `ProductoCreadoPayload` | `product`, una variante sencilla y dependencias locales opcionales |

`producto_creado` y `producto_actualizado` admiten `barcode` opcional en cada
variante: texto de hasta 32 dígitos, sin interpretación numérica, para conservar
los ceros a la izquierda de UPC-A y admitir GS1-128. Vacío o ausente se
normaliza a `null`. El campo se compara en `before`/`after` y en `sameState`,
de modo que editar solo el barcode sí produce un cambio de estado. `sku` sigue
cerrado: el contrato lo emite siempre como `null` y el servidor rechaza
cualquier otro valor.

El editor de variantes (`variant_editor_screen.dart`) ofrece captura manual
con `FilteringTextInputFormatter.digitsOnly` y captura por cámara con el botón
`ESCANEAR`. `BarcodeScannerScreen` usa `mobile_scanner`, acepta una sola lectura
y devuelve el código como `String`; cancelar devuelve `null` y conserva el
campo. El editor valida y llena el formulario, sin persistir hasta guardar por
el flujo habitual. La cámara se libera al cerrar o pasar a segundo plano,
incluido el cierre con un permiso pendiente. Android conserva el detector
incluido para leer sin conexión. El botón `GENERAR` reserva/consume un código mediante `BarcodeGenerationService`;
guardar conserva el mismo flujo de comandos y eventos. Ver [generación y procedencia](barcode_generation.md).
La normalización es responsabilidad del value object `CodigoBarras`
(`domain/articulos/codigo_barras.dart`), que recorta, aplica NFKC y rechaza
todo lo que no sean dígitos; la UI no reimplementa esa regla ni convierte el
valor a entero en ningún punto. El registro histórico de ocupación bloquea nuevas colisiones y conserva
los duplicados anteriores sin eliminarlos. El origen viaja junto con el código.

Gestión del inventario incorpora «Escanear código de barras» sobre `+`, solo en
Artículos. `InventoryBarcodeFlowScreen` reutiliza el lector de una lectura y la
consulta exacta del repositorio: una coincidencia abre la edición y destaca la
variante; varias muestran una elección explícita; cero ofrecen asignar a una
variante existente o dar de alta un producto con el código precargado. El
selector busca por artículo/variante, con y sin barcode o seguimiento de existencias, sin operaciones de venta.

`InventoryBarcodeAssignmentScreen` relee el destino y muestra el código nuevo
y, en reemplazos, el actual. Confirmar ejecuta
`ProductoCommandService.asignarCodigoBarrasVariante` con
`AsignarCodigoBarrasVarianteCommand` y la base mostrada. La transacción valida
producto/variante activos, pertenencia y base; construye `producto_actualizado`
desde el snapshot tipado cambiando solo el barcode seleccionado. Conserva
precios, costos, proveedores, recetas, identidades y vínculos; no crea recursos,
movimientos ni líneas de venta. Un código ya igual no produce evento. El código
anterior deja de resolver esa variante; otras que lo conserven siguen apareciendo.

Cancelar antes de confirmar no escribe. El guardado bloquea doble toque y salida
hasta su resultado; una base obsoleta se recarga y exige nueva confirmación. Los
errores conservan código/destino para reintentar y las rutas cerradas descartan
resultados tardíos. Se mantienen las referencias en ambos modos, persistidas
solo en `server_sync`; `standalone` usa `not_required` sin servicios remotos.
No hay cambios de esquema ni unicidad de barcode.

El lector físico de Caja también ofrece asignar un código desconocido a una
variante existente. Reutiliza el selector y la confirmación del catálogo, con
el código actual visible en reemplazos. Tras guardar `producto_actualizado`,
relee la coincidencia por el identificador de la variante elegida y continúa
el agregado habitual al mismo borrador; los artículos medidos solicitan cantidad.
La asignación y el agregado son operaciones separadas: cancelar la cantidad o
fallar al agregar conserva el código guardado y lo informa, sin reintentar la
lectura automáticamente. Durante todo el recorrido se suspende la admisión del
lector, se conserva su cola y se recupera el foco al volver. Una interrupción
externa exige reanudar antes de continuar la venta. La salida normal espera
que se resuelva el recorrido y cualquier comando iniciado. La cámara de Caja
también ofrece asignar o dar de alta códigos desconocidos; suspende la cámara durante esos formularios y retoma la lectura al volver.

La opción «Dar de alta un producto» abre `ArticleFormScreen` en alta avanzada,
con el código en la primera variante, sin tratar el borrador como una edición.
Permite completar nombre, precio y demás datos con el guardado habitual de
`producto_creado`. Cancelar descarta el borrador sin crear el artículo. En
Inventario vuelve al catálogo sin modificar la venta; en Caja continúa el
agregado habitual sobre el mismo borrador después de guardar. Alta y agregado
son operaciones separadas: si falla el agregado o se cancela la cantidad, el
producto ya creado se conserva. Ver [verificación del alta desde escaneo](../testing/unknown_barcode_product_creation.md).

La fase 3 cerró la verificación automatizada I01–I19 con SQLite temporal,
incluido CSV sin códigos y reapertura en ambos modos. La cámara nativa I20
permanece pendiente; la cámara falsa solo acredita lógica y ciclo de vida
simulado. Ver [casos, comandos y evidencia](../testing/inventory_barcode_verification.md).

`producto_creado` conserva `product.category_id` y una referencia `category`
con relacion `uses` cuando el articulo pertenece a una categoria. Una categoria
oficial no agrega una base de estado al payload: cambios de nombre, color u
orden no son antecedentes de la creación del producto. Si la categoria fue
creada localmente y `categoria_creada` sigue pendiente, el payload declara
solamente `depends_on_event_id` para diferir el push hasta entregar esa
creacion. El lector mantiene compatibilidad explicita con el formato legado de
`base_event_id`, `base_version` y `base_server_sequence`.

`categoria_actualizada` transporta solo cambios de `name` y `color_key`. Cada
entrada de `changes` conserva los valores `from` y `to`; `base_event_id`
identifica el ultimo evento conocido al iniciar la edicion. El sobre tambien
debe incluir `base_version` y, cuando exista estado oficial, la
`base_server_sequence`.

`categoria_movida` intercambia las posiciones consecutivas de la categoria
principal y otra categoria desplazada. El payload conserva `from` y `to`, el
evento base, la version y la secuencia oficial conocidas para ambas. El evento
declara una referencia `affects` por cada categoria y el handler actualiza las
dos proyecciones dentro de la misma transaccion.

Un payload invalido recibido por pull hace fallar su aplicacion. Como los
eventos de la pagina y el checkpoint se procesan en una misma transaccion, la
pagina no debe quedar aplicada parcialmente ni avanzar el cursor.

## Proyecciones y campos comunes

Las tablas Drift que representan proyecciones locales y necesitan identidad,
estado y metadatos de trazabilidad o sincronizacion deben heredar
`CommonFields`: `id`, `active`, `version`, `createdEventId`, `lastEventId` y
`lastServerSequence`. Estos campos no deben redeclararse individualmente en
cada tabla.

Antes de crear una tabla se debe evaluar si representa una proyeccion sujeta al
flujo de eventos. Si necesita solo una parte de los campos comunes o su modelo
es incompatible con `CommonFields`, la excepcion debe justificarse en los
comentarios de la tabla y en la documentacion del agregado; no se debe duplicar
silenciosamente la estructura comun.

En `application/sync` no se debe importar `CommonFields` ni clases generadas por
Drift. Para mantener el mismo concepto sin acoplar capas, los DTOs de
proyeccion que usan los handlers deben extender `SyncProjection` y agregar solo
los campos especificos del agregado.

Ejemplo:

```text
Espacios extends Table with CommonFields
EspacioProjection extends SyncProjection
```

El adaptador Drift, por ejemplo `DriftEspacioProjectionStore`, es el encargado
de mapear entre la fila Drift y el DTO de proyeccion de `application/sync`.

## Event refs

Cada comando debe declarar al menos una referencia al agregado principal:

```text
ref_type: <agregado>
ref_id: <aggregate_id>
relationship: affects
source: local_pending
```

Si el evento usa una clave de negocio que debe validarse o ser unica, agregar otra referencia:

```text
ref_type: <agregado>_<clave>
ref_id: <valor>
relationship: requires_unique
source: local_pending
```

La declaracion y validacion de `LocalEventRef` es comun a ambos modos para que
los command services no dependan de la configuracion de despliegue. La
persistencia difiere:

- En `server_sync`, `DriftLocalEventStore` guarda las referencias porque
  preflight y el reporte de conflictos las necesitan.
- En `standalone`, guarda el evento con `delivery_status = not_required`, aplica
  la proyeccion local y omite la insercion en `event_refs`.

No interpretar la ausencia de referencias persistidas en standalone como falta
de trazabilidad: `events.aggregate_type`, `events.aggregate_id` y los campos de
evento/proyeccion mantienen la trazabilidad local. Una futura importacion de
historial standalone a servidor debe reconstruir referencias de manera
explicita; no debe convertir automaticamente esos eventos en pendientes.

## Idempotencia

Un handler debe soportar que llegue el mismo evento mas de una vez.

Para un evento `*_creado`:

- Si el registro no existe, insertarlo.
- Si existe y `createdEventId` coincide con el evento, ignorarlo.
- Si existe y `createdEventId` no coincide, fallar o marcar conflicto segun la regla del agregado.

### Confirmaciones o ecos del servidor

Esta regla se aplica a todos los tipos de evento, no solo a un agregado:

- Antes de guardar un evento recibido del servidor,
  `DriftSyncedEventStore` consulta por `event_id` dentro de la misma
  transaccion.
- Si el evento ya existe localmente con `application_status = applied`, la
  copia remota es una confirmacion o eco. Se actualizan el estado y los
  metadatos de sincronizacion del evento (`delivery_status`,
  `server_sequence`, `created_at_server` y motivo cuando corresponda), junto
  con la secuencia y el origen de sus `event_refs`. Para los eventos de
  categoria implementados, un reconocedor de ecos avanza tambien
  `lastServerSequence` en las proyecciones afectadas sin modificar sus campos
  de negocio, `version` ni `lastEventId`; no se vuelve a llamar a
  `EventProcessor`.
- La decision no depende de `lastEventId` de la proyeccion. Esa proyeccion
  puede haber avanzado por eventos locales posteriores y reaplicar el eco
  podria sobrescribirlos.
- Si el `event_id` no existe o su `application_status` no es `applied`, se
  conserva el flujo remoto normal: guardar el evento y aplicarlo mediante
  `EventProcessor`.

La deteccion, la actualizacion de metadata y la aplicacion cuando corresponda
deben permanecer en una sola transaccion. La idempotencia propia de cada
handler sigue siendo necesaria para eventos remotos nuevos y para otros
contextos de aplicacion.

### Dependencias causales entre eventos locales

Cuando `base_event_id` referencia otro evento local con
`delivery_status = pending`, el evento dependiente ya esta aplicado en la
proyeccion optimista, pero todavia no debe incluirse en el mismo push que su
base. Primero se envia la raiz de la cadena y el dependiente permanece
`pending`.

Al confirmarse la base, la revalidacion resuelve su `server_sequence` mediante
`base_event_id` y la usa como base oficial efectiva. Esto evita comparar el
dependiente contra una secuencia anterior conservada en la proyeccion y evita
clasificar el eco de su propia base como un cambio concurrente.

```text
A pending -> B se aplica localmente y espera el push
A delivered(server_sequence = N) -> B se revalida desde N y puede enviarse
A conflict -> B tambien entra en conflict
```

Si una base entra en conflicto, sus dependientes se reclasifican en la misma
operacion y las proyecciones se restauran desde el ultimo evento hacia el
primero. El servicio que reporta esos conflictos al servidor solo completa
metadatos; no vuelve a restaurar una proyeccion ya corregida.

## Lo que no debe hacerse

- No guardar directo desde UI a una tabla Drift.
- No poner enums de negocio en modelos de formulario.
- No hacer que `domain` importe `data`.
- No hacer que `application` importe `data/local/drift`; usar puertos.
- No hacer que una proyeccion de `application/sync` dependa de `CommonFields`;
  usar `SyncProjection`.
- No leer repetidamente campos especificos desde `event.payload` fuera del
  contrato tipado del evento.
- No duplicar literales de `aggregate_type` o `event_type` cuando el contrato
  ya expone sus constantes.
- No mezclar varios agregados si el usuario pidio analizar solo uno.
- No implementar sync remota como efecto colateral de un flujo local.

## Verificacion

Si cambian tablas o DAOs Drift:

```sh
dart run build_runner build
```

Siempre:

```sh
dart analyze
flutter test
```

## Organización de ProductoCommandService

En `lib/application/commands/articulos/producto_command_service.dart`, los métodos
`crearArticulo` y `actualizarArticulo` construyen explícitamente sus respectivos
eventos. La edición carga y valida su base antes de preparar el nuevo estado.

La preparación compartida se distribuye en métodos privados:

- `_prepareArticulo`: coordina la preparación y construye el payload de producto.
- `_normalizeVariants` y `_resolveVariantIds`: validan los datos y las identidades de variantes.
- `_prepareInventoryBindings` y `_resolveInventoryDependencies`: preparan los recursos nuevos y las dependencias de inventario.
- `_buildVariantPayloads`: construye las variantes del payload.
- `_buildArticleRefs`: declara las referencias del producto, variantes, recetas, categoría, inventario y unidad cuando corresponden.
- `_appendArticulo`: arma el lote con los recursos nuevos antes del evento de producto y lo entrega a `appendAndApplyAll`.

El producto y todas sus variantes siguen viajando en un solo evento de producto.
Drift guarda y aplica el lote completo en una misma transacción local.

## Organización de otros comandos y de la revalidación

- `CategoriaCommandService.eliminarCategoria` coordina la preparación del borrado,
  la creación del evento y su aplicación. Métodos privados validan los artículos
  confirmados, resuelven su destino, calculan el reordenamiento y construyen las
  referencias. El handler conserva la validación final dentro de la transacción.
- `InventoryCommandService.editarRecurso` prepara por separado el cambio de nombre
  y el movimiento. Si hay ambos, el movimiento usa el evento del cambio de nombre
  como base, incrementa la versión y espera su entrega antes del push. El lote
  sigue guardándose y aplicándose atómicamente.
- `VentaBorradorCommandService.agregar` separa la captura del artículo, la cantidad
  medida, la agrupación con una línea compatible y las referencias. Todo sigue
  ejecutándose dentro de `store.atomic` y el evento conserva `not_required`.
- `SyncPushService` separa el estado efectivo de la respuesta, su persistencia y
  la propagación de conflictos a los eventos en espera. Un duplicado conserva el
  estado original informado por el servidor. La actualización de estados y refs
  y la restauración inversa de proyecciones comparten una transacción.

`PendingEventRevalidator` coordina los validadores de
`lib/application/sync/revalidation`: `EspacioPendingEventValidator`,
`CategoriaPendingEventValidator`, `ProductoPendingEventValidator` e
`InventoryPendingEventValidator`. Cada uno conserva las reglas de su agregado,
la detección de dependencias fallidas y la restauración de sus proyecciones.
`PendingEventDependencyResolver` comparte la consulta de dependencias y la
resolución de la secuencia oficial de un evento base.

El coordinador recorre los pendientes en el orden recibido y comparte los IDs
que ya detectó en conflicto entre todos los validadores. Después marca los
conflictos y restaura sus proyecciones en orden inverso dentro de una sola
transacción. Si falla una restauración, se revierten tanto los cambios de estado
como las restauraciones ya realizadas.

## Actualización de productos y variantes

`producto_actualizado` actualiza el producto y sus variantes activas
atómicamente. El contrato tipado transporta `base_event_id`, `before` y `after`;
ambos estados reutilizan la validación del contrato de producto creado. El
sobre conserva `base_version` y la secuencia oficial conocida. Se mantienen
los identificadores, el evento de creación y la configuración de venta
(modo, unidad y cantidad de referencia del precio). Permite agregar variantes nuevas y retirar variantes existentes con la política de borrado descrita abajo. Las variantes nuevas reciben UUID al guardar y se retiran de la proyección si se revierte el evento.

El formulario conserva el evento base que leyó al abrirse. El comando y el
handler rechazan bases obsoletas. NestJS verifica la base y la forma de venta
contra PostgreSQL, incluso si el cliente altera ambos estados del payload.
Las variantes pueden intercambiar nombres y posiciones dentro de la transacción
sin perder su identidad ni violar temporalmente los índices únicos.

El push espera las bases y recursos locales pendientes. Un cambio oficial
concurrente revierte las ediciones locales dependientes en orden inverso antes
de aplicarse; un eco solo avanza metadatos. Standalone conserva
`delivery_status = not_required` y no persiste `event_refs`.

Cambiar recetas o desactivar seguimiento conserva cualquier recurso con historial.
El handler de producto mantiene memoria durable del último recurso directo; al
reactivar, el command valida y recupera ese mismo UUID, incluso con saldo cero,
sin otro balance ni movimiento inicial. Una historia incompleta requiere selección
explícita. Los saldos de un recurso existente se corrigen mediante movimientos.

En standalone, la actualización y el descarte de un autogenerado vacío elegible
comparten una transacción exterior que incluye preparación y comprobación. El
handler revalida base, disparador y dependencias antes de borrar; las cascadas
retiran balance/memoria y la prueba aplicada protege contra resurrección/replay.
En server_sync siempre se conserva el recurso/balance y se rechaza el descarte
externo. Undo restaura memoria exacta o ausencia; push/eco avanzan únicamente la
fuente correspondiente, incluidos respaldos de cadenas pendientes.

Core y transporte verificados el 2026-10-04: 43 pruebas nuevas SQLite y una HTTP
con Nest/PG aislados, incluidas venta tardía A/B y reconstrucción por pull. La UI
de recuperación y resultados del commit continúa pendiente en fase 4. Evidencia
completa en el vault, Seguimiento de existencias/Evidencia/2026-10-04-correccion-fase3.


## Eliminación de variantes y del último producto

El editor confirma ELIMINAR y retira inmediatamente la variante del borrador,
tanto en alta como en edición. Se persiste al guardar el artículo; cancelar
el formulario descarta la eliminación. La primera variante restante pasa a ser
la predeterminada. Eliminar la última muestra una advertencia de eliminación
del producto y deja el formulario pendiente de guardar esa eliminación. En un
alta sin persistir, guardar ese estado descarta el borrador sin crear eventos.

La eliminación de variantes viaja en `producto_actualizado` como diferencia
entre `before.variants` y `after.variants`. Para eliminar el producto completo,
el contrato usa `delete_product: true`, `after: null` y conserva `before` como
base validable. Internamente el contrato tipado conserva la base para las
validaciones compartidas. Un cliente anterior rechaza `after: null` en vez de
ignorar silenciosamente la eliminación; todos los dispositivos deben actualizarse.
El comando de eliminación declara referencias `affects` al producto, variantes
y recetas retiradas. No requiere que los recursos históricos sigan activos.

Desde la confirmación de efectivo, la eliminación de catálogo conserva producto y
variantes con `active = false`, incluso sin inventario. Es necesario para aceptar
ventas históricas de dispositivos todavía desconectados. Se preservan recetas,
identidades y referencias de líneas cobradas; no se eliminan recursos, balances ni
movimientos. La limpieza de creaciones en conflicto también protege esas referencias.

Los índices de nombre y posición son únicos solo entre variantes activas. El
`barcode` no participa de unicidad: no hay índice único, no existe referencia de
conflicto `product_variant_barcode` ni código `duplicate_barcode`, y dos
variantes pueden compartir el mismo código. La unicidad de barcode está diferida
a una sesión posterior y no debe asumirse en ninguna revalidación de pendientes.
El recurso directo sigue siendo exclusivo incluso en una variante desactivada.
Los listados y snapshots editables omiten variantes inactivas. Los eventos son
historial auditable y no se borran; el servidor impide reutilizar identificadores
históricos y la repetición de una creación aceptada no resucita un producto.

La versión/base del producto serializa cambios de recetas y vínculos. NestJS
valida `before` contra PostgreSQL, incluyendo recetas, antes de aplicar la
eliminación. Un dispositivo con una base anterior entra en conflicto; no decide
el modo de borrado del servidor. Las nuevas relaciones de negocio que se agreguen
al esquema (por ejemplo ventas) deberán incorporarse a esta política en ambos
proyectores antes de habilitar su uso con borrado físico.

En `server_sync`, `product_update_undo` guarda las filas originales antes de un
borrado optimista para restaurar incluso filas borradas físicamente. La reversión
ocurre en orden inverso y conserva identificadores de creación. El respaldo
local se descarta al restaurar o confirmar su evento. Standalone no genera estos
respaldos de sincronización ni `event_refs`, y conserva `not_required`.

El esquema local es v9 desde Precio de oferta sesión 2. La huella física completa
v8 capturada del código anterior tiene migración aditiva, sin reset ni reescritura
de eventos. Otras huellas/versiones se rechazan conservando base y sidecars.
Un respaldo antiguo reconocido migra sobre staging; los incompatibles no sustituyen
el destino. Falta ensayar el esquema instalado en producción con respaldo real.
PostgreSQL
incluye la migración `1788912000000-AddActiveVariantUniqueness` para los
índices parciales.

## Lectura y limpieza del borrador de venta

Búsqueda y caja observan `SaleDraftRepository.watchCurrentDraft`, limitado al
usuario y dispositivo actuales. Una consulta Drift conjunta de `sales` y
`sale_items` mantiene consistentes líneas e importes. El repositorio entrega
modelos de dominio con los snapshots y totales persistidos, sin releer precios
del catálogo. El contador de artículos cuenta variantes distintas; las piezas
y las cantidades medidas se presentan por separado.

`LimpiarVentaBorradorCommand` registra `venta_borrador_limpiada` con las
referencias de la venta y todas sus líneas. El handler borra físicamente primero
las líneas y después la venta dentro de la transacción del evento. El evento
permanece local (`not_required`) en ambos modos; sólo `server_sync` persiste
`event_refs`. El historial se conserva, y su registro de limpieza impide que
reaplicar un evento antiguo de agregado restaure la venta. La siguiente captura
crea un borrador con una identidad nueva.

## Confirmación en efectivo

Implementada mediante `venta_confirmada`; ver [contrato, decisiones, pruebas y límites](cash_sale_confirmation.md).
La revisión del borrador viaja hasta el comando. La configuración de consumo conocida
se compara antes de congelarla; el precio capturado se conserva. Un conflicto de
entrega nunca deshace un cobro ni su consumo.

## Alta de clientes

`Gestión de clientes` abre una lista reactiva de clientes activos, inicialmente
vacía, con `Agregar cliente` abajo a la izquierda. El formulario contiene
`nombre` obligatorio y `telefono` opcional en un campo único. Guardar vuelve al
listado únicamente después de completar la transacción local; un error conserva
los datos para reintentar y el guardado en curso bloquea el doble toque.

El flujo usa `ClienteCommandService`, `ClienteCreadoPayload`,
`ClienteEventHandler`, `ClienteProjectionStore` y `ClienteRepository`. La tabla
Drift `Clientes` hereda `CommonFields` y agrega `nombre` y `telefono`. El evento
`cliente_creado` usa `aggregate_type = cliente`, versión inicial 1, sin base
oficial, y payload `{nombre, telefono}`. Ambos textos se recortan; el teléfono
vacío se normaliza a `null`. No hay unicidad de nombre ni teléfono.

El comando declara una referencia `cliente / <UUID> / affects` en ambos modos.
`DriftLocalEventStore` valida las referencias; en `server_sync` las persiste y
el evento queda pendiente, mientras que en `standalone` aplica el evento con
`delivery_status = not_required` sin persistir `event_refs`. Se mantienen las
restricciones existentes que deshabilitan servicios de sincronización en local.

Push, pull y preflight reutilizan los servicios existentes. El eco de servidor
avanza `lastServerSequence` sin reaplicar campos de negocio. Una identidad
ocupada genera conflicto; una creación oficial sustituye la proyección pendiente
antes de revalidar y retirar el evento perdedor. La limpieza solo elimina la
proyección cuyo `createdEventId` coincide, conservando el ganador oficial.

La evolución actual del esquema usa v9 y reconocimiento físico completo, con
migración v8 acreditada y rechazo no destructivo de esquemas desconocidos.
Las reglas de conservación anteriores sustituyen la política histórica de reset.

## Créditos y cuenta del cliente

La confirmación ahora admite crédito con cliente obligatorio y conserva efectivo
con cliente opcional. Abonos/anticipos y FIFO están integrados en ambos modos.
Ver [contratos, esquema y límites](customer_credit.md). La detección de esquema
local ahora exige las tablas de crédito y sales.cliente_id, manteniendo versión 7.

## Edición de clientes

El detalle abre el mismo formulario de alta, precargado, y conserva el evento
base leído al abrir la edición. `cliente_actualizado` transporta
`base_event_id`, `before` y `after` (nombre y teléfono); el sobre conserva
`base_version` y la secuencia oficial conocida. El comando, el handler local
y NestJS validan la base antes de actualizar. La identidad y el evento de alta
se conservan para mantener créditos, abonos e historial vinculados.

El push espera el alta o la edición base pendiente. Los ecos avanzan solo la
secuencia oficial, sin sobrescribir ediciones posteriores. Una edición oficial
concurrente restaura en orden inverso las ediciones locales pendientes antes
de aplicar al ganador. Standalone conserva `not_required` y no persiste refs.
El botón Borrar del formulario de edición permanece deshabilitado por alcance.

## Recepción masiva y reintentos locales

El coordinador de edición masiva reserva operaciones confirmadas por captura/
producto y ejecuta catálogo, entradas y resultado del diario en una transacción
exterior sobre la misma SQLite. La reapertura solo consulta pendientes y el
reintento aplicado devuelve IDs originales antes de exigir bases antiguas.
Ver [contrato, diario, modos, esquema y recuperación](bulk_receipt_operations.md).
La interfaz pública permanece para las siguientes sesiones del plan.


## Contratos de existencias mínimas

Las sesiones 1–4 integran contratos, esquema, persistencia local, receptor e
interfaz. La captura compartida distingue conservar, cantidad y retirada; usa
la unidad de inventario y conserva mínimos dormidos y bases legadas sin edición.
El informe deriva distintivo, filtro y contador con MinimumStockPolicy desde el
catálogo/balance observable. Se conservan CSV/masiva, undo exacto y la sincronización
verificada con PostgreSQL/HTTP aislados en sesión 3. La sesión 5 acredita restore/informe
en disco en ambos modos, manual macOS y 2567 pruebas incluidas 23 HTTP sin skips.
A42 sigue parcial por hardware físico ausente; no hay cierre total. Ver [alcance, compatibilidad y evidencia](minimum_stock_contract.md).

## Configuración de reposición de variantes (Pedidos S2)

`SupplierReplenishmentPatch` conserva presencia por campo: omisión conserva,
null explícito retira y UUID/entero establece. `producto_creado` y
`producto_actualizado` transportan la configuración; los comandos, snapshots,
proyecciones y undo la conservan también en ediciones comerciales, barcode,
proveedores, recetas, seguimiento, masiva y CSV legado. La selección se aplica
solo después de instalar las relaciones cotizadas, dentro de la transacción.
Quitar seguimiento conserva el objetivo/proveedor dormidos y no genera stock.

Editor de variante y tarea masiva «Reposición» capturan la unidad real con el
codec existente. La plantilla pública y el catálogo CSV usan el formato
simplificado de 16 columnas: oferta entre venta y coste, `existencias_objetivo`
en magnitud de la unidad real de inventario y `proveedor_actual` por nombre.
Vacío conserva proveedor/objetivo, `RETIRAR` retira y cantidad/nombre establece.
La unidad se captura y revalida internamente; los nombres ambiguos no reasignan
identidades. El mismo nombre del proveedor actual conserva su ID. El formato
nuevo permite activar/desactivar seguimiento recuperando el recurso recordado
o creando uno con las existencias indicadas. El objetivo puede establecerse al activar;
desactivar conserva saldo y configuración dormida. Retirar la última variante
activa elimina el producto completo, con revisión previa. El proveedor por nombre
queda seleccionado como actual y comparte precio_coste con su cotización,
creando la relación si falta; sin coste usa la cotización existente o exige coste
si tampoco hay cotización. La categoría existente se actualiza por nombre.
No ofrece selección explícita de recursos ambiguos. Los contratos históricos de 10/12/14/16 columnas y CSV v2
(22 columnas con acciones, UUID y objetivo atómico) siguen admitidos con sus
reglas originales. Exportar/reimportar el mismo catálogo no modifica la
configuración cuando coste estándar y cotización actual ya coinciden.
En el simplificado, `existencias` establece el saldo físico final mediante un
ajuste por diferencia (vacío conserva y cero vacía). Captura la base de saldo
en la revisión y la valida al guardar para no sobrescribir ventas o movimientos
concurrentes. Recursos, ajustes y cambios de catálogo comparten la transacción.
Ver [formato y verificación](../testing/csv_simplificado_verificacion.md).

`SupplierReplenishmentAvailability` acredita `supplier_replenishment_v1` en el
endpoint observado para captura offline en server_sync; push verifica otra vez
antes de enviar configuración. Standalone omite capacidades/red y event_refs.
Preflight pide pull ordenado cuando los snapshots de producto requieren catálogo
de proveedores que una respuesta escasa no acredita. Recuperación lógica,
bootstrap y sustitución de origen conservan estos campos y difieren la selección
hasta insertar las parejas. Los documentos de pedidos se integran en S3 y sus recepciones en S4, descritas abajo. Sin cambios físicos adicionales S2.


## Pedidos a proveedores (S3)

`SupplierOrderCommandService` exige transacción local para cotejar base y guardar
borrador/confirmar/cancelar con los contratos tipados S1. El handler y su puerto
`SupplierOrderProjectionStore` aplican cabecera e hijos; el adaptador Drift no
expone escritura a widgets. `SupplierOrderRepository` publica candidatos,
configuración incompleta, resúmenes e intentos fallidos como modelos de dominio.
Sugerencias usan saldo vigente menos pendientes de todos los proveedores; dos
consultas agrupadas, sin N+1. Borrador no reserva; cancelado libera pendiente.
Confirmar congela snapshots y estimación sin escribir balances o movimientos.

La revisión coteja catálogo, unidad/referencia, cotización, objetivo, saldo,
pendiente y base del pedido; conserva la intención hasta revisión explícita.
Pedidos se abren desde Inventario, proveedor e informe al mismo módulo. Los
intentos fallidos conservan evidencia y permiten recuperar en otro borrador con
identidades nuevas, sin sobrescribir al ganador oficial.

Server_sync exige capacidad `supplier_orders_v1`, espera bases y catálogo,
envía cada pedido solo en su request y utiliza preflight/pull ordenado, eco,
revalidación y restauración inversa de la cadena. Dos pedidos independientes
pueden solaparse offline: se advierte tras conocerlos, sin cancelación automática.
Standalone declara refs, mantiene not_required/cero event_refs y no usa servicios
remotos. No se promueve historia standalone a pendiente.

Recuperación lógica admite supplier_orders/supplier_order_items con validación
semántica de historia, bases, estados, snapshots y procedencia. Publicación,
bootstrap, comparación y binder conservan los documentos. S4 amplía también las familias de recepción, descritas abajo. S3 no publica
recepción, cierre de faltantes, compartir o imprimir. Contrato, evidencia y continuidad:
roadmap «Pedidos a proveedores» del vault de análisis.


## Recepción de pedidos y cierre de faltantes (S4)

`ConfirmSupplierReceiptCommand` / `CloseSupplierOrderCommand` se procesan en
`SupplierOrderCommandService`, con payloads tipados v1 y un único evento del
pedido por recepción. La captura omite cantidades cero; todo cero rechaza.
Handler y proyección aplican en una transacción recibo/partidas, movimientos
stock_receipt positivos, deltas al saldo vigente y estado/versión del pedido.
Precio real permanece documental; el recurso conserva su versión de configuración,
como al consumir en una venta. Pedido confirmado conserva todos sus snapshots.

Se cotejan base del pedido, actividad, vínculo y unidad/referencia históricos;
exceso requiere revisión explícita en el evento. Partial conserva remanente;
received lo agota. Cerrar un partial acredita todos sus faltantes y libera
pendientes sin inventario; después no recibe. El hash canónico y las identidades
persistidas recuperan el mismo intento incluso tras cierre abrupto. Solo
server_sync exige supplier_receipts_v1 y persiste refs. Standalone mantiene
not_required, cero refs y ninguna actividad remota.

Echo acredita recibo y movimientos sin repetir stock. Ante rechazo se restauran
sucesores del pedido en orden inverso y se resta únicamente el delta perdedor
sobre el saldo vigente, conservando ventas independientes. Los intentos fallidos
son observables; una recepción rechazada no se copia a un borrador de compra.
Recuperación lógica incluye parsers, tablas, referencias, validación contra
historia/movimientos, publicación/bootstrap/binder; respaldo físico conserva
los dos modos. Se verificaron SQLite, HTTP/PostgreSQL, 50 partidas, SIGKILL y
la ida/vuelta comercial. Contrato y límites: «Contrato S4» y evidencia S4 del
roadmap Pedidos a proveedores en el vault. S5 publica recepción/revisión, historial
y tickets por snapshots, con reintentos e invalidación observable. S6 acredita
el recorrido público con HTTP/PostgreSQL y restauración/reintento en ambos modos.
La captura de recepción sin confirmar no es un borrador durable. La guía vigente
y los límites de entrega están en «Pedidos a proveedores/Guia de uso y entrega»
y la evidencia S6 del vault; hardware, consumo en dispositivos y regresión global
conservan sus resultados explícitos, sin declarar cierre por un build.
