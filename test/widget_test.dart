import 'package:flutter_test/flutter_test.dart';

import 'package:quantclass_agent_flutter/agent_store.dart';

void main() {
  test('agent store persists messages and rules', () async {
    final store = AgentStore.memory();
    final state = await store.load();
    expect(state.messages, isNotEmpty);
    expect(state.agentsText, contains('A 股量化教学答疑助手'));

    final next = state.copyWith(
      memories: <String>['记忆 1'],
      maxOutputTokens: 2048,
    );
    await store.save(next);

    final reloaded = await store.load();
    expect(reloaded.memories, contains('记忆 1'));
    expect(reloaded.maxOutputTokens, 2048);
  });

  test('default state contains product shell text', () async {
    final store = AgentStore.memory();
    final state = await store.load();

    expect(state.messages.first.content, contains('量化教学答疑助手'));
    expect(state.modelDir, contains('Qwen3.5-4B-MNN'));
    expect(state.maxOutputTokens, greaterThan(0));
  });
}
