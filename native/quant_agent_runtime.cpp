#include "quant_agent_runtime.h"

#include <atomic>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <ostream>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#ifdef __ANDROID__
#include <android/log.h>
#include "llm/llm.hpp"
#endif

namespace {
std::mutex g_mutex;
std::atomic_bool g_stop_requested{false};
std::atomic_bool g_generation_thread_active{false};
std::atomic_int g_load_state{0};  // 0 idle, 1 loading, 2 ready, 3 error
std::atomic_int g_generation_state{0};  // 0 idle, 1 generating, 2 finished, 3 error, 4 stopped
bool g_initialized = false;
bool g_sme2_enabled = true;
std::string g_model_dir;
std::string g_last_error;
std::string g_generation_output;

#ifdef __ANDROID__
void log_info(const std::string& message) {
  __android_log_print(ANDROID_LOG_INFO, "QuantAgentRuntime", "%s", message.c_str());
}

void log_error(const std::string& message) {
  __android_log_print(ANDROID_LOG_ERROR, "QuantAgentRuntime", "%s", message.c_str());
}
#else
void log_info(const std::string&) {}
void log_error(const std::string&) {}
#endif

const char* copy_string(const std::string& value) {
  const auto size = value.size() + 1;
  auto* buffer = new char[size];
  memcpy(buffer, value.c_str(), size);
  return buffer;
}

std::string safe_string(const char* value) {
  return value == nullptr ? std::string() : std::string(value);
}

bool is_utf8_continuation(unsigned char byte) {
  return (byte & 0xC0) == 0x80;
}

std::string utf8_prefix(const std::string& value) {
  size_t i = 0;
  size_t valid_end = 0;
  while (i < value.size()) {
    const unsigned char c = static_cast<unsigned char>(value[i]);
    size_t seq_len = 0;
    if (c <= 0x7F) {
      seq_len = 1;
    } else if ((c >> 5) == 0x6) {
      if (i + 1 >= value.size()) break;
      const unsigned char c1 = static_cast<unsigned char>(value[i + 1]);
      if (!is_utf8_continuation(c1) || c < 0xC2) break;
      seq_len = 2;
    } else if ((c >> 4) == 0xE) {
      if (i + 2 >= value.size()) break;
      const unsigned char c1 = static_cast<unsigned char>(value[i + 1]);
      const unsigned char c2 = static_cast<unsigned char>(value[i + 2]);
      if (!is_utf8_continuation(c1) || !is_utf8_continuation(c2)) break;
      if ((c == 0xE0 && c1 < 0xA0) || (c == 0xED && c1 >= 0xA0)) break;
      seq_len = 3;
    } else if ((c >> 3) == 0x1E) {
      if (i + 3 >= value.size()) break;
      const unsigned char c1 = static_cast<unsigned char>(value[i + 1]);
      const unsigned char c2 = static_cast<unsigned char>(value[i + 2]);
      const unsigned char c3 = static_cast<unsigned char>(value[i + 3]);
      if (!is_utf8_continuation(c1) || !is_utf8_continuation(c2) || !is_utf8_continuation(c3)) break;
      if ((c == 0xF0 && c1 < 0x90) || (c == 0xF4 && c1 >= 0x90) || c > 0xF4) break;
      seq_len = 4;
    } else {
      break;
    }
    i += seq_len;
    valid_end = i;
  }
  return value.substr(0, valid_end);
}

void replace_all(std::string& value, const std::string& from, const std::string& to) {
  size_t start = 0;
  while ((start = value.find(from, start)) != std::string::npos) {
    value.replace(start, from.length(), to);
    start += to.length();
  }
}

std::string build_status() {
  std::ostringstream stream;
  stream << "QuantAgent C++ runtime loaded";
  stream << " | initialized=" << (g_initialized ? "true" : "false");
  stream << " | load_state=";
  const int load_state = g_load_state.load();
  if (load_state == 1) {
    stream << "loading";
  } else if (load_state == 2) {
    stream << "ready";
  } else if (load_state == 3) {
    stream << "error";
  } else {
    stream << "idle";
  }
  stream << " | generation_state=";
  const int generation_state = g_generation_state.load();
  if (generation_state == 1) {
    stream << "generating";
  } else if (generation_state == 2) {
    stream << "finished";
  } else if (generation_state == 3) {
    stream << "error";
  } else if (generation_state == 4) {
    stream << "stopped";
  } else {
    stream << "idle";
  }
  stream << " | generation_active=" << (g_generation_thread_active.load() ? "true" : "false");
  if (!g_model_dir.empty()) {
    stream << " | model_dir=" << g_model_dir;
  }
  if (!g_last_error.empty()) {
    stream << " | last_error=" << g_last_error;
  }
  stream << " | sme2_enabled=" << (g_sme2_enabled ? "true" : "false");
  stream << " | sme2_supported=" << (quant_agent_cpu_supports_sme2() == 1 ? "true" : "false");
#ifdef __ANDROID__
  stream << " | backend=android-mnn";
#else
  stream << " | backend=windows-ffi";
#endif
  return stream.str();
}

class StreamingBuffer : public std::streambuf {
 public:
  int overflow(int ch) override {
    if (ch == EOF) {
      return EOF;
    }
    char value = static_cast<char>(ch);
    {
      std::lock_guard<std::mutex> lock(g_mutex);
      g_generation_output.push_back(value);
    }
    return ch;
  }

