/// Validation for developer-supplied labels (trace names, kinds, aliases).
///
/// Labels must be short code constants such as `feed.load`. Anything else
/// (spaces, quotes, slashes as in file paths, very long text) is replaced, because it might have been
/// built from user data.
library;

final RegExp _labelPattern = RegExp(r'^[A-Za-z0-9_.:\-]{1,96}$');

/// Replacement used when a label is rejected.
const String invalidLabel = 'invalid-label';

/// Whether [value] is an acceptable label.
bool isSafeLabel(String value) => _labelPattern.hasMatch(value);
