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
set(SPEECHIE_WHISPER_GIT_TAG "v1.9.6" CACHE STRING "whisper.cpp git tag when fetching")
set(SPEECHIE_LLAMA_GIT_TAG "v1.1.1" CACHE STRING "llama.cpp git tag when fetching")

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
    PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/backends"
)

if(APPLE)
    set_target_properties(speechie_core PROPERTIES
        MACOSX_RPATH ON
        INSTALL_NAME_DIR "@rpath"
        BUILD_RPATH "@loader_path"
        INSTALL_RPATH "@loader_path"
    )
elseif(UNIX AND NOT WIN32)
    set_target_properties(speechie_core PROPERTIES
        BUILD_RPATH "$ORIGIN"
        INSTALL_RPATH "$ORIGIN"
    )
endif()

# On Android Gradle builds, CMAKE_LIBRARY_OUTPUT_DIRECTORY points to the ABI's
# obj/<abi> staging directory that gets packaged into the APK/AAB. Respect it
# when defined so speechie_core and all isolated backends are bundled cleanly.
if(DEFINED CMAKE_LIBRARY_OUTPUT_DIRECTORY AND NOT "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}" STREQUAL "")
    set(SPEECHIE_OUT_DIR "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}")
else()
    set(SPEECHIE_OUT_DIR "${CMAKE_CURRENT_BINARY_DIR}")
endif()

# Place speechie_core in SPEECHIE_OUT_DIR across single- and multi-config generators.
set_target_properties(speechie_core PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${SPEECHIE_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY "${SPEECHIE_OUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY "${SPEECHIE_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${SPEECHIE_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${SPEECHIE_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SPEECHIE_OUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_MINSIZEREL "${SPEECHIE_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SPEECHIE_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SPEECHIE_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SPEECHIE_OUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${SPEECHIE_OUT_DIR}"
)

if(SPEECHIE_ENABLE_METAL)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_METAL)
endif()

if(SPEECHIE_ENABLE_VULKAN)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_VULKAN)
endif()

if(SPEECHIE_ENABLE_CUDA)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_CUDA)
endif()

# Forward toolchain, compiler, architecture, and GPU flags to isolated backend builds.
function(speechie_collect_backend_cmake_args OUT_VAR)
    set(_args
        "-DSPEECHIE_ENABLE_METAL=${SPEECHIE_ENABLE_METAL}"
        "-DSPEECHIE_ENABLE_VULKAN=${SPEECHIE_ENABLE_VULKAN}"
        "-DSPEECHIE_ENABLE_CUDA=${SPEECHIE_ENABLE_CUDA}"
        "-DSPEECHIE_BACKEND_OUTPUT_DIR=${SPEECHIE_OUT_DIR}"
    )
    if(CMAKE_BUILD_TYPE)
        list(APPEND _args "-DCMAKE_BUILD_TYPE=${CMAKE_BUILD_TYPE}")
    endif()
    if(CMAKE_C_COMPILER)
        list(APPEND _args "-DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}")
    endif()
    if(CMAKE_CXX_COMPILER)
        list(APPEND _args "-DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}")
    endif()
    if(CMAKE_MAKE_PROGRAM)
        list(APPEND _args "-DCMAKE_MAKE_PROGRAM=${CMAKE_MAKE_PROGRAM}")
    endif()
    if(CMAKE_TOOLCHAIN_FILE)
        list(APPEND _args "-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}")
    endif()
    if(ANDROID_ABI)
        list(APPEND _args "-DANDROID_ABI=${ANDROID_ABI}")
    endif()
    if(ANDROID_PLATFORM)
        list(APPEND _args "-DANDROID_PLATFORM=${ANDROID_PLATFORM}")
    endif()
    if(ANDROID_STL)
        list(APPEND _args "-DANDROID_STL=${ANDROID_STL}")
    endif()
    if(ANDROID_NDK)
        list(APPEND _args "-DANDROID_NDK=${ANDROID_NDK}")
    endif()
    if(CMAKE_PREFIX_PATH)
        string(REPLACE ";" "|" _prefix_paths "${CMAKE_PREFIX_PATH}")
        list(APPEND _args "-DCMAKE_PREFIX_PATH=${_prefix_paths}")
    endif()
    if(CMAKE_OSX_ARCHITECTURES)
        # Use '|' so ExternalProject_Add(LIST_SEPARATOR |) preserves multi-arch "arm64;x86_64".
        string(REPLACE ";" "|" _osx_arches "${CMAKE_OSX_ARCHITECTURES}")
        list(APPEND _args "-DCMAKE_OSX_ARCHITECTURES=${_osx_arches}")
    endif()
    if(CMAKE_OSX_DEPLOYMENT_TARGET)
        list(APPEND _args "-DCMAKE_OSX_DEPLOYMENT_TARGET=${CMAKE_OSX_DEPLOYMENT_TARGET}")
    endif()
    set(${OUT_VAR} "${_args}" PARENT_SCOPE)
endfunction()

if(SPEECHIE_ENABLE_WHISPER OR SPEECHIE_ENABLE_LLAMA)
    include(ExternalProject)
    include(ProcessorCount)
    ProcessorCount(_speechie_ncpu)
    if(NOT _speechie_ncpu OR _speechie_ncpu LESS 1)
        set(_speechie_ncpu 2)
    endif()
endif()

if(SPEECHIE_ENABLE_WHISPER)
    speechie_collect_backend_cmake_args(_whisper_cmake_args)
    list(APPEND _whisper_cmake_args
        "-DSPEECHIE_WHISPER_DIR=${SPEECHIE_WHISPER_DIR}"
        "-DSPEECHIE_WHISPER_GIT_TAG=${SPEECHIE_WHISPER_GIT_TAG}"
    )

    set(_whisper_so
        "${SPEECHIE_OUT_DIR}/${CMAKE_SHARED_LIBRARY_PREFIX}speechie_whisper_backend${CMAKE_SHARED_LIBRARY_SUFFIX}"
    )
    set(_whisper_byproducts "${_whisper_so}")
    if(WIN32)
        set(_whisper_implib
            "${SPEECHIE_OUT_DIR}/${CMAKE_IMPORT_LIBRARY_PREFIX}speechie_whisper_backend${CMAKE_IMPORT_LIBRARY_SUFFIX}"
        )
        list(APPEND _whisper_byproducts "${_whisper_implib}")
    endif()

    set(_ext_gen_args CMAKE_GENERATOR "${CMAKE_GENERATOR}")
    if(CMAKE_GENERATOR_PLATFORM)
        list(APPEND _ext_gen_args CMAKE_GENERATOR_PLATFORM "${CMAKE_GENERATOR_PLATFORM}")
    endif()
    if(CMAKE_GENERATOR_TOOLSET)
        list(APPEND _ext_gen_args CMAKE_GENERATOR_TOOLSET "${CMAKE_GENERATOR_TOOLSET}")
    endif()

    ExternalProject_Add(speechie_whisper_backend_ext
        SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/backends/whisper"
        BINARY_DIR "${CMAKE_CURRENT_BINARY_DIR}/b/w"
        ${_ext_gen_args}
        LIST_SEPARATOR |
        CMAKE_ARGS ${_whisper_cmake_args}
        BUILD_COMMAND ${CMAKE_COMMAND} --build <BINARY_DIR> --config $<CONFIG> --parallel ${_speechie_ncpu}
        INSTALL_COMMAND ""
        BUILD_BYPRODUCTS ${_whisper_byproducts}
    )

    add_library(speechie_whisper_backend SHARED IMPORTED)
    set_target_properties(speechie_whisper_backend PROPERTIES
        IMPORTED_LOCATION "${_whisper_so}"
    )
    if(WIN32)
        set_target_properties(speechie_whisper_backend PROPERTIES
            IMPORTED_IMPLIB "${_whisper_implib}"
        )
    endif()
    add_dependencies(speechie_whisper_backend speechie_whisper_backend_ext)
    add_dependencies(speechie_core speechie_whisper_backend_ext)
    target_link_libraries(speechie_core PRIVATE speechie_whisper_backend)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_WHISPER)
