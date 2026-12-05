import 'package:intl/intl.dart';

DateTime? parseVehicleRegistrationDate(String value) {
  final text = value.trim();
  final format = switch (text) {
    _ when RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) => 'yyyy-MM-dd',
    _ when RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(text) => 'dd/MM/yyyy',
    _ => null,
  };
  if (format == null) return null;
  return DateFormat(format).tryParseStrict(text);
}
