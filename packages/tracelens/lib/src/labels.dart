/// Validation for developer-supplied labels (trace names, kinds, aliases).
///
/// Labels must be short code constants such as `feed.load`. Anything else
/// (spaces, quotes, slashes as in file paths, very long text) is replaced, because it might have been
/// built from user data.
library;

final RegExp _labelPattern = RegExp(r'^[A-Za-z0-9_.:\-]{1,96}$');

/// Replacement used when a label is rejected.
const String invalidLabel = 'invalid-label';

// Labels are code constants, so the same few strings are checked on every
// call. Accepted labels are remembered (bounded), which skips the regex on the
// hot path. Only strings that already passed validation are stored.
const int _maxKnownLabels = 4096;
final Set<String> _knownSafe = <String>{};

/// Whether [value] is an acceptable label.
bool isSafeLabel(String value) {
  if (_knownSafe.contains(value)) return true;
  if (!_labelPattern.hasMatch(value)) return false;
  if (_knownSafe.length < _maxKnownLabels) _knownSafe.add(value);
  return true;
}
