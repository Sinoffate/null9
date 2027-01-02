/// The numbers in a version such as 1.20.3, at most four. Null if it is something else.
List<int>? versionNumbers(String version) =>
    RegExp(r'^\d{1,9}(\.\d{1,9}){0,3}$').hasMatch(version)
    ? [for (final part in version.split('.')) int.parse(part)]
    : null;

/// Whether [one] is newer than [other]. 1.2 is the same as 1.2.0.
bool isNewer(List<int> one, List<int> other) {
  for (var i = 0; i < 4; i++) {
    final difference =
        (one.elementAtOrNull(i) ?? 0) - (other.elementAtOrNull(i) ?? 0);
    if (difference != 0) return difference > 0;
  }
  return false;
}
