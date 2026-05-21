#pragma once

#ifdef _WIN32
#define QUANT_AGENT_EXPORT extern "C" __declspec(dllexport)
#else
#define QUANT_AGENT_EXPORT extern "C" __attribute__((visibility("default")))
#endif

QUANT_AGENT_EXPORT const char* quant_agent_runtime_status();
QUANT_AGENT_EXPORT int quant_agent_can_load_model(const char* model_dir);
QUANT_AGENT_EXPORT int quant_agent_cpu_supports_sme2();
QUANT_AGENT_EXPORT void quant_agent_set_sme2_enabled(int enabled);
QUANT_AGENT_EXPORT int quant_agent_init(const char* model_dir);
QUANT_AGENT_EXPORT int quant_agent_start_load(const char* model_dir);
QUANT_AGENT_EXPORT int quant_agent_load_state();
QUANT_AGENT_EXPORT const char* quant_agent_generate(const char* prompt, int max_new_tokens);
QUANT_AGENT_EXPORT int quant_agent_start_generate(const char* prompt, int max_new_tokens);
QUANT_AGENT_EXPORT int quant_agent_generation_state();
QUANT_AGENT_EXPORT int quant_agent_generation_active();
QUANT_AGENT_EXPORT const char* quant_agent_generation_output();
QUANT_AGENT_EXPORT void quant_agent_stop();
QUANT_AGENT_EXPORT void quant_agent_release();
QUANT_AGENT_EXPORT void quant_agent_free_string(const char* value);
