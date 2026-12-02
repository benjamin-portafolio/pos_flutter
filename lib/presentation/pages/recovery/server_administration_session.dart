/// Acceso validado al destino, conservado solo durante la visita al panel.
/// Nunca se persiste ni se comparte con la configuración de sincronización.
class ServerAdministrationSession {
  const ServerAdministrationSession({
    required this.destination,
    required this.credential,
  });

  final String destination;
  final String credential;
}
