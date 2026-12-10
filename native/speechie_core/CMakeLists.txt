cmake_minimum_required(VERSION 3.22)
project(speechie_core VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

option(SPEECHIE_ENABLE_WHISPER "Build with whisper.cpp ASR engine" OFF)
option(SPEECHIE_ENABLE_SHERPA "Build with sherpa-onnx speaker diarization" OFF)
option(SPEECHIE_ENABLE_LLAMA "Build with llama.cpp local LLM engine" OFF)
option(SPEECHIE_ENABLE_METAL "Enable Metal GPU backend (macOS)" OFF)
option(SPEECHIE_ENABLE_VULKAN "Enable Vulkan GPU backend (Windows/Linux/Android)" OFF)
option(SPEECHIE_ENABLE_CUDA "Enable CUDA GPU backend (Windows/Linux)" OFF)
option(SPEECHIE_BUILD_TESTS "Build speechie_core unit tests" ON)

set(SPEECHIE_WHISPER_DIR "" CACHE PATH "Path to local whisper.cpp checkout")
set(SPEECHIE_LLAMA_DIR "" CACHE PATH "Path to local llama.cpp checkout")
set(SPEECHIE_SHERPA_DIR "" CACHE PATH "Path to local sherpa-onnx install prefix")

if(APPLE AND (SPEECHIE_ENABLE_WHISPER OR SPEECHIE_ENABLE_LLAMA))
    set(SPEECHIE_ENABLE_METAL ON)
endif()

add_library(speechie_core SHARED
    src/audio_decoder.cpp
    src/speaker_align.cpp
    src/ai_engines.cpp
)

target_compile_definitions(speechie_core PRIVATE SPEECHIE_CORE_BUILDING)
target_include_directories(speechie_core
    PUBLIC
        $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
)

if(SPEECHIE_ENABLE_METAL)
    set(GGML_METAL ON CACHE BOOL "" FORCE)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_METAL)
endif()

if(SPEECHIE_ENABLE_VULKAN)
    set(GGML_VULKAN ON CACHE BOOL "" FORCE)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_VULKAN)
endif()

if(SPEECHIE_ENABLE_CUDA)
    set(GGML_CUDA ON CACHE BOOL "" FORCE)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_CUDA)
endif()

if(SPEECHIE_ENABLE_WHISPER)
    if(NOT SPEECHIE_WHISPER_DIR)
        include(FetchContent)
        FetchContent_Declare(
            whisper_cpp
            GIT_REPOSITORY https://github.com/ggml-org/whisper.cpp.git
            GIT_TAG v1.7.4
            GIT_SHALLOW TRUE
        )
        set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
        set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        FetchContent_MakeAvailable(whisper_cpp)
    else()
        add_subdirectory("${SPEECHIE_WHISPER_DIR}" "${CMAKE_BINARY_DIR}/whisper_cpp" EXCLUDE_FROM_ALL)
    endif()
    target_link_libraries(speechie_core PRIVATE whisper)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_WHISPER)
endif()

if(SPEECHIE_ENABLE_LLAMA)
    if(NOT SPEECHIE_LLAMA_DIR)
        include(FetchContent)
        FetchContent_Declare(
            llama_cpp
            GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
            GIT_TAG b4855
            GIT_SHALLOW TRUE
        )
        set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
        set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
        set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
        FetchContent_MakeAvailable(llama_cpp)
    else()
        add_subdirectory("${SPEECHIE_LLAMA_DIR}" "${CMAKE_BINARY_DIR}/llama_cpp" EXCLUDE_FROM_ALL)
    endif()
    target_link_libraries(speechie_core PRIVATE llama)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_LLAMA)
endif()

if(SPEECHIE_ENABLE_SHERPA)
    if(NOT SPEECHIE_SHERPA_DIR)
        message(FATAL_ERROR "SPEECHIE_SHERPA_DIR must point to a sherpa-onnx install prefix containing include/ and lib/")
    endif()
    target_include_directories(speechie_core PRIVATE "${SPEECHIE_SHERPA_DIR}/include")
    find_library(SHERPA_ONNX_C_API_LIB NAMES sherpa-onnx-c-api PATHS "${SPEECHIE_SHERPA_DIR}/lib" REQUIRED)
    target_link_libraries(speechie_core PRIVATE "${SHERPA_ONNX_C_API_LIB}")
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_SHERPA)
endif()

if(SPEECHIE_BUILD_TESTS)
    enable_testing()
    add_executable(speechie_core_tests tests/speechie_core_test.cpp)
    target_link_libraries(speechie_core_tests PRIVATE speechie_core)
    add_test(NAME speechie_core_tests COMMAND speechie_core_tests)
endif()
