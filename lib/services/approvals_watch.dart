// The owner's phone notification for field-app entries waiting for approval.
// Android only; a no-op on the website. See approvals_watch_native.dart.
export 'approvals_watch_stub.dart' if (dart.library.io) 'approvals_watch_native.dart';
