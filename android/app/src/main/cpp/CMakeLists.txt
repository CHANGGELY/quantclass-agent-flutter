cmake_minimum_required(VERSION 3.18)
project(quant_agent_runtime_android LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(quant_agent_runtime SHARED
    ${CMAKE_CURRENT_LIST_DIR}/../../../../../native/quant_agent_runtime.cpp
)

if(NOT DEFINED MNN_SOURCE_DIR)
    if(DEFINED ENV{MNN_SOURCE_DIR})
        set(MNN_SOURCE_DIR "$ENV{MNN_SOURCE_DIR}")
    else()
        message(FATAL_ERROR "MNN_SOURCE_DIR is not set. Set it to the root of the MNN source tree before building Android native runtime.")
    endif()
endif()

target_include_directories(quant_agent_runtime PRIVATE
    ${CMAKE_CURRENT_LIST_DIR}/../../../../../native
    ${MNN_SOURCE_DIR}/include
    ${MNN_SOURCE_DIR}/express
    ${MNN_SOURCE_DIR}/source
    ${MNN_SOURCE_DIR}/tools
    ${MNN_SOURCE_DIR}/transformers/llm/engine/include
    ${MNN_SOURCE_DIR}/3rd_party
)

target_compile_definitions(quant_agent_runtime PRIVATE
    ANDROID
)

add_library(MNN SHARED IMPORTED)
set_target_properties(MNN PROPERTIES IMPORTED_LOCATION
    ${CMAKE_CURRENT_LIST_DIR}/../jniLibs/arm64-v8a/libMNN.so
)

find_library(log-lib log)
find_library(android-lib android)

target_link_libraries(quant_agent_runtime PRIVATE MNN ${android-lib} ${log-lib})
