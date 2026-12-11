import 'dart:io';
import 'dart:typed_data';
import 'voice_call_recorder.dart' show newVoiceRecPath;

String recordingPath() => newVoiceRecPath(Directory.systemTemp.path);
Future<Uint8List> readRecording(String path) => File(path).readAsBytes();
Future<void> releaseRecording(String path) async {
  final file = File(path);
  if (await file.exists()) await file.delete();
}
