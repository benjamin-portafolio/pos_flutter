# Indicador de sincronización del dispositivo

El encabezado principal y el menú comparten `SyncStatusController`. Abrirlos no
inicia tráfico. En standalone muestran «Modo local» sin resolver los servicios de
sincronización. Ambos accesos abren `SyncStatusScreen`; «Sincronizar ahora» usa
el monitor existente y conserva las identidades y dependencias de los eventos.

## Evidencia para el estado verde

- Recorrido exitoso de recepción del orquestador, incluyendo páginas aplicadas,
  o comprobación del cursor contra una secuencia recientemente informada por el
  servidor. Un envío termina comprobando recepción aun si preflight vació la cola.
- Ninguna operación de sincronización activa o fallida en ese recorrido.
- Consulta local disponible, cero pendientes de entrega, cero conflictos,
  rechazos o eventos con aplicación fallida. Los conflictos ya reportados al
  servidor también cuentan como incidencias.
- Servidor disponible según el monitor y comprobación de menos de un minuto.

La fecha representa la última comprobación exitosa de recepción, incluso cuando
no hubo eventos para descargar. Se mantiene durante la sesión para consulta;
reiniciar exige obtener evidencia nueva. Cada diez segundos se actualiza la edad
visible; al vencer la vigencia se muestra «Sincronización por comprobar». Esa
actualización visual no inicia sondeos. La continuidad de la cola usa el monitor
existente, como se describe más abajo, sin nuevas rutas remotas.

Una desconexión o un nuevo pendiente fuera de un recorrido invalida la evidencia;
volver a conectar o vaciar la cola por sí solos no la restablecen. Un fallo de
recepción automática se conserva para el detalle y evita una excepción sin manejar.
Los problemas se consultan con su motivo e identificador; esta tarea no incorpora
un flujo para resolverlos ni los marca atendidos automáticamente.

El indicador confirma este dispositivo con el servidor, sin garantizar que los
otros equipos hayan enviado sus cambios. No calcula un porcentaje ni un contador
de recepción desconocido. La pantalla del encabezado respeta la compuerta de
navegación de Caja y restaura el lector al cerrarse. El acceso del menú usa
`_openMenuRoute`, cierra el drawer y conserva esa misma barrera y restauración.

## Verificación automatizada

- `test/application/sync/sync_status_controller_test.dart`: cola vacía y conexión
  insuficientes, caducidad, pendientes nuevos, incidencias, lectura local fallida,
  desconexión y errores durante operaciones concurrentes.
- `test/application/sync/sync_orchestrator_test.dart`: integración de la evidencia
  con recepción, envío sin cambios y avisos automáticos.
- `test/data/local/drift/drift_sync_status_store_test.dart`: consulta reactiva real
  en SQLite en memoria; conflictos reportados, rechazos y aplicación fallida.
- `test/presentation/pages/pantalla_principal/server_connection_indicator_test.dart`:
  modo local, consulta de problemas, comprobación manual, ancho de 320 px y
  navegación denegada/permitida.

Sin cambios de esquema; no requiere regenerar Drift ni actualizar el ER.

## Resultado anterior (indicador y modal)

- `dart analyze`: sin incidencias.
- Suite enfocada en estado, orquestador, disponibilidad, consulta SQLite,
  indicador, menú, shell y navegación de Artículos: 52 pruebas aprobadas.
- `flutter test` completo: 3658 aprobadas, 41 omitidas y 1 fallo.
- El fallo es `segundo plano conserva asignación y exige reanudar antes de
  agregar`, en `physical_barcode_assignment_test.dart:756`: espera una línea y
  obtiene dos. Se reprodujo con el comando aislado siguiente. Ese recorrido monta
  `CajaScreen` directamente, sin el indicador, su controlador, monitor ni
  orquestador; no se amplió esta tarea al flujo de asignación de códigos.

```sh
flutter test test/presentation/pages/caja/physical_barcode_assignment_test.dart \
  --plain-name 'segundo plano conserva asignación y exige reanudar antes de agregar'
```

Las pruebas del indicador cubren además la respuesta tardía posterior a una
invalidación por desconexión y el repintado del detalle al caducar la comprobación.
No se ensayó en esta tarea contra un servidor físico.

## Pantalla de eventos pendientes (2026-12-07)

- «Por enviar» muestra los eventos `pending` por secuencia local. Cada fila
  permite consultar fecha, tipo, entidad, estados de entrega/aplicación y el
  contenido original. Las descripciones en español se construyen con los
  contratos tipados, con nombre, referencia y detalles disponibles de la
  operación. Los nombres internos quedan bajo «Detalles técnicos».
- «Requieren atención» incluye conflictos y rechazos, incluso reportados al
  servidor, y aplicación local fallida. Un evento pending/failed puede aparecer
  en ambas pestañas: son estados independientes.
- `SyncEventDependencies` comparte la lectura tipada de antecedentes con push.
  La consulta también considera los recursos `uses` de pedidos mediante
  `event_refs`. Muestra antecedentes conocidos que siguen sin confirmar; no
  acredita que un evento sin ellos sea elegible ni inventa una causa por evento
  a partir de un error del lote.
- Una fila con JSON o contrato inválido conserva el contenido y una advertencia
  de interpretación; no bloquea la consulta de los demás eventos.
- La consulta observa eventos y referencias locales; no aplica handlers, modifica
  estados ni inicia red. La lista se construye bajo demanda al desplazarse.
- La pantalla conserva la evidencia de recepción y muestra disponibilidad,
  mensaje/error global y próximo intento cuando el monitor lo informa. No hay
  historial durable de intentos ni diagnóstico de compatibilidad por evento.
