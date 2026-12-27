import 'dart:convert';

/// PostgreSQL COLLATE C compares UTF-8 bytes, unlike UTF-16 String.compareTo.
int compareDeviceIds(String a, String b) {
  final left = utf8.encode(a), right = utf8.encode(b);
  for (var i = 0; i < left.length && i < right.length; i++) {
    final diff = left[i] - right[i];
    if (diff != 0) return diff;
  }
  return left.length - right.length;
}
