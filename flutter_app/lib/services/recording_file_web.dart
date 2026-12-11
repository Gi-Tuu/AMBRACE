import 'dart:typed_data';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:web/web.dart' as web;

// record_web returns the captured blob URL from stop(), independent of this name.
String recordingPath() => 'voice.wav';
Future<Uint8List> readRecording(String path) => XFile(path).readAsBytes();
Future<void> releaseRecording(String path) async {
  if (path.startsWith('blob:')) web.URL.revokeObjectURL(path);
}
