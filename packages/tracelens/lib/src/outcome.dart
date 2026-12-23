/// How a recorded operation finished.
enum Outcome {
  /// Completed normally.
  ok,

  /// Completed with an error. Only the error's type name is recorded.
  error,

  /// Abandoned before completion (for example a canceled subscription).
  cancelled;

  /// Parses the JSON name, or returns null when unknown.
  static Outcome? tryParse(String? name) {
    for (final o in values) {
      if (o.name == name) return o;
    }
    return null;
  }
}