endif()

if(SPEECHIE_ENABLE_LLAMA)
    speechie_collect_backend_cmake_args(_llama_cmake_args)
    list(APPEND _llama_cmake_args
        "-DSPEECHIE_LLAMA_DIR=${SPEECHIE_LLAMA_DIR}"
        "-DSPEECHIE_LLAMA_GIT_TAG=${SPEECHIE_LLAMA_GIT_TAG}"
    )

    set(_llama_so
        "${SPEECHIE_OUT_DIR}/${CMAKE_SHARED_LIBRARY_PREFIX}speechie_llama_backend${CMAKE_SHARED_LIBRARY_SUFFIX}"
    )
    set(_llama_byproducts "${_llama_so}")
    if(WIN32)
        set(_llama_implib
            "${SPEECHIE_OUT_DIR}/${CMAKE_IMPORT_LIBRARY_PREFIX}speechie_llama_backend${CMAKE_IMPORT_LIBRARY_SUFFIX}"
        )
        list(APPEND _llama_byproducts "${_llama_implib}")
    endif()

    set(_ext_gen_args CMAKE_GENERATOR "${CMAKE_GENERATOR}")
    if(CMAKE_GENERATOR_PLATFORM)
        list(APPEND _ext_gen_args CMAKE_GENERATOR_PLATFORM "${CMAKE_GENERATOR_PLATFORM}")
    endif()
    if(CMAKE_GENERATOR_TOOLSET)
        list(APPEND _ext_gen_args CMAKE_GENERATOR_TOOLSET "${CMAKE_GENERATOR_TOOLSET}")
    endif()

    ExternalProject_Add(speechie_llama_backend_ext
        SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/backends/llama"
        BINARY_DIR "${CMAKE_CURRENT_BINARY_DIR}/b/l"
        ${_ext_gen_args}
        LIST_SEPARATOR |
        CMAKE_ARGS ${_llama_cmake_args}
        BUILD_COMMAND ${CMAKE_COMMAND} --build <BINARY_DIR> --config $<CONFIG> --parallel ${_speechie_ncpu}
        INSTALL_COMMAND ""
        BUILD_BYPRODUCTS ${_llama_byproducts}
    )

    add_library(speechie_llama_backend SHARED IMPORTED)
    set_target_properties(speechie_llama_backend PROPERTIES
        IMPORTED_LOCATION "${_llama_so}"
    )
    if(WIN32)
        set_target_properties(speechie_llama_backend PROPERTIES
            IMPORTED_IMPLIB "${_llama_implib}"
        )
    endif()
    add_dependencies(speechie_llama_backend speechie_llama_backend_ext)
    add_dependencies(speechie_core speechie_llama_backend_ext)
    target_link_libraries(speechie_core PRIVATE speechie_llama_backend)
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_LLAMA)
endif()

