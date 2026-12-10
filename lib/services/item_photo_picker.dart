import 'package:image_picker/image_picker.dart';

import 'item_register.dart';

/// Takes a photo (camera) or picks one (gallery / a file on the website).
/// Null when the user backs out. Screens take this as a parameter so tests
/// can hand in a fake.
typedef ItemPhotoPicker = Future<ItemPhoto?> Function({required bool camera});

/// Scaled to 1600 px and re-compressed: a phone photo of a tyre sidewall
/// stays readable at a few hundred KB, and sends on a weak signal.
Future<ItemPhoto?> pickItemPhoto({required bool camera}) async {
  final x = await ImagePicker().pickImage(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 72,
  );
  if (x == null) return null;
  final bytes = await x.readAsBytes();
  final mime = x.mimeType ?? '';
  final name = x.name.toLowerCase();
  final ext = mime.endsWith('png') || name.endsWith('.png')
      ? 'png'
      : mime.endsWith('webp') || name.endsWith('.webp')
          ? 'webp'
          : 'jpg';
  return ItemPhoto(bytes, ext);
}