  std::streamsize xsputn(const char* s, std::streamsize n) override {
    if (s == nullptr || n <= 0) {
      return 0;
    }
    {
      std::lock_guard<std::mutex> lock(g_mutex);
      g_generation_output.append(s, static_cast<size_t>(n));
    }
    return n;
  }
};

bool model_files_present(const std::string& model_dir, std::string* error) {
  const std::filesystem::path root(model_dir);
#ifdef __ANDROID__
  std::error_code ec;
  if (!std::filesystem::exists(root, ec) || ec || !std::filesystem::is_directory(root, ec) || ec) {
    if (error != nullptr) {
      *error = "模型目录不存在、不可访问或不是目录: " + root.generic_string();
      if (ec) {
        *error += " | " + ec.message();
      }
    }
    return false;
  }
  const std::vector<const char*> required = {
      "llm_config.json",
      "llm.mnn",
      "llm.mnn.weight",
      "tokenizer.txt",
  };
  for (const char* file : required) {
    const auto path = root / file;
    ec.clear();
    if (!std::filesystem::exists(path, ec) || ec) {
      if (error != nullptr) {
        *error = "缺少模型文件: " + path.generic_string();
        if (ec) {
          *error += " | " + ec.message();
        }
      }
      return false;
    }
  }
  return true;
#else
  const std::vector<const char*> required = {
      "config.json",
      "llm_config.json",
      "llm.mnn",
      "llm.mnn.weight",
      "tokenizer.txt",
  };
  for (const char* file : required) {
    const auto path = root / file;
    if (!std::filesystem::exists(path)) {
      if (error != nullptr) {
        *error = "缺少模型文件: " + path.generic_string();
      }
      return false;
    }
  }
  return true;
#endif
}

#ifdef __ANDROID__
std::shared_ptr<MNN::Transformer::Llm> g_llm;
std::string g_runtime_path;

std::string runtime_config_json(const std::string& model_dir, int max_new_tokens) {
  const auto cache_dir = (std::filesystem::path(model_dir) / "mnn_cache").generic_string();
  std::ostringstream config;
  config
      << "{"
      << "\"backend_type\":\"cpu\","
      << "\"thread_num\":4,"
      << "\"precision\":\"low\","
      << "\"memory\":\"low\","
      << "\"power\":\"normal\","
      << "\"use_mmap\":false,"
      << "\"tmp_path\":\"" << cache_dir << "\","
      << "\"reuse_kv\":true,"
      << "\"prompt_cache\":true,"
      << "\"attention_mode\":8,"
      << "\"async\":false,"
      << "\"max_new_tokens\":" << max_new_tokens
      << "}";
  return config.str();
}

bool ensure_text_only_config(const std::string& model_dir, std::string* error) {
  const std::filesystem::path root(model_dir);
  const auto source_llm_config = root / "llm_config.json";
  const auto text_llm_config = root / "llm_config_text.json";
  const auto runtime_config = root / "runtime_text_config.json";

  std::ifstream input(source_llm_config);
  if (!input.is_open()) {
    if (error != nullptr) {
      *error = "无法读取 llm_config.json: " + source_llm_config.generic_string();
    }
    return false;
  }

  std::ostringstream buffer;
  buffer << input.rdbuf();
  std::string content = buffer.str();
  replace_all(content, "\"is_visual\": true", "\"is_visual\": false");
  replace_all(content, "\"has_deepstack\": true", "\"has_deepstack\": false");

  std::ofstream text_config_out(text_llm_config, std::ios::trunc);
  if (!text_config_out.is_open()) {
    if (error != nullptr) {
      *error = "无法写入文本模型配置: " + text_llm_config.generic_string();
    }
    return false;
  }
  text_config_out << content;

  std::ofstream runtime_config_out(runtime_config, std::ios::trunc);
  if (!runtime_config_out.is_open()) {
    if (error != nullptr) {
      *error = "无法写入运行时配置: " + runtime_config.generic_string();
    }
    return false;
  }
  runtime_config_out
      << "{"
      << "\"llm_config\":\"llm_config_text.json\","
      << "\"llm_model\":\"llm.mnn\","
      << "\"llm_weight\":\"llm.mnn.weight\","
      << "\"tokenizer_file\":\"tokenizer.txt\","
      << "\"backend_type\":\"cpu\","
      << "\"thread_num\":4,";
  runtime_config_out
      << "\"precision\":\"low\","
      << "\"memory\":\"low\","
      << "\"power\":\"low\","
      << "\"max_new_tokens\":8192,"
      << "\"sampler_type\":\"mixed\","
      << "\"temperature\":0.7,"
      << "\"topP\":0.9,"
      << "\"topK\":20,"
      << "\"jinja\":{\"context\":{\"enable_thinking\":false}}"
      << "}";
  g_runtime_path = runtime_config.generic_string();
  return true;
}

MNN::Transformer::ChatMessages build_messages(const std::string& prompt) {
  return {
      {"system", "你是 A 股量化教学答疑助手。优先保护用户原创策略隐私，回答要给出可执行步骤、风险边界和必要的验证方式。"},
      {"user", prompt},
  };
}
#endif
}  // namespace

