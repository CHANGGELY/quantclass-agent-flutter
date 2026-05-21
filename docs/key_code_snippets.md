# 关键代码片段说明

本文档说明量化培训大师 App 中最能体现端侧大模型、执行器保护和量化教学 Agent 产品化的关键代码。

## 1. Flutter 到 C++ MNN Runtime 的 FFI 调用

文件：

```text
lib/native_agent_runtime.dart
native/quant_agent_runtime.h
native/quant_agent_runtime.cpp
```

核心思路：

- Dart 侧通过 FFI 加载 native 动态库。
- C++ 层暴露模型加载、异步生成、停止生成、释放等函数。
- Flutter UI 不直接操作 MNN，而是通过 `NativeAgentRuntime` 统一封装状态。

关键接口：

```cpp
QUANT_AGENT_EXPORT int quant_agent_start_load(const char* model_dir);
QUANT_AGENT_EXPORT int quant_agent_load_state();
QUANT_AGENT_EXPORT int quant_agent_start_generate(const char* prompt, int max_new_tokens);
QUANT_AGENT_EXPORT int quant_agent_generation_state();
QUANT_AGENT_EXPORT const char* quant_agent_generation_output();
QUANT_AGENT_EXPORT void quant_agent_stop();
QUANT_AGENT_EXPORT void quant_agent_release();
```

价值：

- 让 Flutter UI 和 C++ 推理解耦。
- 支持手动启动模型，避免 App 打开即占用 4B 模型内存。
- 支持停止生成，提升移动端可控性。

## 2. Qwen3.5-4B-MNN 文本模式加载

文件：

```text
native/quant_agent_runtime.cpp
```

核心函数：

```cpp
bool ensure_text_only_config(const std::string& model_dir, std::string* error)
```

核心思路：

- 从 `llm_config.json` 生成 `llm_config_text.json`。
- 将 `is_visual` 和 `has_deepstack` 改为 `false`。
- 生成 `runtime_text_config.json`，让 MNN LLM Runtime 只加载文本链路。

价值：

- 避免加载视觉模块导致 12GB 手机内存压力过大。
- 将 Qwen3.5-4B-MNN 用作稳定的端侧文本教学模型。
- 保留未来恢复多模态能力的扩展空间。

## 3. 执行器明确触发策略

文件：

```text
lib/executor_policy.dart
test/executor_policy_test.dart
```

核心函数：

```dart
ExecutorTriggerDecision decideExecutorTrigger(String question)
```

核心策略：

- “回测是什么”“解释均线策略”这类普通答疑不触发执行器。
- “请运行代码”“帮我跑一下”“复现这个回测”“生成图表”这类明确意图才触发执行器。
- “不要运行”“只解释”等否定意图优先级最高。

价值：

- 避免本地模型生成代码后自动运行，降低移动端闪退风险。
- 让执行器成为可控能力，而不是默认后台重计算。
- 用单元测试锁住行为，防止后续回归。

## 4. Android 低内存保护

文件：

```text
android/app/src/main/kotlin/com/quantclass/agent/MainActivity.kt
lib/python_lab_runtime.dart
lib/main.dart
```

核心思路：

- Dart 侧在执行 Python 前调用 `memoryStatus()`。
- Kotlin 侧通过 `ActivityManager.MemoryInfo` 获取可用内存。
- 可用内存低于阈值时拒绝运行 Python，并返回明确错误。

关键阈值：

```dart
const int executorMinAvailableBytes = 2684354560; // 2.5 GiB
```

价值：

- 解决“本地 4B 模型 + Python 回测”同时运行导致低内存闪退的问题。
- 给移动端执行器增加资源感知能力。
- 保留普通答疑能力，不因执行器失败影响核心体验。

## 5. AGENTS.md 与长期记忆

文件：

```text
lib/agent_store.dart
lib/main.dart
```

核心思路：

- App 在本地文件中保存 `AGENTS.md`。
- App 在 `state.json` 中持久化消息、长期记忆、模型目录、输出 token 上限等状态。
- 构造模型 prompt 时将 AGENTS 规则和长期记忆一起注入。

价值：

- 让手机端 Agent 具备类似代码智能体的规则约束能力。
- 让用户偏好和项目边界跨会话保留。
- 避免每次打开 App 都重新解释产品目标和回答风格。

## 6. 回测结果图表页

文件：

```text
lib/main.dart
android/app/src/main/python/quant_lab_runner.py
```

核心思路：

- Python 执行器在私有沙箱内运行用户脚本。
- 回测脚本写出 `equity_curve.csv` 或 `backtest_result.json`。
- Flutter 图表页读取执行器产物并绘制资金曲线。

价值：

- 让 Agent 不只停留在问答，还能形成“生成代码 - 运行 - 查看结果”的闭环。
- 通过明确触发和低内存拦截，控制执行器风险。
