import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _StatusNative = Pointer<Utf8> Function();
typedef _CanLoadNative = Int32 Function(Pointer<Utf8>);
typedef _CpuSupportsSme2Native = Int32 Function();
typedef _SetSme2EnabledNative = Void Function(Int32);
typedef _InitNative = Int32 Function(Pointer<Utf8>);
typedef _StartLoadNative = Int32 Function(Pointer<Utf8>);
typedef _LoadStateNative = Int32 Function();
typedef _GenerateNative = Pointer<Utf8> Function(Pointer<Utf8>, Int32);
typedef _StartGenerateNative = Int32 Function(Pointer<Utf8>, Int32);
typedef _GenerationStateNative = Int32 Function();
typedef _GenerationActiveNative = Int32 Function();
typedef _GenerationOutputNative = Pointer<Utf8> Function();
typedef _VoidNative = Void Function();
typedef _FreeStringNative = Void Function(Pointer<Utf8>);

typedef _StatusDart = Pointer<Utf8> Function();
typedef _CanLoadDart = int Function(Pointer<Utf8>);
typedef _CpuSupportsSme2Dart = int Function();
typedef _SetSme2EnabledDart = void Function(int);
typedef _InitDart = int Function(Pointer<Utf8>);
typedef _StartLoadDart = int Function(Pointer<Utf8>);
typedef _LoadStateDart = int Function();
typedef _GenerateDart = Pointer<Utf8> Function(Pointer<Utf8>, int);
typedef _StartGenerateDart = int Function(Pointer<Utf8>, int);
typedef _GenerationStateDart = int Function();
typedef _GenerationActiveDart = int Function();
typedef _GenerationOutputDart = Pointer<Utf8> Function();
typedef _VoidDart = void Function();
typedef _FreeStringDart = void Function(Pointer<Utf8>);

class NativeAgentRuntime {
  NativeAgentRuntime._(this._library)
    : _status = _library.lookupFunction<_StatusNative, _StatusDart>(
        'quant_agent_runtime_status',
      ),
      _canLoad = _library.lookupFunction<_CanLoadNative, _CanLoadDart>(
        'quant_agent_can_load_model',
      ),
      _cpuSupportsSme2 = _library
          .lookupFunction<_CpuSupportsSme2Native, _CpuSupportsSme2Dart>(
            'quant_agent_cpu_supports_sme2',
          ),
      _setSme2Enabled = _library
          .lookupFunction<_SetSme2EnabledNative, _SetSme2EnabledDart>(
            'quant_agent_set_sme2_enabled',
          ),
      _init = _library.lookupFunction<_InitNative, _InitDart>(
        'quant_agent_init',
      ),
      _startLoad = _library.lookupFunction<_StartLoadNative, _StartLoadDart>(
        'quant_agent_start_load',
      ),
      _loadState = _library.lookupFunction<_LoadStateNative, _LoadStateDart>(
        'quant_agent_load_state',
      ),
      _generate = _library.lookupFunction<_GenerateNative, _GenerateDart>(
        'quant_agent_generate',
      ),
      _startGenerate = _library
          .lookupFunction<_StartGenerateNative, _StartGenerateDart>(
            'quant_agent_start_generate',
          ),
      _generationState = _library
          .lookupFunction<_GenerationStateNative, _GenerationStateDart>(
            'quant_agent_generation_state',
          ),
      _generationActive = _library
          .lookupFunction<_GenerationActiveNative, _GenerationActiveDart>(
            'quant_agent_generation_active',
          ),
      _generationOutput = _library
          .lookupFunction<_GenerationOutputNative, _GenerationOutputDart>(
            'quant_agent_generation_output',
          ),
      _stop = _library.lookupFunction<_VoidNative, _VoidDart>(
        'quant_agent_stop',
      ),
      _release = _library.lookupFunction<_VoidNative, _VoidDart>(
        'quant_agent_release',
      ),
      _freeString = _library.lookupFunction<_FreeStringNative, _FreeStringDart>(
        'quant_agent_free_string',
      );

