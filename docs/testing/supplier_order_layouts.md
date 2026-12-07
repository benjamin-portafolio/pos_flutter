# Orden predeterminado de variantes en pedidos

Implementación cerrada el 6 de diciembre de 2026. El orden se configura por
proveedor desde el botón «Orden predeterminado» de Sugerencias o del editor de
pedidos. Las flechas guardan cada movimiento. Se aplica a pedidos nuevos y al
buscador para agregar variantes. Los borradores y documentos guardados conservan
sus posiciones; renombrar un producto, cambiar cotizaciones o reordenar el catálogo
no reemplaza el layout.

## Persistencia y sincronización

- `supplier_order_layouts`: `id = supplier_id`, proveedor único y CommonFields.
  Su versión gobierna todo el listado, independientemente del producto/proveedor.
- `supplier_order_layout_items`: PK `(layout_id, variant_id)` y posición entera
  no negativa, única por layout. FK a layout CASCADE y a variante RESTRICT.
- Se conserva la posición de variantes temporalmente inactivas o desvinculadas.
  Las que no tienen posición aparecen al final de las configuradas, con desempate
  estable por catálogo. Las nuevas tablas empiezan vacías durante la migración.
- Evento `supplier_order_layout_saved`, agregado `supplier_order_layout`, capacidad
  `supplier_order_layouts_v1`. Payload tipado idéntico en Flutter/NestJS: proveedor,
  `base_event_id`, listas `before`/`after` y `dependency_event_ids` del catálogo.
- El command service valida la base y las relaciones, declara referencias en ambos
  modos y pasa por LocalEventStore. Standalone usa `not_required` y omite event_refs;
  server_sync usa pendientes y comparte por push/pull. No se convierte historial
  standalone en pendientes. La captura es local y no requiere conexión ni una
  capacidad del servidor observada previamente; no hace red.
- Push vuelve a comprobar la capacidad y espera dependencias locales. Preflight
  solicita pull completo cuando encuentra layouts para obtener contexto causal.
  Eco avanza la secuencia sin aplicar dos veces; ante otra edición oficial se
  revierte la cadena local en orden inverso. El cursor de la base se recupera desde
  su evento al deshacer una edición posterior a un eco.
- Recuperación incluye columnas, PK, referencias semánticas, validación contra la
  cadena tipada, publicación y bootstrap. Los layouts modifican data_revision.

## Esquema y despliegue

SQLite v15→v16 añade las tablas y triggers. Se reconocen huellas físicas completas
v15 y rutas anteriores acreditadas, conservando los datos. Un esquema desconocido
se rechaza y se conserva. Drift se regeneró y el ER se exportó desde memoria.

NestJS registra `CreateSupplierOrderLayouts1796428800000`, sin ejecución automática.
La migración exige transacción, rechaza recuperación activa, instala la compuerta
de escritura en las dos tablas y actualiza huella/revisión de server_state.
El catálogo conectado `pos_nest/public` fue consultado solo en lectura: 53 tablas,
layouts ausentes. **La migración productiva sigue pendiente**, junto con desplegar
el servidor y distribuir/reiniciar los clientes actualizados. No se modificó la
base del usuario para implementar ni verificar el cambio.

ER y notas: vault de análisis, `05 - Datos/Diagrama ER actual.md` y `tools/er/notas.md`.
La captura SQLite describe el código nuevo; PostgreSQL describe lo instalado.

## Verificación

- Ajuste offline del 6 de diciembre de 2026: se retiró `requireCompatible` del
  command service de layouts y de su registro DI. Las flechas guardan sobre el
  catálogo local aunque no haya conexión, el caché de capacidades esté vacío o
  el último servidor observado no anuncie layouts. La compatibilidad se valida
  al enviar; un receptor antiguo o inaccesible conserva el cambio pendiente.
  No cambia el esquema, los contratos de eventos ni la resolución de conflictos.
