import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import 'agent_store.dart';
import 'executor_policy.dart';
import 'native_agent_runtime.dart';
import 'python_lab_runtime.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await AgentStore.open();
  final initialState = await store.load();
  runApp(QuantClassAgentApp(store: store, initialState: initialState));
}

class QuantClassAgentApp extends StatelessWidget {
  const QuantClassAgentApp({
    super.key,
    required this.store,
    required this.initialState,
  });

  final AgentStore store;
  final AgentState initialState;

  @override
  Widget build(BuildContext context) {
    const surface = Color(0xFFF5F7F4);
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0F766E),
      brightness: Brightness.light,
      surface: surface,
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '量化培训大师',
      theme: ThemeData(
        colorScheme: scheme,
        scaffoldBackgroundColor: surface,
        useMaterial3: true,
      ),
      home: AssistantHomePage(store: store, initialState: initialState),
    );
  }
}

class AssistantHomePage extends StatefulWidget {
  const AssistantHomePage({
    super.key,
    required this.store,
    required this.initialState,
  });

  final AgentStore store;
  final AgentState initialState;

  @override
  State<AssistantHomePage> createState() => _AssistantHomePageState();
}

class _AssistantHomePageState extends State<AssistantHomePage> {
  late AgentStore _store;
  late AgentState _state;
  final TextEditingController _inputController = TextEditingController();
  final TextEditingController _agentsController = TextEditingController();
  final TextEditingController _modelDirController = TextEditingController();
  final TextEditingController _memoryController = TextEditingController();
  final TextEditingController _maxTokensController = TextEditingController();
  final TextEditingController _pythonCodeController = TextEditingController();
  final ScrollController _messageScrollController = ScrollController();

  bool _isGenerating = false;
  bool _isModelLoading = false;
  bool _isMemoryUpdating = false;
  bool _isPythonRunning = false;
  bool _isAgentLoopRunning = false;
  bool _stopAgentLoopRequested = false;
  bool _modelReady = false;
  bool _restoreScrollPending = true;
  bool _wasNearBottomBeforeAppend = true;
  bool _showJumpToBottom = false;
  String? _lastGeneratedCode;
  Timer? _loadPollTimer;
  Timer? _generationPollTimer;
  Timer? _scrollSaveDebounce;
  NativeAgentRuntime? _runtime;
  final PythonLabRuntime _pythonLab = PythonLabRuntime();
  String _runtimeMessage = '正在加载本地状态...';
  String _pythonLabOutput = '内置 Python 执行器已就绪。默认只在用户明确要求运行/复现时执行，也可在调试入口手动运行。';

  @override
  void initState() {
    super.initState();
    _store = widget.store;
    _state = widget.initialState;
    _agentsController.text = _state.agentsText;
    _modelDirController.text = _state.modelDir;
    _maxTokensController.text = _state.maxOutputTokens.toString();
    _runtimeMessage = '本地状态已加载。默认采用手动启动模型，平时不占用 4B 模型内存。';
    _messageScrollController.addListener(_handleMessageScroll);
    _restoreMessageScrollPosition();
  }

  @override
  void dispose() {
    _inputController.dispose();
    _agentsController.dispose();
    _modelDirController.dispose();
    _memoryController.dispose();
    _maxTokensController.dispose();
    _pythonCodeController.dispose();
    _messageScrollController.removeListener(_handleMessageScroll);
    _messageScrollController.dispose();
    _loadPollTimer?.cancel();
    _generationPollTimer?.cancel();
    _scrollSaveDebounce?.cancel();
    _runtime?.release();
    super.dispose();
  }

