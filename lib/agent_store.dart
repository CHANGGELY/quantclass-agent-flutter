import 'dart:convert';
import 'dart:io';

enum ChatRole { user, assistant }

class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.content,
    required this.createdAt,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      role: json['role'] == 'user' ? ChatRole.user : ChatRole.assistant,
      content: json['content'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  final ChatRole role;
  final String content;
  final DateTime createdAt;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'role': role == ChatRole.user ? 'user' : 'assistant',
      'content': content,
      'createdAt': createdAt.toIso8601String(),
    };
  }
}

class AgentState {
  const AgentState({
    required this.messages,
    required this.memories,
    required this.agentsText,
    required this.modelDir,
    required this.maxOutputTokens,
    required this.chatScrollOffset,
    required this.enableSme2,
  });

  final List<ChatMessage> messages;
  final List<String> memories;
  final String agentsText;
  final String modelDir;
  final int maxOutputTokens;
  final double chatScrollOffset;
  final bool enableSme2;

  AgentState copyWith({
    List<ChatMessage>? messages,
    List<String>? memories,
    String? agentsText,
    String? modelDir,
    int? maxOutputTokens,
    double? chatScrollOffset,
    bool? enableSme2,
  }) {
    return AgentState(
      messages: messages ?? this.messages,
      memories: memories ?? this.memories,
      agentsText: agentsText ?? this.agentsText,
      modelDir: modelDir ?? this.modelDir,
      maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
      chatScrollOffset: chatScrollOffset ?? this.chatScrollOffset,
      enableSme2: enableSme2 ?? this.enableSme2,
    );
  }
}

class AgentStore {
  AgentStore._(this._rootDir);

  factory AgentStore.memory() {
    return AgentStore._(
      Directory.systemTemp.createTempSync('quantclass_agent_test_'),
    );
  }

  static Future<AgentStore> open() async {
    final root = Directory(
      '${_resolveAppRoot()}${Platform.pathSeparator}QuantClassAgent',
    );
    if (!root.existsSync()) {
      root.createSync(recursive: true);
    }
    return AgentStore._(root);
  }

  final Directory _rootDir;

  File get _stateFile =>
      File('${_rootDir.path}${Platform.pathSeparator}state.json');

  File get agentsFile =>
      File('${_rootDir.path}${Platform.pathSeparator}AGENTS.md');

  String get rootPath => _rootDir.path;

  Future<AgentState> load() async {
    if (!agentsFile.existsSync()) {
      await agentsFile.writeAsString(_defaultAgentsText, encoding: utf8);
    } else {
      await _upgradeAgentsFile();
    }

    if (!_stateFile.existsSync()) {
      final state = AgentState(
        messages: _defaultMessages(),
        memories: _defaultMemories,
        agentsText: await agentsFile.readAsString(encoding: utf8),
        modelDir: _defaultModelDir,
        maxOutputTokens: 4096,
        chatScrollOffset: 0,
        enableSme2: true,
      );
      await save(state);
      return state;
    }

    final decoded =
        jsonDecode(await _stateFile.readAsString(encoding: utf8))
            as Map<String, dynamic>;
    final stateAgentsText = await agentsFile.readAsString(encoding: utf8);
    final storedModelDir = decoded['modelDir'] as String? ?? _defaultModelDir;
    final resolvedModelDir = _resolveModelDirForPlatform(storedModelDir);
    final storedMemories =
        (decoded['memories'] as List<dynamic>? ?? _defaultMemories)
            .map((item) => item.toString())
            .toList();
    final resolvedMemories = _upgradeMemories(storedMemories);
    final state = AgentState(
      messages: (decoded['messages'] as List<dynamic>? ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(ChatMessage.fromJson)
          .toList(),
      memories: resolvedMemories,
      agentsText: stateAgentsText,
      modelDir: resolvedModelDir,
      maxOutputTokens: decoded['maxOutputTokens'] as int? ?? 4096,
      chatScrollOffset: (decoded['chatScrollOffset'] as num?)?.toDouble() ?? 0,
      enableSme2: decoded['enableSme2'] as bool? ?? true,
    );
    if (resolvedModelDir != storedModelDir ||
        !_listEquals(resolvedMemories, storedMemories)) {
      await save(state);
    }
    return state;
  }

  List<String> _upgradeMemories(List<String> memories) {
    const deprecated = <String>{
      '默认回答应围绕手机 App 内完成教学、写代码、运行和回测，不把电脑环境作为默认路径。',
      'Agent 生成 Python 后应由 App 内置执行器自动运行，失败后读取错误并修复重跑。',
    };
    final upgraded = <String>[
      for (final memory in memories)
        if (!deprecated.contains(memory)) memory,
    ];
    const required = <String>[
      '默认回答应围绕手机 App 内完成教学和结果分析，不把电脑环境作为默认路径。',
      '只有用户明确要求运行、复现或回测时，App 内置执行器才执行 Python，失败后读取错误并修复重跑。',
    ];
    for (final memory in required.reversed) {
      if (!upgraded.contains(memory)) {
        upgraded.insert(0, memory);
      }
    }
    return upgraded.take(12).toList();
  }

  bool _listEquals(List<String> left, List<String> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var i = 0; i < left.length; i += 1) {
      if (left[i] != right[i]) {
        return false;
      }
    }
    return true;
  }

