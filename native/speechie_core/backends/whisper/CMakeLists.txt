cmake_minimum_required(VERSION 3.22)
project(speechie_whisper_backend VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

option(SPEECHIE_ENABLE_METAL "Enable Metal GPU backend (macOS)" OFF)
option(SPEECHIE_ENABLE_VULKAN "Enable Vulkan GPU backend (Windows/Linux/Android)" OFF)
option(SPEECHIE_ENABLE_CUDA "Enable CUDA GPU backend (Windows/Linux)" OFF)
set(SPEECHIE_WHISPER_DIR "" CACHE PATH "Path to local whisper.cpp checkout")
set(SPEECHIE_WHISPER_GIT_TAG "v1.9.6" CACHE STRING "whisper.cpp git tag when fetching")
set(SPEECHIE_BACKEND_OUTPUT_DIR "${CMAKE_CURRENT_BINARY_DIR}" CACHE PATH "Output directory for built shared backend")

# Build whisper + ggml statically inside this isolated shared module so zero
# ggml_* symbols are exported or shared across backends.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_METAL ${SPEECHIE_ENABLE_METAL} CACHE BOOL "" FORCE)
set(GGML_VULKAN ${SPEECHIE_ENABLE_VULKAN} CACHE BOOL "" FORCE)
set(GGML_CUDA ${SPEECHIE_ENABLE_CUDA} CACHE BOOL "" FORCE)

set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(WHISPER_CURL OFF CACHE BOOL "" FORCE)
set(WHISPER_SDL2 OFF CACHE BOOL "" FORCE)

if(NOT SPEECHIE_WHISPER_DIR)
    include(FetchContent)
    FetchContent_Declare(
        whisper_cpp
        GIT_REPOSITORY https://github.com/ggml-org/whisper.cpp.git
        GIT_TAG ${SPEECHIE_WHISPER_GIT_TAG}
        GIT_SHALLOW TRUE
    )
    FetchContent_MakeAvailable(whisper_cpp)
else()
    add_subdirectory("${SPEECHIE_WHISPER_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/whisper_cpp" EXCLUDE_FROM_ALL)
endif()

add_library(speechie_whisper_backend SHARED
    whisper_backend.cpp
)

target_compile_definitions(speechie_whisper_backend PRIVATE SPEECHIE_WHISPER_BACKEND_BUILDING)
target_include_directories(speechie_whisper_backend PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/.."
    "${CMAKE_CURRENT_SOURCE_DIR}/../../include"
)
target_link_libraries(speechie_whisper_backend PRIVATE whisper)

set_target_properties(speechie_whisper_backend PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    LIBRARY_OUTPUT_DIRECTORY_MINSIZEREL "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY_DEBUG "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY_RELEASE "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    ARCHIVE_OUTPUT_DIRECTORY_MINSIZEREL "${SPEECHIE_BACKEND_OUTPUT_DIR}"
    MACOSX_RPATH ON
    INSTALL_NAME_DIR "@rpath"
)

if(APPLE)
    target_link_options(speechie_whisper_backend PRIVATE
        "-Wl,-exported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/whisper_backend.exports"
    )
elseif(UNIX AND NOT WIN32)
    target_link_options(speechie_whisper_backend PRIVATE
        "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/whisper_backend.map"
        "-Wl,--exclude-libs,ALL"
        "-Wl,-Bsymbolic"
    )
endif()
