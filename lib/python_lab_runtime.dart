import 'package:flutter/services.dart';

class PythonLabResult {
  const PythonLabResult({
    required this.ok,
    required this.stdout,
    required this.stderr,
    required this.workdir,
  });

  factory PythonLabResult.fromMap(Map<dynamic, dynamic> map) {
    return PythonLabResult(
      ok: map['ok'] == true,
      stdout: map['stdout']?.toString() ?? '',
      stderr: map['stderr']?.toString() ?? '',
      workdir: map['workdir']?.toString() ?? '',
    );
  }

  final bool ok;
  final String stdout;
  final String stderr;
  final String workdir;
}

class PythonLabMemoryStatus {
  const PythonLabMemoryStatus({
    required this.availableBytes,
    required this.totalBytes,
  });

  factory PythonLabMemoryStatus.fromMap(Map<dynamic, dynamic> map) {
    return PythonLabMemoryStatus(
      availableBytes: map['availableBytes'] as int? ?? 0,
      totalBytes: map['totalBytes'] as int? ?? 0,
    );
  }

  final int availableBytes;
  final int totalBytes;
}

class PythonLabFile {
  const PythonLabFile({
    required this.name,
    required this.path,
    required this.length,
    required this.modifiedAt,
  });

  factory PythonLabFile.fromMap(Map<dynamic, dynamic> map) {
    return PythonLabFile(
      name: map['name']?.toString() ?? '',
      path: map['path']?.toString() ?? '',
      length: map['length'] as int? ?? 0,
      modifiedAt: map['modifiedAt'] as int? ?? 0,
    );
  }

  final String name;
  final String path;
  final int length;
  final int modifiedAt;
}

class PythonLabRuntime {
  static const MethodChannel _channel = MethodChannel('quantclass/python_lab');

  Future<PythonLabResult> run(String code, {int timeoutSeconds = 20}) async {
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'runPython',
      <String, Object>{'code': code, 'timeoutSeconds': timeoutSeconds},
    );
    return PythonLabResult.fromMap(raw ?? const <dynamic, dynamic>{});
  }

  Future<void> stop() async {
    await _channel.invokeMethod<void>('stopPython');
  }

  Future<PythonLabMemoryStatus> memoryStatus() async {
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'memoryStatus',
    );
    return PythonLabMemoryStatus.fromMap(raw ?? const <dynamic, dynamic>{});
  }

  Future<List<PythonLabFile>> listFiles() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('listFiles');
    return (raw ?? const <dynamic>[])
        .whereType<Map<dynamic, dynamic>>()
        .map(PythonLabFile.fromMap)
        .toList();
  }

  Future<String> readTextFile(String path) async {
    return await _channel.invokeMethod<String>('readTextFile', <String, Object>{
          'path': path,
        }) ??
        '';
  }
}
