import 'package:bg_camera/bg_camera.dart';

/// What the user chose in the photo preview; closing it returns null and
/// keeps the photo.
sealed class PhotoDecision {
  const PhotoDecision();
}

/// Remove [photo] and its files (the caller deletes them).
final class DeletePhoto extends PhotoDecision {
  const DeletePhoto(this.photo);

  final CapturedPhoto photo;
}