const char* quant_agent_runtime_status() {
  std::lock_guard<std::mutex> lock(g_mutex);
  return copy_string(build_status());
}

int quant_agent_cpu_supports_sme2() {
#if defined(__ANDROID__) && defined(__aarch64__)
  std::ifstream cpuinfo("/proc/cpuinfo");
  std::ostringstream buffer;
  buffer << cpuinfo.rdbuf();
  const auto text = buffer.str();
  return text.find("sme2") != std::string::npos ? 1 : 0;
#else
  return 0;
#endif
}

void quant_agent_set_sme2_enabled(int enabled) {
  std::lock_guard<std::mutex> lock(g_mutex);
  g_sme2_enabled = enabled == 1;
}

int quant_agent_can_load_model(const char* model_dir) {
  try {
    const auto path = safe_string(model_dir);
    if (path.empty()) {
      g_last_error = "model_dir is empty";
      return 0;
    }
    std::string error;
    const auto ok = model_files_present(path, &error);
    if (!ok) {
      g_last_error = error;
    }
    return ok ? 1 : 0;
  } catch (const std::exception& ex) {
    g_last_error = ex.what();
    log_error("can_load exception: " + g_last_error);
    return 0;
  } catch (...) {
    g_last_error = "can_load unknown native exception";
    log_error(g_last_error);
    return 0;
  }
}

int quant_agent_init(const char* model_dir) {
  std::lock_guard<std::mutex> lock(g_mutex);
  g_load_state = 1;
  const auto path = safe_string(model_dir);
  if (path.empty()) {
    g_last_error = "model_dir is empty";
    g_load_state = 3;
    return 0;
  }
  std::error_code ec;
  if (!std::filesystem::exists(path, ec) || ec || !std::filesystem::is_directory(path, ec) || ec) {
    g_last_error = "model_dir does not exist, is not accessible, or is not a directory: " + path;
    if (ec) {
      g_last_error += " | " + ec.message();
    }
    g_load_state = 3;
    return 0;
  }
  std::string error;
  if (!model_files_present(path, &error)) {
    g_last_error = error;
    g_load_state = 3;
    return 0;
  }

#ifdef __ANDROID__
  if (!ensure_text_only_config(path, &error)) {
    g_last_error = error;
    g_load_state = 3;
    return 0;
  }
  g_llm.reset();
  try {
    log_info("quant_agent_init start: " + path);
    std::filesystem::create_directories(std::filesystem::path(path) / "mnn_cache");
    const auto config_path = g_runtime_path.empty() ? (std::filesystem::path(path) / "config.json").generic_string() : g_runtime_path;
    log_info("createLLM config: " + config_path);
    auto* raw = MNN::Transformer::Llm::createLLM(config_path);
    if (raw == nullptr) {
      g_last_error = "MNN createLLM 返回空指针";
      log_error(g_last_error);
      g_load_state = 3;
      return 0;
    }
    log_info("createLLM success");
    g_llm.reset(raw, MNN::Transformer::Llm::destroy);
    log_info("set_config start");
    g_llm->set_config(runtime_config_json(path, 8192));
    log_info("load start");
    if (!g_llm->load()) {
      g_llm.reset();
      g_last_error = "MNN Llm::load() 失败：模型文件可能损坏、内存不足，或当前 libMNN.so 不支持该模型需要的算子/后端";
      log_error(g_last_error);
      g_load_state = 3;
      return 0;
    }
    log_info("load success");
  } catch (const std::exception& ex) {
    g_llm.reset();
    g_last_error = ex.what();
    log_error("exception: " + g_last_error);
    g_load_state = 3;
    return 0;
  } catch (...) {
    g_llm.reset();
    g_last_error = "MNN 初始化出现未知 native 异常";
    log_error(g_last_error);
    g_load_state = 3;
    return 0;
  }
#endif

  g_model_dir = path;
  g_initialized = true;
  g_stop_requested = false;
  g_last_error.clear();
  g_load_state = 2;
  return 1;
}

