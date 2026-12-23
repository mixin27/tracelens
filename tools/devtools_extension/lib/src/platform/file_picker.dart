import 'file_picker_stub.dart'
    if (dart.library.js_interop) 'file_picker_web.dart'
    as impl;

/// A file chosen by the user.
typedef PickedFile = ({String name, List<int> bytes});

/// Opens a file chooser for `.tracelens.json` files.
typedef FilePicker = Future<PickedFile?> Function();

/// The platform file picker (browser file input on web, none elsewhere).
const FilePicker platformFilePicker = impl.pickSessionFile;
