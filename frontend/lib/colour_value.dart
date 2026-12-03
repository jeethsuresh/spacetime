/// Opaque RGB colours are shared with CalDAV and the calendar API.
String? normalizedColour(String? value) {
  if (value == null) return null;
  final hex = value.trim().replaceFirst(RegExp(r'^#'), '');
  return RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)
      ? '#${hex.toUpperCase()}'
      : null;
}