  factory NativeAgentRuntime.load() {
    if (Platform.isWindows) {
      return NativeAgentRuntime._(
        DynamicLibrary.open('quant_agent_runtime.dll'),
      );
    }
    if (Platform.isAndroid) {
      return NativeAgentRuntime._(
        DynamicLibrary.open('libquant_agent_runtime.so'),
      );
    }
    if (Platform.isIOS || Platform.isMacOS) {
      return NativeAgentRuntime._(DynamicLibrary.process());
    }
    throw UnsupportedError('当前平台暂未接入本地 Agent 运行时。');
  }

  // Keep the dynamic library alive for the lifetime of the wrapper.
  final DynamicLibrary _library;
  final _StatusDart _status;
  final _CanLoadDart _canLoad;
  final _CpuSupportsSme2Dart _cpuSupportsSme2;
  final _SetSme2EnabledDart _setSme2Enabled;
  final _InitDart _init;
  final _StartLoadDart _startLoad;
  final _LoadStateDart _loadState;
  final _GenerateDart _generate;
  final _StartGenerateDart _startGenerate;
  final _GenerationStateDart _generationState;
  final _GenerationActiveDart _generationActive;
  final _GenerationOutputDart _generationOutput;
  final _VoidDart _stop;
  final _VoidDart _release;
  final _FreeStringDart _freeString;

  String status() {
    _library.providesSymbol('quant_agent_runtime_status');
    return _readNativeString(_status());
  }

  bool canLoadModel(String modelDir) {
    final pointer = modelDir.toNativeUtf8();
    try {
      return _canLoad(pointer) == 1;
    } finally {
      malloc.free(pointer);
    }
  }

  bool cpuSupportsSme2() {
    return _cpuSupportsSme2() == 1;
  }

  void setSme2Enabled(bool enabled) {
    _setSme2Enabled(enabled ? 1 : 0);
  }

  bool init(String modelDir) {
    final pointer = modelDir.toNativeUtf8();
    try {
      return _init(pointer) == 1;
    } finally {
      malloc.free(pointer);
    }
  }

  bool startLoad(String modelDir) {
    final pointer = modelDir.toNativeUtf8();
    try {
      return _startLoad(pointer) == 1;
    } finally {
      malloc.free(pointer);
    }
  }

  NativeModelLoadState loadState() {
    return NativeModelLoadState.fromCode(_loadState());
  }

  String generate(String prompt, int maxNewTokens) {
    final pointer = prompt.toNativeUtf8();
    try {
      return _readNativeString(_generate(pointer, maxNewTokens));
    } finally {
      malloc.free(pointer);
    }
  }

  bool startGenerate(String prompt, int maxNewTokens) {
    final pointer = prompt.toNativeUtf8();
    try {
      return _startGenerate(pointer, maxNewTokens) == 1;
    } finally {
      malloc.free(pointer);
    }
  }

  NativeGenerationState generationState() {
    return NativeGenerationState.fromCode(_generationState());
  }

  bool generationActive() {
    return _generationActive() == 1;
  }

  String generationOutput() {
    return _readNativeString(_generationOutput());
  }

  void stop() => _stop();

  void release() => _release();

  String _readNativeString(Pointer<Utf8> pointer) {
    if (pointer == nullptr) {
      return '';
    }
    try {
      final bytes = <int>[];
      var offset = 0;
      final raw = pointer.cast<Uint8>();
      while (true) {
        final byte = raw[offset];
        if (byte == 0) {
          break;
        }
        bytes.add(byte);
        offset += 1;
      }
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      _freeString(pointer);
    }
  }
}

enum NativeModelLoadState {
  idle,
  loading,
  ready,
  error;

  static NativeModelLoadState fromCode(int code) {
    return switch (code) {
      1 => NativeModelLoadState.loading,
      2 => NativeModelLoadState.ready,
      3 => NativeModelLoadState.error,
      _ => NativeModelLoadState.idle,
    };
  }
}

enum NativeGenerationState {
  idle,
  generating,
  finished,
  error,
  stopped;

  static NativeGenerationState fromCode(int code) {
    return switch (code) {
      1 => NativeGenerationState.generating,
      2 => NativeGenerationState.finished,
      3 => NativeGenerationState.error,
      4 => NativeGenerationState.stopped,
      _ => NativeGenerationState.idle,
    };
  }
}
