/// True when compiled as a product (release / AOT) build.
///
/// This is a compile-time constant, so code guarded by `if (!kProductBuild)`
/// is removed from AOT binaries. It does not depend on Flutter, so adapters
/// that are used without the Flutter integration are guarded too.
const bool kProductBuild = bool.fromEnvironment('dart.vm.product');