int quant_agent_start_load(const char* model_dir) {
  const auto path = safe_string(model_dir);
  if (path.empty()) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "model_dir is empty";
    g_load_state = 3;
    return 0;
  }

  if (g_load_state.load() == 1) {
    return 1;
  }
  if (g_generation_thread_active.load() || g_generation_state.load() == 1) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "模型正在生成，暂不能重新加载";
    return 0;
  }

  {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_initialized = false;
    g_model_dir = path;
    g_last_error.clear();
  }
  g_load_state = 1;

  std::thread([path]() {
    log_info("async load thread start: " + path);
    const int ok = quant_agent_init(path.c_str());
    log_info(std::string("async load thread end: ") + (ok == 1 ? "ready" : "error"));
  }).detach();
  return 1;
}

int quant_agent_load_state() {
  return g_load_state.load();
}

const char* quant_agent_generate(const char* prompt, int max_new_tokens) {
  const auto question = safe_string(prompt);
  std::shared_ptr<MNN::Transformer::Llm> llm;
  std::string model_dir;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_initialized) {
      return copy_string("Local C++ runtime is not initialized. Start the model first.");
    }
    if (g_stop_requested) {
      return copy_string("Generation stopped.");
    }
    llm = g_llm;
    model_dir = g_model_dir;
  }

#ifdef __ANDROID__
  if (!llm) {
    return copy_string("本地模型尚未初始化。请先在设置页确认模型目录，并执行加载。");
  }
  try {
    g_stop_requested = false;
    llm->set_config(runtime_config_json(model_dir.empty() ? "." : model_dir, max_new_tokens > 0 ? max_new_tokens : 256));
    std::ostringstream output;
    llm->response(build_messages(question), &output, "<eop>", max_new_tokens > 0 ? max_new_tokens : 256);
    return copy_string(utf8_prefix(output.str()));
  } catch (const std::exception& ex) {
    g_last_error = ex.what();
    return copy_string("本地模型生成失败: " + g_last_error);
  } catch (...) {
    g_last_error = "nativeGenerate 出现未知异常";
    return copy_string("本地模型生成失败: " + g_last_error);
  }
#else
  std::ostringstream stream;
  stream << "# Local runtime connected\n\n";
  stream << "- Stage: Flutter -> C++ FFI bridge is active.\n";
  stream << "- Model dir: " << g_model_dir << "\n";
  stream << "- Max output tokens: " << max_new_tokens << "\n\n";
  stream << "## Next step\n\n";
  stream << "Replace this bridge response with MNN Qwen3.5-4B-MNN inference.\n";
  stream << "Current bridge is a validated placeholder, not real model output.\n\n";
  stream << "## Prompt preview\n\n";
  stream << question.substr(0, 500);
  return copy_string(stream.str());
#endif
}

int quant_agent_start_generate(const char* prompt, int max_new_tokens) {
  const auto question = safe_string(prompt);
  if (question.empty()) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "prompt is empty";
    g_generation_state = 3;
    return 0;
  }
  if (g_generation_thread_active.load() || g_generation_state.load() == 1) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "模型正在生成，暂不能重复发送";
    return 0;
  }
  if (g_load_state.load() != 2) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "模型尚未完成加载";
    g_generation_state = 3;
    return 0;
  }

  std::shared_ptr<MNN::Transformer::Llm> llm;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_initialized) {
      g_last_error = "Local C++ runtime is not initialized. Start the model first.";
      g_generation_state = 3;
      return 0;
    }