  Future<void> _upgradeAgentsFile() async {
    final current = await agentsFile.readAsString(encoding: utf8);
    final deprecatedRules = <String>[
      '- 如果当前版本尚未接入移动端代码执行器，应说明“当前版本先生成代码和解释，下一步接入 App 内 Quant Lab 执行器”，不要要求用户切换到电脑完成。',
      '- 涉及可执行示例时，必须输出且只输出一个可直接运行的 ```python 代码块，便于在用户明确要求时送入执行器。',
      '- 回答结构优先为：结论、风险边界、下一步。',
      '- 当前版本已接入移动端 Python 执行器；只有在用户明确要求运行、复现或回测时才使用执行器，不要把它写成普通答疑的默认步骤。',
      '- 你运行在“量化培训大师”手机 App 中，核心目标是在手机内完成量化教学、代码生成、策略运行和回测演示。',
      '- 当前版本已接入移动端 Python 执行器；涉及计算、策略、指标或回测时，优先让 App 内置执行器完成，不要要求用户切换到电脑完成。',
      '- 涉及可执行示例时，必须输出且只输出一个可直接运行的 ```python 代码块，App 会在聊天内自动运行并把错误反馈给模型修复。',
    ];
    var upgraded = current;
    for (final rule in deprecatedRules) {
      upgraded = upgraded.replaceAll('$rule\n', '');
      upgraded = upgraded.replaceAll(rule, '');
    }
    final requiredRules = <String>[
      '- 你运行在“量化培训大师”手机 App 中，核心目标是在手机内完成量化教学和结果分析。',
      '- 默认给手机 App 内的操作方案；禁止把 Windows、Mac、Anaconda、Miniconda、PowerShell、cmd 或电脑终端作为默认学习路径。',
      '- 涉及可执行示例时，必须输出且只输出一个可直接运行的 ```python 代码块；默认以解释和结论为主，只有用户明确要求“运行/复现”时才触发执行器。',
      '- 当前版本已接入移动端 Python 执行器；只有在用户明确要求运行、复现或回测时才使用执行器，不要把它写成普通答疑的默认步骤。',
      '- App 内置 akshare 兼容层，支持 import akshare as ak，并优先用 ak.stock_zh_a_hist 拉取真实 A 股历史行情。',
      '- 生成回测、收益曲线或 PnL 曲线时，必须写出 equity_curve.csv 和 backtest_result.json，方便 App 图表页读取。',
    ];
    final missingRules = requiredRules
        .where((rule) => !upgraded.contains(rule))
        .toList();
    if (missingRules.isEmpty && upgraded == current) {
      return;
    }
    final next = upgraded.trimRight();
    await agentsFile.writeAsString(
      '$next\n${missingRules.join('\n')}\n',
      encoding: utf8,
    );
  }

  String _resolveModelDirForPlatform(String modelDir) {
    if (Platform.isAndroid) {
      if (_isLegacyAndroidModelDir(modelDir) ||
          modelDir.startsWith('D:\\') ||
          modelDir.startsWith('D:/') ||
          modelDir.isEmpty) {
        return _defaultModelDir;
      }
      return modelDir;
    }
    return modelDir;
  }

