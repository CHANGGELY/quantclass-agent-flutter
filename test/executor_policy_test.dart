import 'package:flutter_test/flutter_test.dart';
import 'package:quantclass_agent_flutter/executor_policy.dart';

void main() {
  test('executor only starts for explicit run intent', () {
    expect(decideExecutorTrigger('回测是什么？').shouldRun, isFalse);
    expect(decideExecutorTrigger('请解释一下均线回测的原理').shouldRun, isFalse);
    expect(decideExecutorTrigger('帮我分析这个策略，不要运行').shouldRun, isFalse);
    expect(decideExecutorTrigger('请帮我跑一下这个均线策略').shouldRun, isTrue);
    expect(decideExecutorTrigger('运行最近代码').shouldRun, isTrue);
    expect(decideExecutorTrigger('请执行代码并生成图表').shouldRun, isTrue);
    expect(decideExecutorTrigger('帮我复现一下刚才的回测').shouldRun, isTrue);
  });

  test('executor memory guard uses fixed threshold', () {
    expect(hasEnoughExecutorMemory(executorMinAvailableBytes - 1), isFalse);
    expect(hasEnoughExecutorMemory(executorMinAvailableBytes), isTrue);
    expect(formatBytesForUser(executorMinAvailableBytes), contains('GB'));
  });
}
