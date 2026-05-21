const int executorMinAvailableBytes = 2684354560; // 2.5 GiB

class ExecutorTriggerDecision {
  const ExecutorTriggerDecision({
    required this.shouldRun,
    required this.reason,
  });

  final bool shouldRun;
  final String reason;
}

ExecutorTriggerDecision decideExecutorTrigger(String question) {
  final text = question.trim().toLowerCase();
  if (text.isEmpty) {
    return const ExecutorTriggerDecision(shouldRun: false, reason: 'empty');
  }

  const negativeHints = <String>[
    '不要运行',
    '不用运行',
    '别运行',
    '不要执行',
    '不用执行',
    '别执行',
    '不要跑',
    '不用跑',
    '先别跑',
    '只解释',
    '先解释',
    '不要回测',
    '不用回测',
    '不需要回测',
    '不需要运行',
    '不需要执行',
  ];
  if (negativeHints.any(text.contains)) {
    return const ExecutorTriggerDecision(
      shouldRun: false,
      reason: 'negative_hint',
    );
  }

  const directTriggers = <String>[
    '运行最近代码',
    '重跑最近代码',
    '执行代码',
    '运行代码',
    '跑一下',
    '跑一遍',
    '帮我跑',
    '替我跑',
    '请运行',
    '请执行',
    '开始运行',
    '开始执行',
    '直接运行',
    '直接执行',
    '生成结果',
    '生成图表',
    '复现一下',
    '帮我复现',
    '验证一下',
  ];
  if (directTriggers.any(text.contains)) {
    return const ExecutorTriggerDecision(
      shouldRun: true,
      reason: 'direct_trigger',
    );
  }

  final explicitPatterns = <RegExp>[
    RegExp(r'(请|帮我|给我|替我|直接|现在|马上|开始|用|拿).{0,12}(运行|执行|重跑|复现|验证|实测|跑)'),
    RegExp(r'(运行|执行|重跑|复现|验证|实测|跑).{0,12}(代码|脚本|策略|回测|结果|图表|收益曲线|资金曲线)'),
    RegExp(r'(请|帮我|给我|替我|直接|现在|马上|开始|用|拿).{0,12}(跑回测|做回测|测一下|算一下|计算)'),
    RegExp(r'(回测|策略|脚本|代码).{0,12}(运行|执行|跑|复现|验证|生成结果|生成图表)'),
  ];
  if (explicitPatterns.any((pattern) => pattern.hasMatch(text))) {
    return const ExecutorTriggerDecision(
      shouldRun: true,
      reason: 'explicit_pattern',
    );
  }

  return const ExecutorTriggerDecision(
    shouldRun: false,
    reason: 'no_explicit_trigger',
  );
}

bool hasEnoughExecutorMemory(
  int availableBytes, {
  int minAvailableBytes = executorMinAvailableBytes,
}) {
  return availableBytes >= minAvailableBytes;
}

String formatBytesForUser(int bytes) {
  if (bytes <= 0) {
    return '未知';
  }
  final gib = bytes / (1024 * 1024 * 1024);
  if (gib >= 1) {
    return '${gib.toStringAsFixed(1)}GB';
  }
  final mib = bytes / (1024 * 1024);
  return '${mib.toStringAsFixed(0)}MB';
}