- «Exportar diagnóstico» comparte JSON de metadatos y dependencias. No incluye
  payloads, usuario ni configuración del servidor. Incluye los motivos/error
  disponibles, que deben revisarse antes de compartir. `is_backup=false` evita
  confundirlo con un paquete de restauración.
- «Recuperación» es informativa: explica la necesidad de conservar un respaldo
  consistente antes de reinstalar y los límites del flujo de recuperación del
  servidor existente. No incorpora importación, replicación de eventos ni un
  respaldo nuevo para server_sync.

### Continuidad del monitor

Tras el recorrido de sincronización se vuelve a leer la cola. Si quedan eventos,
se programa otra vuelta con el backoff existente, incluso si health fue correcto
sin confirmaciones. La disponibilidad puede ser `available` y tener
`nextRetryAt`; eso no acredita estar sincronizado. El backoff se reinicia cuando
algún evento deja de estar pendiente, no solo por un health exitoso. Los lotes
restantes y sus dependencias se procesan en las vueltas siguientes sin cambiar
el límite ni las reglas de push/preflight/pull.

La suscripción de pendientes solicita otra comprobación inmediata solo cuando
aparecen identidades nuevas: actualizar un motivo o retirar filas no genera un
ciclo inmediato. Detener el monitor invalida recorridos tardíos para que no
rearmen su temporizador ni realtime. No se habilitan servicios de red en
standalone y no se cambian tablas, esquema, referencias ni estados de negocio.

### Verificación de la pantalla

- `sync_status_screen_test.dart`: lectura offline, dependencias, contenido,
  incidencias y actualización reactiva; exportación sin payload; exclusión de
  doble envío, ancho de 320 px y recuperación informativa.
- `server_connection_indicator_test.dart`: navegación del encabezado, barrera,
  restauración y caducidad del estado compartido.
- `menu_lateral_test.dart`: la entrada de sincronización respeta la barrera,
  cierra el drawer y restaura al regresar.
- `drift_sync_status_store_test.dart`: SQLite en memoria, orden y metadatos,
  dependencias que desaparecen al confirmarse, refs múltiples sin duplicar
  eventos y JSON inválido conservado sin modificar la bitácora.
- `sync_availability_monitor_test.dart`: continuación hasta vaciar la cola,
  backoff creciente sin avance, detención durante envío y actualización del
  mismo pendiente sin ciclo inmediato.

No se usó la base del usuario ni se acreditó la causa de su atasco contra el
servidor real. La nueva pantalla permite obtener esa evidencia.

### Resultado de esta entrega

- `dart analyze`: sin incidencias.
- Pruebas enfocadas finales de pantalla, indicador, menú y consulta Drift:
  24 aprobadas. Las 10 pruebas del monitor también pasan, incluidas las cuatro
  regresiones de continuidad/backoff y detención agregadas en esta entrega.
- `flutter test` completo: 3988 aprobadas, 42 omitidas y 1 fallo.
- El único fallo es el mismo caso previo documentado arriba:
  `segundo plano conserva asignación y exige reanudar antes de agregar`, en
  `physical_barcode_assignment_test.dart:756`; espera una línea y obtiene dos.
  Se reprodujo de forma aislada con el comando ya documentado. No se modificó
  ese flujo de Caja en esta tarea.

La exportación se verificó con el puerto de compartir simulado. No se ensayaron
el diálogo nativo de cada plataforma ni un servidor físico en esta entrega.

## Descripciones de negocio de las filas (2026-12-07)

`SyncQueueEntryDescription` sustituye la etiqueta que separaba los guiones del
nombre técnico del evento. Todos los tipos implementados tienen una acción en
español, incluidos los seis contratos de pedidos/recepción/orden de productos.
Un tipo desconocido muestra «Cambio de registro» con su referencia; conserva el
tipo y el JSON originales dentro del detalle técnico.

Cada fila incluye una referencia explícita a su entidad, distinta de la
secuencia «Cambio #». Los contratos aportan nombres de productos/variantes,
clientes, proveedores y categorías; ventas y movimientos financieros agregan
importes, método de pago y otros datos presentes en el evento. Los valores no
conocidos se mantienen como desconocidos: no se inventan nombres ni folios.

Para pedidos, el store consulta en grupo el historial de los pedidos afectados,
incluidos eventos entregados. Recorre la cadena exacta de `base_event_id` con
`SupplierOrderOperation` hasta encontrar el documento propio/antecedente. No usa
el último pedido o una edición posterior. `supplierOrderDocument` es únicamente
contexto de consulta, no forma parte del payload persistido ni del diagnóstico
exportado. La lectura no modifica filas ni inicia red.

Una cancelación puede mostrar, sin expandir: «Cancelar pedido a “Distribuidora
del Norte”», el identificador del pedido, total, partidas, productos con cantidades
y unidades históricas, y notas. La recepción distingue el total del pedido del
importe de su recepción. Cuando falta el antecedente o su contrato es inválido,
se conserva la fila con el identificador y se informa que no están disponibles
los datos del pedido. Un conjunto de IDs visitados evita ciclos de antecedentes.

Pruebas enfocadas: 13 aprobadas entre `sync_queue_entry_description_test.dart`,
`sync_status_screen_test.dart` y `drift_sync_status_store_test.dart`. Cubren
traducción incluso con JSON inválido, identificación de una cancelación sin
expandir a 320 px, selección del antecedente entregado frente a otra edición,
contexto ausente y su llegada posterior, ciclos y exclusión de nombres/notas del
pedido del diagnóstico exportado.

Resultado de esta ampliación: `dart analyze` sin incidencias; `flutter test`
completo con 3996 aprobadas, 42 omitidas y el mismo único fallo previo de
`physical_barcode_assignment_test.dart:756` (segundo plano, dos líneas en lugar
de una). No se alteró ese flujo de Caja ni el esquema de la base.