  Future<void> _persistState({
    List<ChatMessage>? messages,
    List<String>? memories,
    String? agentsText,
    String? modelDir,
    int? maxOutputTokens,
    double? chatScrollOffset,
    bool? enableSme2,
  }) async {
    final current = _state;
    final next = current.copyWith(
      messages: messages ?? current.messages,
      memories: memories ?? current.memories,
      agentsText: agentsText ?? current.agentsText,
      modelDir: modelDir ?? current.modelDir,
      maxOutputTokens: maxOutputTokens ?? current.maxOutputTokens,
      chatScrollOffset: chatScrollOffset ?? current.chatScrollOffset,
      enableSme2: enableSme2 ?? current.enableSme2,
    );
    if (mounted) {
      setState(() {
        _state = next;
      });
    } else {
      _state = next;
    }
    await _store.save(next);
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final isWideScreen = MediaQuery.sizeOf(context).width >= 980;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: isWideScreen
          ? AppBar(
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.white,
              title: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('量化培训大师', style: TextStyle(fontWeight: FontWeight.w800)),
                  Text(
                    'Flutter + C++ FFI 跨平台主线',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
              actions: [
                _Pill(
                  text: _modelReady ? '模型已启动' : '未启动',
                  healthy: _modelReady,
                ),
                const SizedBox(width: 12),
              ],
            )
          : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 980;
          final main = _buildMainPanel(context, state);
          final side = _buildSidePanel(context, state);
          if (isWide) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: main),
                  const SizedBox(width: 12),
                  SizedBox(width: 360, child: side),
                ],
              ),
            );
          }
          return _buildMobileWorkspace(context, state);
        },
      ),
    );
  }

  Widget _buildMobileWorkspace(BuildContext context, AgentState state) {
    return SafeArea(
      child: Column(
        children: [
          _MobileTopBar(
            modelReady: _modelReady,
            isLoading: _isModelLoading,
            isGenerating: _isGenerating,
            isPythonRunning: _isPythonRunning || _isAgentLoopRunning,
            isMemoryUpdating: _isMemoryUpdating,
            runtimeMessage: _runtimeMessage,
            onStart: _startModel,
            onCharts: _openResultsPage,
            onSettings: _openSettingsSheet,
          ),
          Expanded(child: _buildMobileChatPage(state)),
        ],
      ),
    );
  }

  Widget _buildMobileChatPage(AgentState state) {
    return Column(
      key: const ValueKey('mobile-chat'),
      children: [
        Expanded(child: _buildMobileMessages(state)),
        if (_lastGeneratedCode != null ||
            _isPythonRunning ||
            _isAgentLoopRunning)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFFAF6),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFB7E4D5)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_awesome,
                    size: 18,
                    color: Color(0xFF0F766E),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '已接入内置执行器：默认不自动执行。只有用户明确要求运行/复现时，才会调用执行器，避免低内存设备被额外计算拖慢。',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF0F766E),
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: (_isPythonRunning || _isAgentLoopRunning)
                        ? null
                        : _runLastCodeFromChat,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F766E),
                      side: const BorderSide(color: Color(0xFF0F766E)),
                    ),
                    child: Text(
                      (_isPythonRunning || _isAgentLoopRunning) ? '运行中' : '重跑',
                    ),
                  ),
                ],
              ),
            ),
          ),
        _buildMobileComposer(),
      ],
    );
  }

  Widget _buildMobileCodeLabPage() {
    return Container(
      key: const ValueKey('mobile-code-lab'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFBFCF8),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8D8)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
            child: Row(
              children: [
                const Icon(Icons.code, size: 18, color: Color(0xFF0F766E)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '执行器调试入口',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF18332F),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _fillPythonExample,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(52, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('示例'),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
              children: [
                const Text(
                  '主流程不需要打开这里。聊天页默认只做答疑和解释；只有用户明确要求运行/复现时，才会进入执行器。这里仅用于开发调试和手动复现。',
                  style: TextStyle(color: Color(0xFF64748B), height: 1.45),
                ),
                const SizedBox(height: 10),
                FilledButton.tonal(
                  onPressed: _pullLastCodeToLab,
                  child: const Text('从聊天取最近代码'),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 280,
                  child: TextField(
                    controller: _pythonCodeController,
                    expands: true,
                    maxLines: null,
                    minLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: InputDecoration(
                      hintText: '输入 Python 脚本，例如 print("hello quant lab")',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(color: Color(0xFFD5DED6)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: Color(0xFF0F766E),
                          width: 1.4,
                        ),
                      ),
                    ),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _isPythonRunning ? null : _runPythonLab,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isPythonRunning) ...const [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                          ],
                          Text(_isPythonRunning ? '运行中' : '运行 Python'),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _isPythonRunning ? null : _fillPythonExample,
                      child: const Text('恢复示例'),
                    ),
                    OutlinedButton(
                      onPressed: _isPythonRunning ? null : _fillAkShareExample,
                      child: const Text('AKShare 自检'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    _pythonLabOutput,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.45,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileMessages(AgentState state) {
    return Stack(
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          decoration: BoxDecoration(
            color: const Color(0xFFFBFCF8),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFE2E8D8)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.forum_outlined,
                      size: 18,
                      color: Color(0xFF0F766E),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '答疑对话',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF18332F),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _openResultsPage,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(52, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('图表'),
                    ),
                    TextButton(
                      onPressed: _openPythonDebugSheet,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(52, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('执行器'),
                    ),
                    TextButton(
                      onPressed: _clearMessages,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(52, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('清空'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE5E7EB)),
              Expanded(
                child: ListView.separated(
                  controller: _messageScrollController,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                  itemCount: state.messages.length + (_isGenerating ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    if (_isGenerating && index == state.messages.length) {
                      return const _TypingCard();
                    }
                    return _ChatBubble(message: state.messages[index]);
                  },
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 28,
          bottom: 22,
          child: AnimatedScale(
            scale: _showJumpToBottom ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: FloatingActionButton.small(
              heroTag: 'jump-to-bottom',
              onPressed: () => _scrollMessagesToBottom(jump: false),
              backgroundColor: const Color(0xFF0F766E),
              foregroundColor: Colors.white,
              child: const Icon(Icons.keyboard_arrow_down),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileComposer() {
    final isBusy = _isGenerating || _isPythonRunning || _isAgentLoopRunning;
    final canSend =
        !isBusy && !_isModelLoading && !_isMemoryUpdating && _modelReady;
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 18,
            offset: Offset(0, -6),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _inputController,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: _modelReady ? '输入 A 股量化、策略、回测或风控问题' : '先启动本地模型，再开始答疑',
                filled: true,
                fillColor: const Color(0xFFF7F9F3),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: const BorderSide(color: Color(0xFFCAD6CB)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: const BorderSide(color: Color(0xFFCAD6CB)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: const BorderSide(
                    color: Color(0xFF0F766E),
                    width: 1.4,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (isBusy)
            OutlinedButton(
              onPressed: _stopGeneration,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(70, 46),
                foregroundColor: const Color(0xFF0F766E),
                side: const BorderSide(color: Color(0xFF0F766E)),
              ),
              child: const Text('停止'),
            )
          else
            FilledButton(
              onPressed: canSend ? _sendMessage : null,
              style: FilledButton.styleFrom(
                minimumSize: const Size(54, 46),
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              child: const Icon(Icons.arrow_upward),
            ),
        ],
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF5F7F4),
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5C4),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '模型与记忆设置',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          icon: const Icon(Icons.close),
                          tooltip: '关闭',
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                      children: [_buildSidePanel(context, _state)],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openPythonDebugSheet() {
    _pullLastCodeToLab();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF5F7F4),
                borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5C4),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '执行器调试入口',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          icon: const Icon(Icons.close),
                          tooltip: '关闭',
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: _buildMobileCodeLabPage()),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openResultsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BacktestResultsPage(runtime: _pythonLab),
      ),
    );
  }

  Widget _buildMainPanel(
    BuildContext context,
    AgentState state, {
    bool includeComposer = true,
  }) {
    final isWide = MediaQuery.sizeOf(context).width >= 980;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HeroCard(
          runtimeMessage: _runtimeMessage,
          onStart: _startModel,
          onRelease: _releaseModel,
          isReady: _modelReady,
          isLoading: _isModelLoading,
          isBusy: _isGenerating || _isMemoryUpdating,
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.chat_bubble_outline,
                      color: Color(0xFF0F766E),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '答疑对话',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '模型回复会按 Markdown 渲染，便于直接阅读。',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _clearMessages,
                      child: const Text('清空'),
                    ),
                  ],
                ),
                const Divider(height: 24),
                SizedBox(
                  height: isWide ? 430 : 380,
                  child: ListView.separated(
                    itemCount: state.messages.length + (_isGenerating ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      if (_isGenerating && index == state.messages.length) {
                        return const _TypingCard();
                      }
                      return _ChatBubble(message: state.messages[index]);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        if (includeComposer) ...[
          const SizedBox(height: 12),
          _buildComposerCard(),
        ],
      ],
    );
  }

  Widget _buildComposerCard() {
    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _inputController,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                hintText: '输入 A 股量化、策略、回测、实盘或风控问题',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                FilledButton(
                  onPressed:
                      (!_isGenerating &&
                          !_isModelLoading &&
                          !_isMemoryUpdating &&
                          !_isPythonRunning &&
                          !_isAgentLoopRunning &&
                          _modelReady)
                      ? _sendMessage
                      : null,
                  child: const Text('发送'),
                ),
                OutlinedButton(
                  onPressed:
                      (_isGenerating || _isPythonRunning || _isAgentLoopRunning)
                      ? _stopGeneration
                      : null,
                  child: const Text('停止生成'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidePanel(BuildContext context, AgentState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InfoCard(
          title: '运行状态',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _runtimeMessage,
                style: const TextStyle(color: Color(0xFF64748B), height: 1.4),
              ),
              const SizedBox(height: 8),
              Text(
                '模型目录：${_modelDirController.text}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 8),
              Text(
                'SME2 加速：${state.enableSme2 ? '开启' : '关闭'}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 8),
              Text(
                '长期记忆：${state.memories.length} 条',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              if (_isMemoryUpdating) ...const [
                SizedBox(height: 8),
                Text(
                  '记忆整理中：本地 4B 模型正在归并本轮对话。',
                  style: TextStyle(fontSize: 12, color: Color(0xFF0F766E)),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '状态目录：${_store.rootPath}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _InfoCard(
          title: '模型配置',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _modelDirController,
                decoration: const InputDecoration(
                  labelText: '模型目录',
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) {
                  _persistState(modelDir: value);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _maxTokensController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '最大输出 token',
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) {
                  final parsed = int.tryParse(value.trim());
                  if (parsed != null && parsed > 0) {
                    _persistState(maxOutputTokens: parsed);
                  }
                },
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('ARM SME2 加速'),
                subtitle: const Text('默认开启；设备不支持时会自动关闭并记住。'),
                value: state.enableSme2,
                onChanged: (value) {
                  _persistState(enableSme2: value);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _InfoCard(
          title: 'AGENTS 规则',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _agentsController,
                minLines: 8,
                maxLines: 16,
                decoration: const InputDecoration(border: OutlineInputBorder()),
                onChanged: (value) {
                  _persistState(agentsText: value);
                },
              ),
              const SizedBox(height: 8),
              Text(
                _compileAgentsPreview(_agentsController.text),
                style: const TextStyle(height: 1.5),
              ),
            ],
          ),
        ),
        _InfoCard(
          title: '长期记忆',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...state.memories.map(
                (memory) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('• $memory', style: const TextStyle(height: 1.4)),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _memoryController,
                decoration: const InputDecoration(
                  hintText: '添加一条记忆',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                children: [
                  OutlinedButton(
                    onPressed: () {
                      final text = _memoryController.text.trim();
                      if (text.isEmpty) {
                        return;
                      }
                      final updated = <String>[...state.memories, text];
                      _memoryController.clear();
                      _persistState(memories: updated);
                      setState(() {});
                    },
                    child: const Text('添加记忆'),
                  ),
                  TextButton(
                    onPressed: () {
                      _persistState(
                        memories: <String>[
                          '默认使用中文解释，先给结论，再给步骤和风险。',
                          '项目只按 A 股量化口径处理，不混入加密货币流程。',
                          '原创策略和敏感参数优先走端侧本地模型。',
                        ],
                      );
                      setState(() {});
                    },
                    child: const Text('重置默认记忆'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _InfoCard(
          title: '产品提示',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '主流程默认是答疑和解释；只有用户明确要求运行、复现或回测时，才会进入执行器。执行器仅作为可选调试入口。',
                style: TextStyle(color: Color(0xFF64748B), height: 1.4),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _openPythonDebugSheet,
                child: const Text('打开执行器调试入口'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _startModel() async {
    if (_isModelLoading || _isGenerating) {
      return;
    }
    final modelDir = _normalizeModelDir(_modelDirController.text.trim());
    if (modelDir != _modelDirController.text.trim()) {
      _modelDirController.text = modelDir;
      await _persistState(modelDir: modelDir);
    }
    setState(() {
      _modelReady = false;
      _isModelLoading = true;
      _runtimeMessage = '正在启动本地模型，请保持应用在前台。模型较大，首次加载可能需要几十秒。';
    });

    try {
      final runtime = _runtime ?? NativeAgentRuntime.load();
      _runtime = runtime;
      var sme2Enabled = _state.enableSme2;
      if (sme2Enabled && !runtime.cpuSupportsSme2()) {
        sme2Enabled = false;
        await _persistState(enableSme2: false);
        _runtimeMessage = '当前设备不支持 ARM SME2，已自动关闭 SME2 加速并记住该状态。';
      }
      runtime.setSme2Enabled(sme2Enabled);
      final accepted = runtime.startLoad(modelDir);
      if (!accepted) {
        if (!mounted) return;
        setState(() {
          _modelReady = false;
          _isModelLoading = false;
          _runtimeMessage = 'C++ FFI 没有接受加载请求：${runtime.status()}';
        });
        return;
      }
      _startLoadPolling(runtime);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _modelReady = false;
        _isModelLoading = false;
        _runtimeMessage = 'C++ FFI 加载失败：$error';
      });
    }
  }

  void _startLoadPolling(NativeAgentRuntime runtime) {
    _loadPollTimer?.cancel();
    var ticks = 0;
    _loadPollTimer = Timer.periodic(const Duration(milliseconds: 700), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      ticks += 1;
      final state = runtime.loadState();
      if (state == NativeModelLoadState.ready) {
        final status = runtime.status();
        timer.cancel();
        setState(() {
          _modelReady = true;
          _isModelLoading = false;
          _runtimeMessage = '本地模型已启动：$status';
        });
        return;
      }
      if (state == NativeModelLoadState.error ||
          state == NativeModelLoadState.idle) {
        final status = runtime.status();
        timer.cancel();
        setState(() {
          _modelReady = false;
          _isModelLoading = false;
          _runtimeMessage = '本地模型启动失败：$status';
        });
        return;
      }
      setState(() {
        _runtimeMessage =
            '本地模型加载中，已等待 ${(ticks * 0.7).toStringAsFixed(1)} 秒。正在后台执行 MNN load，请保持应用在前台。';
      });
    });
  }

  void _releaseModel() {
    _loadPollTimer?.cancel();
    _generationPollTimer?.cancel();
    setState(() {
      _runtime?.release();
      _modelReady = false;
      _isModelLoading = false;
      _isGenerating = false;
      _isPythonRunning = false;
      _isAgentLoopRunning = false;
      _runtimeMessage = '本地模型已释放。再次答疑前需要重新启动模型。';
    });
  }

  Future<void> _sendMessage() async {
    final question = _inputController.text.trim();
    if (question.isEmpty ||
        _isGenerating ||
        _isMemoryUpdating ||
        _isPythonRunning ||
        _isAgentLoopRunning) {
      return;
    }
    final state = _state;
    final userMessage = ChatMessage(
      role: ChatRole.user,
      content: question,
      createdAt: DateTime.now(),
    );
    final assistantPlaceholder = ChatMessage(
      role: ChatRole.assistant,
      content: '正在生成中...',
      createdAt: DateTime.now(),
    );
    final nextMessages = <ChatMessage>[
      ...state.messages,
      userMessage,
      assistantPlaceholder,
    ];
    _wasNearBottomBeforeAppend = _isMessageScrollNearBottom();
    setState(() {
      _inputController.clear();
      _isGenerating = true;
      _state = state.copyWith(messages: nextMessages);
    });
    await _persistState(messages: nextMessages);
    _scrollMessagesAfterContentChange(userInitiated: true);

    final runtime = _runtime;
    if (runtime == null || !_modelReady) {
      await _finishGenerationWithText('本地模型尚未启动。请先点击“启动模型”。');
      return;
    }
    final accepted = runtime.startGenerate(
      _buildRuntimePrompt(question, state),
      _maxTokens(),
    );
    if (!accepted) {
      _generationPollTimer?.cancel();
      await _finishGenerationWithText('本地模型没有接受生成请求：${runtime.status()}');
      return;
    }
    _startGenerationPolling(runtime, question);
  }

  void _startGenerationPolling(NativeAgentRuntime runtime, String question) {
    _generationPollTimer?.cancel();
    _generationPollTimer = Timer.periodic(const Duration(milliseconds: 300), (
      timer,
    ) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final generationState = runtime.generationState();
      final output = runtime.generationOutput();
      final visibleOutput = output.trim().isEmpty
          ? '正在生成中...'
          : _cleanModelOutput(output);
      _replaceLastAssistantMessage(visibleOutput);

      if (generationState == NativeGenerationState.finished ||
          generationState == NativeGenerationState.error ||
          generationState == NativeGenerationState.stopped ||
          generationState == NativeGenerationState.idle) {
        timer.cancel();
        final finalOutput = visibleOutput == '正在生成中...'
            ? '本地模型没有返回内容。'
            : visibleOutput;
        setState(() {
          _isGenerating = false;
        });
        _replaceLastAssistantMessage(finalOutput);
        await _persistState(messages: _state.messages);
        if (generationState != NativeGenerationState.stopped &&
            _shouldRunPythonForQuestion(question)) {
          await _runAgentCodeLoop(
            sourceText: finalOutput,
            originalQuestion: question,
            maxFixes: 2,
          );
        } else if (!runtime.generationActive()) {
          await _learnMemoryFromExchange();
        }
      }
    });
  }

  Future<void> _appendAssistantMessage(String content) async {
    final updatedMessages = <ChatMessage>[
      ..._state.messages,
      ChatMessage(
        role: ChatRole.assistant,
        content: content,
        createdAt: DateTime.now(),
      ),
    ];
    _wasNearBottomBeforeAppend = _isMessageScrollNearBottom();
    final extractedCode = _extractLastPythonBlockFromMessages(
      updatedMessages.reversed,
    );
    setState(() {
      _state = _state.copyWith(messages: updatedMessages);
      _lastGeneratedCode = extractedCode;
    });
    await _persistState(messages: updatedMessages);
    _scrollMessagesAfterContentChange();
  }

  void _replaceLastAssistantMessage(String content) {
    final updatedMessages = <ChatMessage>[..._state.messages];
    if (updatedMessages.isEmpty) {
      return;
    }
    final last = updatedMessages.last;
    if (last.role != ChatRole.assistant) {
      updatedMessages.add(
        ChatMessage(
          role: ChatRole.assistant,
          content: content,
          createdAt: DateTime.now(),
        ),
      );
    } else {
      updatedMessages[updatedMessages.length - 1] = ChatMessage(
        role: ChatRole.assistant,
        content: content,
        createdAt: last.createdAt,
      );
    }
    final extractedCode = _extractLastPythonBlockFromMessages(
      updatedMessages.reversed,
    );
    final shouldFollow = _isMessageScrollNearBottom();
    setState(() {
      _state = _state.copyWith(messages: updatedMessages);
      _lastGeneratedCode = extractedCode;
    });
    if (shouldFollow) {
      _scrollMessagesToBottom();
    }
  }

  void _restoreMessageScrollPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (!_messageScrollController.hasClients) {
        Future<void>.delayed(
          const Duration(milliseconds: 120),
          _restoreMessageScrollPosition,
        );
        return;
      }
      final max = _messageScrollController.position.maxScrollExtent;
      final target = _state.chatScrollOffset.clamp(0.0, max);
      _messageScrollController.jumpTo(target);
      _restoreScrollPending = false;
    });
  }

  void _handleMessageScroll() {
    if (_restoreScrollPending || !_messageScrollController.hasClients) {
      return;
    }
    final shouldShowJump = !_isMessageScrollNearBottom(threshold: 220);
    if (shouldShowJump != _showJumpToBottom && mounted) {
      setState(() {
        _showJumpToBottom = shouldShowJump;
      });
    }
    _scrollSaveDebounce?.cancel();
    _scrollSaveDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || !_messageScrollController.hasClients) {
        return;
      }
      _persistState(chatScrollOffset: _messageScrollController.offset);
    });
  }

  bool _isMessageScrollNearBottom({double threshold = 120}) {
    if (!_messageScrollController.hasClients) {
      return true;
    }
    final position = _messageScrollController.position;
    return position.maxScrollExtent - position.pixels <= threshold;
  }

  void _scrollMessagesAfterContentChange({bool userInitiated = false}) {
    if (userInitiated || _wasNearBottomBeforeAppend) {
      _scrollMessagesToBottom();
    }
  }

  void _scrollMessagesToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (!_messageScrollController.hasClients) {
        return;
      }
      final target = _messageScrollController.position.maxScrollExtent;
      if (jump) {
        _messageScrollController.jumpTo(target);
      } else {
        _messageScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
      _persistState(chatScrollOffset: target);
    });
  }

  Future<void> _finishGenerationWithText(String text) async {
    _generationPollTimer?.cancel();
    _replaceLastAssistantMessage(text);
    setState(() {
      _isGenerating = false;
    });
    await _persistState(messages: _state.messages);
  }

  int _maxTokens() {
    return int.tryParse(_maxTokensController.text.trim()) ?? 4096;
  }

  bool _shouldRunPythonForQuestion(String question) {
    return decideExecutorTrigger(question).shouldRun;
  }

  void _stopGeneration() {
    _generationPollTimer?.cancel();
    final partial = _runtime?.generationOutput().trim();
    _stopAgentLoopRequested = true;
    if (_isPythonRunning || _isAgentLoopRunning) {
      _pythonLab.stop();
    }
    setState(() {
      _runtime?.stop();
      _isGenerating = false;
      _isPythonRunning = false;
      _isAgentLoopRunning = false;
    });
    final text = (partial == null || partial.isEmpty)
        ? '已停止生成。'
        : '${_cleanModelOutput(partial)}\n\n> 已停止生成。';
    _replaceLastAssistantMessage(text);
    _persistState(messages: _state.messages);
  }

  void _clearMessages() {
    final resetMessages = <ChatMessage>[
      ChatMessage(
        role: ChatRole.assistant,
        content:
            '你好，我是量化教学答疑助手。可以解释策略、回测、选股结果、交易计划，也可以根据长期记忆和 AGENTS.md 约束保持稳定答疑风格。',
        createdAt: DateTime.now(),
      ),
    ];
    setState(() {
      _state = _state.copyWith(messages: resetMessages);
      _lastGeneratedCode = null;
    });
    _persistState(messages: resetMessages);
    _scrollMessagesToBottom(jump: true);
  }

  void _pullLastCodeToLab() {
    final code = _extractLastPythonBlockFromMessages(_state.messages.reversed);
    if (code == null || code.trim().isEmpty) {
      setState(() {
        _pythonLabOutput = '最近聊天内容里没有找到 Python 代码块。';
      });
      return;
    }
    setState(() {
      _lastGeneratedCode = code;
      _pythonCodeController.text = code;
      _pythonLabOutput = '已读取最近代码。默认不自动运行，只有用户明确要求运行/复现时才会进入执行器。';
    });
  }

  Future<void> _runLastCodeFromChat() async {
    final code = _extractLastPythonBlockFromMessages(_state.messages.reversed);
    if (code == null || code.trim().isEmpty) {
      await _appendAssistantMessage('没有找到可运行的 Python 代码块。');
      return;
    }
    if (!_shouldRunPythonForQuestion('运行最近代码')) {
      await _appendAssistantMessage('当前版本默认不自动执行普通答疑代码。若要运行，请明确输入“运行/复现/回测”。');
      return;
    }
    await _runAgentCodeLoop(
      sourceText: '```python\n$code\n```',
      originalQuestion: '用户要求重跑最近一段 Python 代码。',
      maxFixes: 2,
    );
  }

  String _buildRuntimePrompt(String question, AgentState state) {
    final memories = state.memories.take(6).map((item) => '- $item').join('\n');
    final agents = _compileAgentsPreview(_agentsController.text);
    return '''
系统身份：
你是“量化培训大师”手机 App 内置的 A 股量化教学 Agent。这个产品的目标是在手机 App 内完成问答、教学解释、结果分析和长期记忆管理。

硬约束：
- 默认优先给“手机 App 内完成”的方案，不要把 Windows、Mac、Anaconda、Miniconda、PowerShell、cmd 或电脑终端作为默认路径。
- 可以生成 Python 策略代码、解释代码、设计回测步骤；但默认只输出解释和结论，不要擅自假设用户要求自动执行。
- 只有当用户明确要求“运行、复现、回测、执行代码、跑一下、生成结果”时，才输出可运行代码并配合执行器。
- App 内置 akshare 兼容层，支持 import akshare as ak；回测默认优先调用 ak.stock_zh_a_hist 拉取真实 A 股历史行情，不要默认使用随机模拟数据。
- 只有在网络失败、接口不可用或用户明确要求离线演示时，才降级为内置示例数据，并必须在输出中说明降级原因。
- 如果代码生成回测、收益曲线、PnL 曲线或图表，必须在当前工作目录写出 equity_curve.csv；建议同时写出 backtest_result.json，字段包含 total_return、max_drawdown、equity_curve。
- 只讨论 A 股量化教学、策略、回测、选股、交易计划和风控，不混入加密货币流程。
- 用户原创策略和敏感参数默认视为隐私内容，优先建议本地端侧处理。
- 回答优先结构为：结论、风险边界、下一步；只有用户明确要求时才补手机内操作步骤和可运行代码。
- 如果用户明确要求运行、复现、回测、指标计算或代码执行，才输出且只输出一个可直接运行的 ```python 代码块；代码块内不得包含省略号、伪代码、需要电脑环境的安装命令或外部文件依赖。
- Python 代码默认在 App 内置执行器执行；但这条能力是可选调试入口，不要在普通答疑里默认假定已经执行。

用户问题：
$question

AGENTS.md 约束：
$agents

长期记忆：
$memories
''';
  }

  String? _extractLastPythonBlockFromMessages(Iterable<ChatMessage> messages) {
    final regex = RegExp(r'```python\s*([\s\S]*?)```', multiLine: true);
    for (final message in messages) {
      final match = regex.firstMatch(message.content);
      if (match != null) {
        return match.group(1)?.trim();
      }
    }
    return null;
  }

  String? _extractFirstPythonBlock(String text) {
    final match = RegExp(
      r'```python\s*([\s\S]*?)```',
      multiLine: true,
    ).firstMatch(text);
    return match?.group(1)?.trim();
  }

  Future<void> _runAgentCodeLoop({
    required String sourceText,
    required String originalQuestion,
    required int maxFixes,
  }) async {
    final initialCode = _extractFirstPythonBlock(sourceText);
    if (initialCode == null ||
        initialCode.trim().isEmpty ||
        _isAgentLoopRunning ||
        _isPythonRunning) {
      if (!(_isAgentLoopRunning || _isPythonRunning)) {
        await _learnMemoryFromExchange();
      }
      return;
    }

    if (!_shouldRunPythonForQuestion(originalQuestion)) {
      return;
    }

    final canStart = await _ensureExecutorCanStart(appendToChat: true);
    if (!canStart) {
      await _learnMemoryFromExchange();
      return;
    }

    var code = initialCode.trim();
    var attempt = 0;
    _stopAgentLoopRequested = false;
    setState(() {
      _isAgentLoopRunning = true;
      _isPythonRunning = true;
      _lastGeneratedCode = code;
      _pythonCodeController.text = code;
      _runtimeMessage = 'Agent 正在 App 内运行代码。';
    });

    try {
      while (mounted && attempt <= maxFixes) {
        if (_stopAgentLoopRequested) {
          await _appendAssistantMessage('已停止代码执行。');
          break;
        }
        await _appendAssistantMessage(_buildCodeRunStartedMessage(attempt));
        final result = await _runPythonCode(code);
        if (_stopAgentLoopRequested) {
          await _appendAssistantMessage('已停止代码执行。');
          break;
        }
        await _appendAssistantMessage(
          _buildCodeRunResultMessage(result, attempt),
        );

        if (result.ok) {
          break;
        }

        if (attempt >= maxFixes) {
          await _appendAssistantMessage('自动修复已达到上限。请继续追问，我会基于上面的错误日志继续改。');
          break;
        }

        setState(() {
          _runtimeMessage = '代码运行失败，Agent 正在根据错误日志自动修复。';
        });
        final fixedCode = await _requestCodeFix(
          originalQuestion: originalQuestion,
          brokenCode: code,
          result: result,
          attempt: attempt + 1,
        );
        if (fixedCode == null || fixedCode.trim().isEmpty) {
          await _appendAssistantMessage('模型没有返回可运行的修复代码。请继续追问，我会重新生成。');
          break;
        }
        code = fixedCode.trim();
        setState(() {
          _lastGeneratedCode = code;
          _pythonCodeController.text = code;
        });
        await _appendAssistantMessage(
          '已生成第 ${attempt + 1} 次修复版代码，马上重新运行。\n\n```python\n$code\n```',
        );
        attempt += 1;
      }
    } finally {
      if (mounted) {
        setState(() {
          _isAgentLoopRunning = false;
          _isPythonRunning = false;
          _stopAgentLoopRequested = false;
          _runtimeMessage = _modelReady ? '本地模型已启动，内置执行器已就绪。' : _runtimeMessage;
        });
      }
      await _learnMemoryFromExchange();
    }
  }

  String _buildCodeRunStartedMessage(int attempt) {
    final label = attempt == 0
        ? '正在运行模型刚生成的 Python 代码。'
        : '正在运行修复后的 Python 代码。';
    return '执行器\n\n$label';
  }

  Future<bool> _ensureExecutorCanStart({required bool appendToChat}) async {
    if (!Platform.isAndroid) {
      return true;
    }
    try {
      final status = await _pythonLab.memoryStatus();
      if (hasEnoughExecutorMemory(status.availableBytes)) {
        return true;
      }
      final message = _buildLowMemoryExecutorMessage(status);
      if (appendToChat) {
        await _appendAssistantMessage(message);
      }
      if (mounted) {
        setState(() {
          _pythonLabOutput = message;
          _runtimeMessage = '低内存保护已拦截执行器。';
        });
      }
      return false;
    } catch (error) {
      final message = '执行器启动前无法确认设备内存状态，已取消本次运行，避免在本地模型占用内存时触发闪退。\n\n错误：$error';
      if (appendToChat) {
        await _appendAssistantMessage(message);
      }
      if (mounted) {
        setState(() {
          _pythonLabOutput = message;
          _runtimeMessage = '低内存保护无法完成检测。';
        });
      }
      return false;
    }
  }

  String _buildLowMemoryExecutorMessage(PythonLabMemoryStatus status) {
    return '低内存保护已拦截执行器\n\n'
        '当前本地模型已占用较多内存，继续运行 Python 回测可能导致应用被系统杀掉。\n\n'
        '- 当前可用内存：${formatBytesForUser(status.availableBytes)}\n'
        '- 执行器最低要求：${formatBytesForUser(executorMinAvailableBytes)}\n\n'
        '建议先关闭其他后台应用，或释放本地模型后再运行回测；普通答疑和结果分析可以继续使用。';
  }

  String _buildCodeRunResultMessage(PythonLabResult result, int attempt) {
    final title = result.ok ? '运行成功' : '运行失败';
    final buffer = StringBuffer()
      ..writeln('执行器 $title')
      ..writeln()
      ..writeln('- 尝试次数：${attempt + 1}')
      ..writeln('- 运行目录：`${result.workdir}`');
    if (result.stdout.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('stdout:')
        ..writeln('```text')
        ..writeln(_trimForChat(result.stdout.trimRight(), 2400))
        ..writeln('```');
    }
    if (result.stderr.trim().isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('stderr:')
        ..writeln('```text')
        ..writeln(_trimForChat(result.stderr.trimRight(), 2400))
        ..writeln('```');
    }
    return buffer.toString().trimRight();
  }

  Future<PythonLabResult> _runPythonCode(String code) async {
    final result = await _pythonLab.run(code, timeoutSeconds: 45);
    final buffer = StringBuffer()
      ..writeln(result.ok ? 'OK' : 'ERROR')
      ..writeln('workdir: ${result.workdir}');
    if (result.stdout.trim().isNotEmpty) {
      buffer
        ..writeln('\nstdout:')
        ..write(result.stdout.trimRight());
    }
    if (result.stderr.trim().isNotEmpty) {
      buffer
        ..writeln('\nstderr:')
        ..write(result.stderr.trimRight());
    }
    setState(() {
      _pythonLabOutput = buffer.toString();
    });
    return result;
  }

  Future<String?> _requestCodeFix({
    required String originalQuestion,
    required String brokenCode,
    required PythonLabResult result,
    required int attempt,
  }) async {
    final runtime = _runtime;
    if (runtime == null || !_modelReady) {
      return null;
    }
    await _appendAssistantMessage('代码报错，正在把 stderr 反馈给本地模型进行第 $attempt 次自动修复。');
    final prompt = _buildCodeFixPrompt(
      originalQuestion: originalQuestion,
      brokenCode: brokenCode,
      result: result,
      attempt: attempt,
    );
    final raw = await _generateOneShot(prompt, 2048);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    return _extractFirstPythonBlock(_cleanModelOutput(raw));
  }

  String _buildCodeFixPrompt({
    required String originalQuestion,
    required String brokenCode,
    required PythonLabResult result,
    required int attempt,
  }) {
    return '''
你是“量化培训大师”App 内置代码 Agent。你刚才生成的 Python 代码在手机 App 沙箱内运行失败了。

修复要求：
- 只输出一个可直接运行的 ```python 代码块。
- 不要解释，不要输出 Markdown 正文。
- 不要使用省略号、伪代码、电脑终端命令、外部行情文件或未确认存在的库。
- 可以使用 Python 标准库、numpy、pandas、requests，以及 App 内置 akshare 兼容层。
- 涉及 A 股历史数据时，优先使用 import akshare as ak 和 ak.stock_zh_a_hist 拉取真实行情；网络失败时再在代码里明确降级为小样本离线演示。
- 涉及回测图表时，必须写出 equity_curve.csv 和 backtest_result.json，方便 App 图表页读取。
- 修复目标是让代码在 Android App 私有沙箱内完成 A 股量化教学、真实历史行情获取、指标计算、策略演示或回测演示。

原始用户问题：
$originalQuestion

失败代码：
```python
$brokenCode
```

stdout：
${_trimForPrompt(result.stdout, 1200)}

stderr：
${_trimForPrompt(result.stderr, 2400)}

这是第 $attempt 次修复。请输出修复后的完整 Python 代码。
''';
  }

  Future<String?> _generateOneShot(String prompt, int maxTokens) async {
    final runtime = _runtime;
    if (runtime == null) {
      return null;
    }
    while (runtime.generationActive()) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final accepted = runtime.startGenerate(prompt, maxTokens);
    if (!accepted) {
      return null;
    }
    for (var i = 0; i < 420; i += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final state = runtime.generationState();
      if (state == NativeGenerationState.finished ||
          state == NativeGenerationState.error ||
          state == NativeGenerationState.stopped ||
          state == NativeGenerationState.idle) {
        return _cleanModelOutput(runtime.generationOutput());
      }
    }
    runtime.stop();
    return _cleanModelOutput(runtime.generationOutput());
  }

  String _trimForPrompt(String text, int maxChars) {
    final trimmed = text.trim();
    if (trimmed.length <= maxChars) {
      return trimmed;
    }
    return '${trimmed.substring(0, maxChars)}\n...已截断...';
  }

  String _trimForChat(String text, int maxChars) {
    final trimmed = text.trim();
    if (trimmed.length <= maxChars) {
      return trimmed;
    }
    return '${trimmed.substring(0, maxChars)}\n...输出过长，已截断...';
  }

  void _fillPythonExample() {
    _pythonCodeController.text = '''
prices = [10.0, 10.2, 10.5, 10.1, 10.8, 11.2, 10.9, 11.5]
fast = 3
slow = 5

def ma(values, window):
    return sum(values[-window:]) / window

fast_ma = ma(prices, fast)
slow_ma = ma(prices, slow)
signal = "买入观察" if fast_ma > slow_ma else "继续等待"

print("A 股量化教学示例：均线策略")
print(f"最新价: {prices[-1]:.2f}")
print(f"MA{fast}: {fast_ma:.3f}")
print(f"MA{slow}: {slow_ma:.3f}")
print(f"信号: {signal}")
''';
  }

  void _fillAkShareExample() {
    _pythonCodeController.text = '''
import akshare as ak
import json

df = ak.stock_zh_a_hist(
    symbol="000001",
    start_date="20240101",
    end_date="20240131",
    adjust="qfq",
)

print("AKShare 兼容层真实行情自检")
print("数据行数:", len(df))
print("字段:", ", ".join(df.columns[:6]))
print(df.head(3).to_string(index=False))

df["equity"] = df["收盘"] / df["收盘"].iloc[0]
df[["日期", "equity"]].to_csv("equity_curve.csv", index=False, encoding="utf-8")
result = {
    "total_return": float(df["equity"].iloc[-1] - 1),
    "max_drawdown": float((df["equity"] / df["equity"].cummax() - 1).min()),
    "equity_curve": [
        {"date": row["日期"], "equity": float(row["equity"])}
        for _, row in df.iterrows()
    ],
}
with open("backtest_result.json", "w", encoding="utf-8") as f:
    json.dump(result, f, ensure_ascii=False, indent=2)
print("已写出 equity_curve.csv 和 backtest_result.json，可在图表页查看。")
''';
    setState(() {
      _pythonLabOutput = '已填入 AKShare 真实行情自检脚本，点击“运行 Python”开始验证。';
    });
  }

  Future<void> _runPythonLab() async {
    final code = _pythonCodeController.text.trim();
    if (code.isEmpty || _isPythonRunning) {
      return;
    }
    final canStart = await _ensureExecutorCanStart(appendToChat: false);
    if (!canStart) {
      return;
    }
    setState(() {
      _isPythonRunning = true;
      _pythonLabOutput = '正在 App 内沙箱运行 Python 脚本...';
    });
    try {
      final result = await _pythonLab.run(code, timeoutSeconds: 30);
      final buffer = StringBuffer()
        ..writeln(result.ok ? 'OK' : 'ERROR')
        ..writeln('workdir: ${result.workdir}');
      if (result.stdout.trim().isNotEmpty) {
        buffer
          ..writeln('\nstdout:')
          ..write(result.stdout.trimRight());
      }
      if (result.stderr.trim().isNotEmpty) {
        buffer
          ..writeln('\nstderr:')
          ..write(result.stderr.trimRight());
      }
      setState(() {
        _pythonLabOutput = buffer.toString();
      });
    } catch (error) {
      setState(() {
        _pythonLabOutput = 'ERROR\n$error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isPythonRunning = false;
        });
      }
    }
  }

  String _cleanModelOutput(String output) {
    return output.replaceAll('<eop>', '').trim();
  }

  Future<void> _learnMemoryFromExchange() async {
    final messages = _state.messages;
    if (messages.length < 2) {
      return;
    }
    final runtime = _runtime;
    if (runtime != null && runtime.generationActive()) {
      return;
    }
    final assistant = messages.last;
    final user = messages.reversed
        .skip(1)
        .firstWhere(
          (message) => message.role == ChatRole.user,
          orElse: () => ChatMessage(
            role: ChatRole.user,
            content: '',
            createdAt: DateTime.now(),
          ),
        );
    if (assistant.role != ChatRole.assistant || user.content.trim().isEmpty) {
      return;
    }
    final memory = await _summarizeMemoryWithLocalModel(
      user.content,
      assistant.content,
    );
    if (memory == null || _state.memories.contains(memory)) {
      return;
    }
    final updated = <String>[memory, ..._state.memories].take(12).toList();
    await _persistState(memories: updated);
    if (mounted) {
      setState(() {});
    }
  }

  Future<String?> _summarizeMemoryWithLocalModel(
    String question,
    String answer,
  ) async {
    final runtime = _runtime;
    if (runtime == null || !_modelReady || _isMemoryUpdating) {
      return null;
    }
    setState(() {
      _isMemoryUpdating = true;
      _runtimeMessage = '本地模型正在归并长期记忆。';
    });
    try {
      final accepted = runtime.startGenerate(
        _buildMemorySummaryPrompt(question, answer),
        96,
      );
      if (!accepted) {
        return null;
      }
      for (var i = 0; i < 120; i += 1) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        final state = runtime.generationState();
        if (state == NativeGenerationState.finished ||
            state == NativeGenerationState.error ||
            state == NativeGenerationState.stopped ||
            state == NativeGenerationState.idle) {
          final summary = _normalizeMemorySummary(runtime.generationOutput());
          return summary;
        }
      }
      runtime.stop();
      return null;
    } finally {
      if (mounted) {
        setState(() {
          _isMemoryUpdating = false;
          _runtimeMessage = _modelReady ? '本地模型已启动，长期记忆已就绪。' : _runtimeMessage;
        });
      }
    }
  }

  String _buildMemorySummaryPrompt(String question, String answer) {
    return '''
你是端侧长期记忆整理器。请判断下面这轮 A 股量化教学对话是否值得写入长期记忆。

只输出一行：
- 如果值得记忆，输出不超过 60 个中文字符的记忆句。
- 如果不值得记忆，只输出 EMPTY。

记忆必须描述用户长期偏好、项目约束、策略偏好或风险边界，不要记录一次性的普通问题。

用户问题：
$question

助手回答：
${answer.length > 1200 ? answer.substring(0, 1200) : answer}
''';
  }

  String? _normalizeMemorySummary(String raw) {
    var text = _cleanModelOutput(raw)
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join(' ');
    text = text.replaceFirst(RegExp(r'^[-*]\s*'), '').trim();
    if (text.isEmpty || text.toUpperCase() == 'EMPTY') {
      return null;
    }
    if (text.contains('EMPTY') && text.length <= 12) {
      return null;
    }
    if (text.length > 80) {
      text = text.substring(0, 80);
    }
    return text;
  }

  String _normalizeModelDir(String modelDir) {
    if (Platform.isAndroid) {
      if (modelDir.startsWith('D:\\') ||
          modelDir.startsWith('D:/') ||
          modelDir.isEmpty) {
        return '/sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN';
      }
    }
    return modelDir;
  }
}

class BacktestResultsPage extends StatefulWidget {
  const BacktestResultsPage({super.key, required this.runtime});

  final PythonLabRuntime runtime;

  @override
  State<BacktestResultsPage> createState() => _BacktestResultsPageState();
}

class _BacktestResultsPageState extends State<BacktestResultsPage> {
  late Future<_BacktestArtifacts> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadArtifacts();
  }

  Future<_BacktestArtifacts> _loadArtifacts() async {
    final files = await widget.runtime.listFiles();
    final csvFiles = files
        .where((file) => file.name.toLowerCase().endsWith('.csv'))
        .toList();
    final jsonFiles = files
        .where((file) => file.name.toLowerCase().endsWith('.json'))
        .toList();
    final imageFiles = files.where((file) {
      final name = file.name.toLowerCase();
      return name.endsWith('.png') ||
          name.endsWith('.jpg') ||
          name.endsWith('.jpeg');
    }).toList();

    final points = <_EquityPoint>[];
    String? summary;

    for (final file in csvFiles) {
      final name = file.name.toLowerCase();
      if (!name.contains('equity') &&
          !name.contains('curve') &&
          !name.contains('pnl') &&
          !name.contains('backtest')) {
        continue;
      }
      final text = await widget.runtime.readTextFile(file.path);
      points.addAll(_parseEquityCsv(text));
      if (points.isNotEmpty) {
        summary = '曲线来源：${file.name}';
        break;
      }
    }

    if (points.isEmpty) {
      for (final file in jsonFiles) {
        final text = await widget.runtime.readTextFile(file.path);
        final parsed = _parseEquityJson(text);
        if (parsed.isNotEmpty) {
          points.addAll(parsed);
          summary = '曲线来源：${file.name}';
          break;
        }
      }
    }

    String? textPreview;
    final textFile = files.where((file) {
      final name = file.name.toLowerCase();
      return name.endsWith('.txt') ||
          name.endsWith('.md') ||
          name.endsWith('.json') ||
          name.endsWith('.csv');
    }).firstOrNull;
    if (textFile != null) {
      final text = await widget.runtime.readTextFile(textFile.path);
      textPreview = text.length > 2400
          ? '${text.substring(0, 2400)}\n...已截断...'
          : text;
    }

    return _BacktestArtifacts(
      files: files,
      equityPoints: points,
      summary: summary,
      imageFiles: imageFiles,
      textPreview: textPreview,
    );
  }

  List<_EquityPoint> _parseEquityCsv(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.length < 2) {
      return const <_EquityPoint>[];
    }
    final headers = _splitCsvLine(
      lines.first,
    ).map((item) => item.trim().toLowerCase()).toList();
    final dateIndex = _findHeader(headers, const [
      'date',
      '日期',
      'trade_date',
      'datetime',
      'time',
    ]);
    final valueIndex = _findHeader(headers, const [
      'equity',
      '净值',
      '资金曲线',
      'capital',
      'total_value',
      'cum_return',
      'pnl',
    ]);
    if (valueIndex < 0) {
      return const <_EquityPoint>[];
    }
    final points = <_EquityPoint>[];
    for (var i = 1; i < lines.length; i += 1) {
      final cells = _splitCsvLine(lines[i]);
      if (valueIndex >= cells.length) {
        continue;
      }
      final rawValue = double.tryParse(cells[valueIndex].trim());
      if (rawValue == null || rawValue.isNaN || rawValue.isInfinite) {
        continue;
      }
      final label = dateIndex >= 0 && dateIndex < cells.length
          ? cells[dateIndex].trim()
          : '${i + 1}';
      points.add(_EquityPoint(label: label, value: rawValue));
    }
    return points;
  }

  List<_EquityPoint> _parseEquityJson(String text) {
    try {
      final decoded = jsonDecode(text);
      final rawSeries = decoded is Map<String, dynamic>
          ? (decoded['equity_curve'] ??
                decoded['equity'] ??
                decoded['curve'] ??
                decoded['pnl_curve'])
          : decoded;
      if (rawSeries is! List) {
        return const <_EquityPoint>[];
      }
      final points = <_EquityPoint>[];
      for (var i = 0; i < rawSeries.length; i += 1) {
        final item = rawSeries[i];
        if (item is num) {
          points.add(_EquityPoint(label: '${i + 1}', value: item.toDouble()));
        } else if (item is Map) {
          final rawValue =
              item['equity'] ??
              item['value'] ??
              item['capital'] ??
              item['pnl'] ??
              item['cum_return'];
          final rawLabel =
              item['date'] ?? item['日期'] ?? item['time'] ?? '${i + 1}';
          if (rawValue is num) {
            points.add(
              _EquityPoint(
                label: rawLabel.toString(),
                value: rawValue.toDouble(),
              ),
            );
          }
        }
      }
      return points;
    } catch (_) {
      return const <_EquityPoint>[];
    }
  }

  int _findHeader(List<String> headers, List<String> candidates) {
    for (final candidate in candidates) {
      final exact = headers.indexOf(candidate.toLowerCase());
      if (exact >= 0) {
        return exact;
      }
    }
    for (var i = 0; i < headers.length; i += 1) {
      if (candidates.any(
        (candidate) => headers[i].contains(candidate.toLowerCase()),
      )) {
        return i;
      }
    }
    return -1;
  }

  List<String> _splitCsvLine(String line) {
    final result = <String>[];
    final buffer = StringBuffer();
    var quoted = false;
    for (var i = 0; i < line.length; i += 1) {
      final char = line[i];
      if (char == '"') {
        quoted = !quoted;
      } else if (char == ',' && !quoted) {
        result.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    result.add(buffer.toString());
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('回测结果图表'),
        actions: [
          IconButton(
            onPressed: () {
              setState(() {
                _future = _loadArtifacts();
              });
            },
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
          ),
        ],
      ),
      body: FutureBuilder<_BacktestArtifacts>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data =
              snapshot.data ??
              const _BacktestArtifacts(
                files: [],
                equityPoints: [],
                imageFiles: [],
              );
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (data.equityPoints.isNotEmpty) ...[
                Text(
                  data.summary ?? '资金曲线',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  height: 240,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFDCE7DE)),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: CustomPaint(
                    painter: _EquityCurvePainter(data.equityPoints),
                    child: const SizedBox.expand(),
                  ),
                ),
                const SizedBox(height: 16),
              ] else
                const _EmptyResultHint(),
              if (data.imageFiles.isNotEmpty) ...[
                const Text(
                  '图片产物',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                ...data.imageFiles
                    .take(6)
                    .map(
                      (file) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(
                            File(file.path),
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
              ],
              const Text(
                '执行器产物',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              if (data.files.isEmpty)
                const Text('还没有发现回测产物。让 Agent 运行一次回测后再打开这里。')
              else
                ...data.files
                    .take(20)
                    .map(
                      (file) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.insert_drive_file_outlined),
                        title: Text(file.name),
                        subtitle: Text('${file.length} bytes'),
                      ),
                    ),
              if (data.textPreview != null) ...[
                const SizedBox(height: 14),
                const Text(
                  '最近文本预览',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    data.textPreview!,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _BacktestArtifacts {
  const _BacktestArtifacts({
    required this.files,
    required this.equityPoints,
    required this.imageFiles,
    this.summary,
    this.textPreview,
  });

  final List<PythonLabFile> files;
  final List<_EquityPoint> equityPoints;
  final List<PythonLabFile> imageFiles;
  final String? summary;
  final String? textPreview;
}

class _EquityPoint {
  const _EquityPoint({required this.label, required this.value});

  final String label;
  final double value;
}

class _EmptyResultHint extends StatelessWidget {
  const _EmptyResultHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: const Text(
        '暂未找到可绘制的资金曲线。让 Agent 在回测代码中写出 equity_curve.csv 或 backtest_result.json 后，这里会自动显示图表。',
        style: TextStyle(color: Color(0xFF92400E), height: 1.45),
      ),
    );
  }
}

class _EquityCurvePainter extends CustomPainter {
  const _EquityCurvePainter(this.points);

  final List<_EquityPoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) {
      return;
    }
    final values = points.map((point) => point.value).toList();
    final minValue = values.reduce(math.min);
    final maxValue = values.reduce(math.max);
    final range = (maxValue - minValue).abs() < 1e-9
        ? 1.0
        : maxValue - minValue;
    final chart = Rect.fromLTWH(34, 12, size.width - 46, size.height - 42);

    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i += 1) {
      final y = chart.top + chart.height * i / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
    }

    final path = Path();
    for (var i = 0; i < points.length; i += 1) {
      final x = chart.left + chart.width * i / (points.length - 1);
      final y =
          chart.bottom - (points[i].value - minValue) / range * chart.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final linePaint = Paint()
      ..color = const Color(0xFF0F766E)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    textPainter.text = TextSpan(
      text: maxValue.toStringAsFixed(2),
      style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
    );
    textPainter.layout();
    textPainter.paint(canvas, Offset(0, chart.top - 4));
    textPainter.text = TextSpan(
      text: minValue.toStringAsFixed(2),
      style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
    );
    textPainter.layout();
    textPainter.paint(canvas, Offset(0, chart.bottom - 10));
  }

  @override
  bool shouldRepaint(covariant _EquityCurvePainter oldDelegate) =>
      oldDelegate.points != points;
}

class _MobileTopBar extends StatelessWidget {
  const _MobileTopBar({
    required this.modelReady,
    required this.isLoading,
    required this.isGenerating,
    required this.isPythonRunning,
    required this.isMemoryUpdating,
    required this.runtimeMessage,
    required this.onStart,
    required this.onCharts,
    required this.onSettings,
  });

  final bool modelReady;
  final bool isLoading;
  final bool isGenerating;
  final bool isPythonRunning;
  final bool isMemoryUpdating;
  final String runtimeMessage;
  final VoidCallback onStart;
  final VoidCallback onCharts;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final statusText = isLoading
        ? '模型加载中'
        : modelReady
        ? (isGenerating
              ? '生成中'
              : isPythonRunning
              ? '执行中'
              : isMemoryUpdating
              ? '记忆整理中'
              : '模型已启动')
        : '未启动';
    final statusHealthy = modelReady && !isLoading;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFFE0F2F1),
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset('assets/logo.jpg', fit: BoxFit.cover),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '量化培训大师',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF111827),
                  ),
                ),
                Text(
                  runtimeMessage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!modelReady)
            FilledButton.tonal(
              onPressed: isLoading ? null : onStart,
              style: FilledButton.styleFrom(
                minimumSize: const Size(74, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                visualDensity: VisualDensity.compact,
              ),
              child: isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('启动'),
            )
          else
            _Pill(text: statusText, healthy: statusHealthy),
          IconButton(
            onPressed: onCharts,
            icon: const Icon(Icons.show_chart),
            tooltip: '图表',
          ),
          IconButton(
            onPressed: onSettings,
            icon: const Icon(Icons.tune),
            tooltip: '设置',
          ),
        ],
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.runtimeMessage,
    required this.onStart,
    required this.onRelease,
    required this.isReady,
    required this.isLoading,
    required this.isBusy,
  });

  final String runtimeMessage;
  final VoidCallback onStart;
  final VoidCallback onRelease;
  final bool isReady;
  final bool isLoading;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF0F766E), Color(0xFF164E63), Color(0xFF1E293B)],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'A 股量化教学 Agent',
            style: TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Flutter 跨平台主线：UI 统一、模型核心下沉到 C++ FFI，后续可同时覆盖 Windows、Mac、iOS、Android。',
            style: TextStyle(color: Color(0xFFE2E8F0), height: 1.5),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton(
                onPressed: (isReady || isLoading) ? null : onStart,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isLoading) ...const [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                    ],
                    Text(isLoading ? '模型加载中' : (isReady ? '模型已启动' : '启动模型')),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: (isLoading || isBusy) ? null : onRelease,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFB2F5EA)),
                ),
                child: const Text('释放模型'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            runtimeMessage,
            style: const TextStyle(color: Color(0xFFE2E8F0), height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

class _TypingCard extends StatelessWidget {
  const _TypingCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFFF8FAFC),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: const Padding(
        padding: EdgeInsets.all(12),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Text('本地运行时正在组织回答'),
          ],
        ),
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == ChatRole.user;
    final background = isUser ? const Color(0xFF0F766E) : Colors.white;
    final textColor = isUser ? Colors.white : const Color(0xFF1F2937);
    return Row(
      mainAxisAlignment: isUser
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [
        Flexible(
          child: Card(
            color: background,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(isUser ? 18 : 4),
                bottomRight: Radius.circular(isUser ? 4 : 18),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isUser ? '我' : '量化教学 Agent',
                    style: TextStyle(
                      color: isUser
                          ? const Color(0xFFCCFBF1)
                          : const Color(0xFF64748B),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _MarkdownView(text: message.content, color: textColor),
                  const SizedBox(height: 6),
                  Text(
                    _formatTime(message.createdAt),
                    style: TextStyle(
                      color: isUser
                          ? const Color(0xFFCCFBF1)
                          : const Color(0xFF94A3B8),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.healthy});

  final String text;
  final bool healthy;

  @override
  Widget build(BuildContext context) {
    final background = healthy
        ? const Color(0xFFE0F2F1)
        : const Color(0xFFFFF7ED);
    final foreground = healthy
        ? const Color(0xFF0F766E)
        : const Color(0xFFC2410C);
    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: healthy
                  ? const Color(0xFF10B981)
                  : const Color(0xFFF97316),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              color: foreground,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatTime(DateTime time) {
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

class _MarkdownView extends StatelessWidget {
  const _MarkdownView({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      data: text,
      selectable: true,
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: TextStyle(color: color, height: 1.5, fontSize: 14),
        h1: TextStyle(
          color: color,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        h2: TextStyle(
          color: color,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        h3: TextStyle(
          color: color,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        listBullet: TextStyle(color: color, height: 1.5),
        code: TextStyle(color: color, fontFamily: 'monospace', fontSize: 12),
        codeblockDecoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
        ),
        codeblockPadding: const EdgeInsets.all(10),
      ),
    );
  }
}

String _compileAgentsPreview(String text) {
  final lines = text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('#'))
      .take(6)
      .toList();
  if (lines.isEmpty) {
    return '专注 A 股量化教学答疑\n优先保护用户原创策略隐私\n回答必须包含可执行步骤和风险边界';
  }
  return lines
      .map((line) => '• ${line.replaceFirst(RegExp(r'^[-*+]\s+'), '')}')
      .join('\n');
}