#ifdef __ANDROID__
    if (!g_llm) {
      g_last_error = "本地模型尚未初始化。请先启动模型。";
      g_generation_state = 3;
      return 0;
    }
#endif
    llm = g_llm;
    g_generation_output.clear();
    g_last_error.clear();
    g_stop_requested = false;
    g_generation_state = 1;
    g_generation_thread_active = true;
  }

  const int token_limit = max_new_tokens > 0 ? max_new_tokens : 256;
  std::thread([question, token_limit, llm]() {
    log_info("async generate thread start");
#ifdef __ANDROID__
    try {
      std::string model_dir;
      {
        std::lock_guard<std::mutex> lock(g_mutex);
        model_dir = g_model_dir.empty() ? "." : g_model_dir;
      }
      llm->set_config(runtime_config_json(model_dir, token_limit));
      StreamingBuffer buffer;
      std::ostream output(&buffer);
      llm->response(build_messages(question), &output, "<eop>", token_limit);
      const auto* context = llm->getContext();
      if (context != nullptr && context->status == MNN::Transformer::LlmStatus::USER_CANCEL) {
        g_generation_state = 4;
        log_info("async generate thread stopped");
      } else if (context != nullptr && context->status == MNN::Transformer::LlmStatus::INTERNAL_ERROR) {
        g_generation_state = 3;
        log_error("async generate thread internal error");
      } else if (context != nullptr && context->status == MNN::Transformer::LlmStatus::TIMEOUT) {
        g_generation_state = 3;
        log_error("async generate thread timeout");
      } else {
        g_generation_state = 2;
        log_info("async generate thread finished");
      }
    } catch (const std::exception& ex) {
      {
        std::lock_guard<std::mutex> lock(g_mutex);
        g_last_error = ex.what();
        if (g_generation_output.empty()) {
          g_generation_output = "本地模型生成失败: " + g_last_error;
        }
      }
      g_generation_state = 3;
      log_error("generate exception: " + g_last_error);
    } catch (...) {
      {
        std::lock_guard<std::mutex> lock(g_mutex);
        g_last_error = "nativeGenerate 出现未知异常";
        if (g_generation_output.empty()) {
          g_generation_output = "本地模型生成失败: " + g_last_error;
        }
      }
      g_generation_state = 3;
      log_error(g_last_error);
    }
#else
    {
      std::lock_guard<std::mutex> lock(g_mutex);
      g_generation_output = "Windows FFI bridge is active. Android device uses real MNN generation.";
    }
    g_generation_state = 2;
#endif
    g_generation_thread_active = false;
  }).detach();
  return 1;
}

int quant_agent_generation_state() {
  return g_generation_state.load();
}

int quant_agent_generation_active() {
  return g_generation_thread_active.load() ? 1 : 0;
}

const char* quant_agent_generation_output() {
  std::lock_guard<std::mutex> lock(g_mutex);
  if (g_generation_state.load() == 3 && g_generation_output.empty() && !g_last_error.empty()) {
    return copy_string("本地模型生成失败: " + g_last_error);
  }
  return copy_string(utf8_prefix(g_generation_output));
}

void quant_agent_stop() {
  g_stop_requested = true;
#ifdef __ANDROID__
  std::shared_ptr<MNN::Transformer::Llm> llm;
  {
    std::lock_guard<std::mutex> lock(g_mutex);
    llm = g_llm;
  }
  if (llm && llm->getContext() != nullptr) {
    const_cast<MNN::Transformer::LlmContext*>(llm->getContext())->status = MNN::Transformer::LlmStatus::USER_CANCEL;
  }
#endif
  if (g_generation_state.load() == 1) {
    g_generation_state = 4;
  }
}

void quant_agent_release() {
  if (g_generation_thread_active.load()) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "生成线程仍在收尾，请稍后再释放模型";
    return;
  }
  if (g_generation_state.load() == 1) {
    quant_agent_stop();
    std::lock_guard<std::mutex> lock(g_mutex);
    g_last_error = "生成线程停止中，请稍后再释放模型";
    return;
  }
  std::lock_guard<std::mutex> lock(g_mutex);
  g_initialized = false;
  g_model_dir.clear();
  g_stop_requested = false;
  g_last_error.clear();
  g_generation_output.clear();
  g_generation_state = 0;
  g_load_state = 0;
#ifdef __ANDROID__
  g_llm.reset();
  g_runtime_path.clear();
#endif
}

void quant_agent_free_string(const char* value) {
  delete[] value;
}
