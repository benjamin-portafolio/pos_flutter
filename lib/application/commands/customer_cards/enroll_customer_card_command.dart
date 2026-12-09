class EnrollCustomerCardCommand {
  const EnrollCustomerCardCommand({
    required this.code,
    required this.nombre,
    this.telefono,
  });
  final String code, nombre;
  final String? telefono;
}