if(SPEECHIE_ENABLE_SHERPA)
    if(NOT SPEECHIE_SHERPA_DIR)
        message(FATAL_ERROR "SPEECHIE_SHERPA_DIR must point to a sherpa-onnx install prefix containing include/ and lib/")
    endif()
    if(ANDROID_ABI AND EXISTS "${SPEECHIE_SHERPA_DIR}/jniLibs/${ANDROID_ABI}")
        set(_sherpa_lib_dir "${SPEECHIE_SHERPA_DIR}/jniLibs/${ANDROID_ABI}")
    else()
        set(_sherpa_lib_dir "${SPEECHIE_SHERPA_DIR}/lib")
    endif()

    target_include_directories(speechie_core PRIVATE "${SPEECHIE_SHERPA_DIR}/include")
    find_library(SHERPA_ONNX_C_API_LIB
        NAMES sherpa-onnx-c-api
        PATHS "${_sherpa_lib_dir}"
        NO_DEFAULT_PATH
        NO_CMAKE_FIND_ROOT_PATH
        REQUIRED
    )
    target_link_libraries(speechie_core PRIVATE "${SHERPA_ONNX_C_API_LIB}")
    target_compile_definitions(speechie_core PRIVATE SPEECHIE_HAS_SHERPA)

    if(UNIX AND NOT APPLE AND NOT WIN32)
        target_link_options(speechie_core PRIVATE "-Wl,-rpath-link,${_sherpa_lib_dir}")
    endif()

    # Copy sherpa-onnx + onnxruntime shared libraries next to libspeechie_core so
    # $ORIGIN / @loader_path / Android APK packaging resolves them automatically.
    file(GLOB _sherpa_runtime_libs
        "${_sherpa_lib_dir}/*sherpa-onnx-c-api*"
        "${_sherpa_lib_dir}/*onnxruntime*"
        "${SPEECHIE_SHERPA_DIR}/bin/*sherpa-onnx-c-api*"
        "${SPEECHIE_SHERPA_DIR}/bin/*onnxruntime*"
    )
    foreach(_rt_lib ${_sherpa_runtime_libs})
        if(NOT IS_DIRECTORY "${_rt_lib}" AND NOT "${_rt_lib}" MATCHES "\\.lib$")
            add_custom_command(TARGET speechie_core POST_BUILD
                COMMAND ${CMAKE_COMMAND} -E copy_if_different
                    "${_rt_lib}"
                    "$<TARGET_FILE_DIR:speechie_core>"
                COMMENT "Staging sherpa-onnx runtime library ${_rt_lib}"
            )
        endif()
    endforeach()
endif()

if(SPEECHIE_BUILD_TESTS)
    enable_testing()
    add_executable(speechie_core_tests tests/speechie_core_test.cpp)
    target_link_libraries(speechie_core_tests PRIVATE speechie_core)
    if(APPLE)
        set_target_properties(speechie_core_tests PROPERTIES BUILD_RPATH "@loader_path")
    elseif(UNIX AND NOT WIN32)
        set_target_properties(speechie_core_tests PROPERTIES BUILD_RPATH "$ORIGIN")
        if(SPEECHIE_ENABLE_SHERPA)
            target_link_options(speechie_core_tests PRIVATE "-Wl,-rpath-link,${SPEECHIE_SHERPA_DIR}/lib")
        endif()
    endif()
    add_test(NAME speechie_core_tests COMMAND speechie_core_tests)
endif()
