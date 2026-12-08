class CustomerCard {
  const CustomerCard({
    required this.id,
    required this.code,
    required this.position,
  });
  final String id, code;
  final int position;
  Map<String, Object?> toJson() => {
    'id': id,
    'code': code,
    'position': position,
  };
}