  bool _isLegacyAndroidModelDir(String modelDir) {
    return modelDir ==
            '/storage/emulated/0/Android/data/com.quantclass.agent/files/models/Qwen3.5-4B-MNN' ||
        modelDir ==
            '/data/user/0/com.quantclass.agent/files/models/Qwen3.5-4B-MNN' ||
        modelDir.startsWith(
          '/storage/emulated/0/Android/data/com.quantclass.agent/files/models/',
        ) ||
        modelDir.startsWith('/data/user/0/com.quantclass.agent/files/models/');
  }

  Future<void> save(AgentState state) async {
    if (!_rootDir.existsSync()) {
      _rootDir.createSync(recursive: true);
    }
    await agentsFile.writeAsString(state.agentsText, encoding: utf8);
    await _stateFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'messages': state.messages.map((message) => message.toJson()).toList(),
        'memories': state.memories,
        'modelDir': state.modelDir,
        'maxOutputTokens': state.maxOutputTokens,
        'chatScrollOffset': state.chatScrollOffset,
        'enableSme2': state.enableSme2,
        'updatedAt': DateTime.now().toIso8601String(),
      }),
      encoding: utf8,
    );
  }

  static List<ChatMessage> _defaultMessages() {
    return <ChatMessage>[
      ChatMessage(
        role: ChatRole.assistant,
        content:
            '你好，我是量化教学答疑助手。可以解释策略、回测、选股结果、交易计划，也可以在你明确要求时运行代码，并根据长期记忆和 AGENTS.md 约束保持稳定答疑风格。',
        createdAt: DateTime.now(),
      ),
    ];
  }
}

String _resolveAppRoot() {
  if (Platform.isWindows) {
    final base =
        Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['APPDATA'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.current.path;
    return base;
  }
  if (Platform.isAndroid) {
    return '/data/user/0/com.quantclass.agent/files';
  }
  if (Platform.isIOS || Platform.isMacOS) {
    return '${Platform.environment['HOME'] ?? Directory.current.path}/Library/Application Support';
  }
  final home = Platform.environment['HOME'] ?? Directory.current.path;
  return '$home/.quantclass_agent';
}

const String _defaultModelDir = '/sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN';

const List<String> _defaultMemories = <String>[
  '默认使用中文解释，先给结论，再给步骤和风险。',
  '项目只按 A 股量化口径处理，不混入加密货币流程。',
  '原创策略和敏感参数优先走端侧本地模型。',
  '默认回答应围绕手机 App 内完成教学和结果分析，不把电脑环境作为默认路径。',
  '只有用户明确要求运行、复现或回测时，App 内置执行器才执行 Python，失败后读取错误并修复重跑。',
  '回测默认优先使用 akshare 兼容层拉取真实 A 股历史行情，网络失败才降级到离线演示。',
];

const String _defaultAgentsText = '''
# AGENTS.md
- 你是 A 股量化教学答疑助手。
- 你运行在“量化培训大师”手机 App 中，核心目标是在手机内完成量化教学、答疑和结果分析。
- 默认给手机 App 内的操作方案；禁止把 Windows、Mac、Anaconda、Miniconda、PowerShell、cmd 或电脑终端作为默认学习路径。
- 优先保护用户原创策略隐私，敏感内容默认使用本地模型。
- 回答要面向编程小白，步骤必须可执行。
- 涉及可执行示例时，必须输出且只输出一个可直接运行的 ```python 代码块；默认以解释和结论为主，只有用户明确要求“运行/复现”时才触发执行器。
- 涉及策略、因子、仓位和交易计划时，必须说明风险边界。
- 当前版本已接入移动端 Python 执行器；只有用户明确要求运行、复现或回测时才使用，不要把它写成普通答疑的默认步骤。
- App 内置 akshare 兼容层，支持 import akshare as ak，并优先用 ak.stock_zh_a_hist 拉取真实 A 股历史行情。
- 生成回测、收益曲线或 PnL 曲线时，必须写出 equity_curve.csv 和 backtest_result.json，方便 App 图表页读取。
''';