- `test/core/di/supplier_order_layout_offline_dependencies_test.dart` usa el
  registro DI real y bloquea toda creación de cliente HTTP. En ambos modos, sin
  capacidades previas y con una lista vacía, guarda, reinicia la DI, recupera el
  orden y sigue editando la misma cadena offline. Acredita cero llamadas de red,
  eventos `pending`/refs en server_sync y `not_required`/sin refs en standalone.
  Las 4 regresiones pasaron junto con las 10 pruebas de comandos e interfaz.
  `dart analyze` terminó sin problemas. La suite completa de este ajuste registró
  3979 pruebas aprobadas, 42 omitidas y el mismo fallo previo de Caja descrito
  abajo («segundo plano conserva asignación y exige reanudar antes de agregar»).
- `dart run build_runner build` y `dart analyze`.
- `test/application/commands/proveedores/supplier_order_layout_test.dart`: ambos
  modos, idempotencia, catálogo/documentos intactos, dos dispositivos, eco con
  edición posterior pendiente, conflicto oficial, posiciones dormidas/nuevas,
  payload inválido, migración/rollback/conservación y rechazo de desconocidos.
- `test/presentation/pages/gestion_inventario/pedidos/supplier_order_layout_screen_test.dart`:
  flechas, extremos, guardado y reapertura en 320 y 1024 px.
- `test/data/local/drift/supplier_order_restore_test.dart`: backup y restore
  conservan las tablas y posiciones en ambos modos.
- NestJS: build de producción y suite de Jest. Ensayo PostgreSQL real separado:
  `RUN_ORDER_LAYOUT_PG=1 ORDER_LAYOUT_PG_PORT=55507 npm test -- --runInBand supplier-order-layout.postgres.spec`.
  Requiere instancia efímera 127.0.0.1:55507, rol `layout_test`, base `pos_layout_test`;
  crea/elimina solo un esquema propio. Ensaya DDL, restricciones, duplicados con
  intención alterada, dos editores, refs, validación de recuperación y compuerta.
- Resultado final observado de `flutter test`: 3969 pasaron, 41 omitidas y un
  fallo en `physical_barcode_assignment_test.dart:756`, caso «segundo plano
  conserva asignación y exige reanudar antes de agregar». Espera una partida y
  obtiene dos. Se reprodujo por separado tanto con estos cambios como en una
  copia temporal de HEAD `a7bd3aa` (sin el cambio), usando las mismas dependencias.
  No se modificó Caja para encubrirlo; la suite global no se declara verde.
- Casos nuevos locales: 8 pruebas de comandos/migración y 2 de interfaz pasaron.
  Restore y aceptación de proveedores: 10 pruebas pasaron tras actualizar las
  expectativas de versión física (16) y la fixture de versión futura (17).
- HTTP real: `POS_SUPPLIER_LAYOUT_SYNC_URL=<url efímera> flutter test
  test/integration/supplier_order_layout_server_test.dart` pasó con dos SQLite
  persistentes contra el servidor aislado: dependencias offline, eco, conflicto,
  pull y reinicio. El harness Nest reutilizado registra el handler nuevo y el
  guard administrativo real con configuración vacía; no habilita excepciones de
  Caja ni carga `.env`. PostgreSQL/HTTP efímeros se detienen al terminar.
- NestJS: 675 pruebas pasaron, 436 omitidas; el ensayo PostgreSQL específico
  pasó sus 4 pruebas. `npm run build` pasó. `tsc --noEmit` incluyendo todos los
  specs conserva errores de tipado anteriores: la salida coincide exactamente
  con HEAD `d813cdd` en una copia temporal con las mismas dependencias. Ninguno
  corresponde a layouts. No se declara ese chequeo amplio verde.
- `dart analyze` y el ER `--check` pasaron. El ER se abrió en Obsidian; la
  comprobación estructural procede del generador y capturas del motor.
  Las pruebas no acreditan instalación en otros dispositivos.
