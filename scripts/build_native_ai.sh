#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${ROOT_DIR}/build/speechie_core_ai"
THIRD_PARTY_DIR="${ROOT_DIR}/build/third_party"
TEST_MODELS_DIR="${ROOT_DIR}/build/test_models"

SHERPA_VERSION="${SHERPA_VERSION:-v2.0.4}"
ENABLE_WHISPER="${SPEECHIE_ENABLE_WHISPER:-ON}"
ENABLE_LLAMA="${SPEECHIE_ENABLE_LLAMA:-ON}"
ENABLE_SHERPA="${SPEECHIE_ENABLE_SHERPA:-ON}"
ENABLE_METAL="${SPEECHIE_ENABLE_METAL:-OFF}"
ENABLE_VULKAN="${SPEECHIE_ENABLE_VULKAN:-OFF}"
ENABLE_CUDA="${SPEECHIE_ENABLE_CUDA:-OFF}"
DOWNLOAD_TEST_MODELS=0
RUN_TESTS=1
BUILD_TYPE="${CMAKE_BUILD_TYPE:-Release}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Builds native/speechie_core with real whisper.cpp + llama.cpp + sherpa-onnx
using isolated backend shared modules (zero ggml symbol collisions).

Options:
  --build-dir <path>       Build directory (default: build/speechie_core_ai)
  --build-type <type>      CMake build type (default: Release)
  --sherpa-version <tag>   sherpa-onnx GitHub release tag (default: v2.0.4)
  --no-whisper             Disable whisper.cpp backend
  --no-llama               Disable llama.cpp backend
  --no-sherpa              Disable sherpa-onnx diarization backend
  --metal                  Enable Metal GPU backend (macOS)
  --vulkan                 Enable Vulkan GPU backend (Linux/Windows/Android)
  --cuda                   Enable CUDA GPU backend (Linux/Windows)
  --download-test-models   Download tiny real test models into build/test_models/
  --skip-tests             Do not run ctest after building
  -h, --help               Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-dir) BUILD_DIR="$2"; shift 2 ;;
    --build-type) BUILD_TYPE="$2"; shift 2 ;;
    --sherpa-version) SHERPA_VERSION="$2"; shift 2 ;;
    --no-whisper) ENABLE_WHISPER="OFF"; shift ;;
    --no-llama) ENABLE_LLAMA="OFF"; shift ;;
    --no-sherpa) ENABLE_SHERPA="OFF"; shift ;;
    --metal) ENABLE_METAL="ON"; shift ;;
    --vulkan) ENABLE_VULKAN="ON"; shift ;;
    --cuda) ENABLE_CUDA="ON"; shift ;;
    --download-test-models) DOWNLOAD_TEST_MODELS=1; shift ;;
    --skip-tests) RUN_TESTS=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

UNAME_S="$(uname -s)"
UNAME_M="$(uname -m)"

if [[ "${UNAME_S}" == "Darwin" && "${ENABLE_METAL}" == "OFF" ]]; then
  if [[ "${ENABLE_WHISPER}" == "ON" || "${ENABLE_LLAMA}" == "ON" ]]; then
    ENABLE_METAL="ON"
  fi
fi

SHERPA_DIR="${SPEECHIE_SHERPA_DIR:-${THIRD_PARTY_DIR}/sherpa-onnx}"

if [[ "${ENABLE_SHERPA}" == "ON" ]]; then
  if [[ ! -f "${SHERPA_DIR}/include/sherpa-onnx/c-api/c-api.h" ]]; then
    echo "==> Fetching prebuilt sherpa-onnx ${SHERPA_VERSION} into ${SHERPA_DIR}"
    mkdir -p "${SHERPA_DIR}"
    SHERPA_ARCHIVE=""
    if [[ "${UNAME_S}" == "Linux" && "${UNAME_M}" == "x86_64" ]]; then
      SHERPA_ARCHIVE="sherpa-onnx-${SHERPA_VERSION}-linux-x64-shared-no-tts.tar.bz2"
    elif [[ "${UNAME_S}" == "Linux" && ("${UNAME_M}" == "aarch64" || "${UNAME_M}" == "arm64") ]]; then
      SHERPA_ARCHIVE="sherpa-onnx-${SHERPA_VERSION}-linux-aarch64-shared-no-tts.tar.bz2"
    elif [[ "${UNAME_S}" == "Darwin" ]]; then
      SHERPA_ARCHIVE="sherpa-onnx-${SHERPA_VERSION}-osx-universal2-shared-no-tts.tar.bz2"
    else
      echo "ERROR: Automatic sherpa-onnx download not configured for ${UNAME_S}/${UNAME_M}." >&2
      echo "       Provide SPEECHIE_SHERPA_DIR pointing to a sherpa-onnx prefix with include/ and lib/." >&2
      exit 1
    fi
    SHERPA_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/${SHERPA_VERSION}/${SHERPA_ARCHIVE}"
    curl -fL --retry 3 "${SHERPA_URL}" | tar -xjf - --strip-components=1 -C "${SHERPA_DIR}"
  else
    echo "==> Reusing sherpa-onnx at ${SHERPA_DIR}"
  fi
fi

if [[ "${DOWNLOAD_TEST_MODELS}" == "1" ]]; then
  echo "==> Ensuring tiny real test models in ${TEST_MODELS_DIR}"
  mkdir -p "${TEST_MODELS_DIR}"
  if [[ ! -f "${TEST_MODELS_DIR}/ggml-tiny-q5_1.bin" ]]; then
    curl -fL --retry 3 \
      "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin" \
      -o "${TEST_MODELS_DIR}/ggml-tiny-q5_1.bin"
  fi
  if [[ ! -f "${TEST_MODELS_DIR}/jfk.wav" ]]; then
    curl -fL --retry 3 \
      "https://raw.githubusercontent.com/ggml-org/whisper.cpp/v1.9.6/samples/jfk.wav" \
      -o "${TEST_MODELS_DIR}/jfk.wav"
  fi
  if [[ ! -f "${TEST_MODELS_DIR}/SmolLM2-135M-Instruct-Q4_K_M.gguf" ]]; then
    curl -fL --retry 3 \
      "https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q4_K_M.gguf" \
      -o "${TEST_MODELS_DIR}/SmolLM2-135M-Instruct-Q4_K_M.gguf"
  fi
fi

CMAKE_GEN_ARGS=()
if command -v ninja >/dev/null 2>&1; then
  CMAKE_GEN_ARGS=(-G Ninja)
fi

CMAKE_ARGS=(
  -S "${ROOT_DIR}/native/speechie_core"
  -B "${BUILD_DIR}"
  "${CMAKE_GEN_ARGS[@]}"
  "-DCMAKE_BUILD_TYPE=${BUILD_TYPE}"
  "-DSPEECHIE_ENABLE_WHISPER=${ENABLE_WHISPER}"
  "-DSPEECHIE_ENABLE_LLAMA=${ENABLE_LLAMA}"
  "-DSPEECHIE_ENABLE_SHERPA=${ENABLE_SHERPA}"
  "-DSPEECHIE_ENABLE_METAL=${ENABLE_METAL}"
  "-DSPEECHIE_ENABLE_VULKAN=${ENABLE_VULKAN}"
  "-DSPEECHIE_ENABLE_CUDA=${ENABLE_CUDA}"
  "-DSPEECHIE_BUILD_TESTS=ON"
)

if [[ "${ENABLE_SHERPA}" == "ON" ]]; then
  CMAKE_ARGS+=("-DSPEECHIE_SHERPA_DIR=${SHERPA_DIR}")
fi
if [[ -n "${SPEECHIE_WHISPER_DIR:-}" ]]; then
  CMAKE_ARGS+=("-DSPEECHIE_WHISPER_DIR=${SPEECHIE_WHISPER_DIR}")
fi
if [[ -n "${SPEECHIE_LLAMA_DIR:-}" ]]; then
  CMAKE_ARGS+=("-DSPEECHIE_LLAMA_DIR=${SPEECHIE_LLAMA_DIR}")
fi

echo "==> Configuring speechie_core in ${BUILD_DIR}"
cmake "${CMAKE_ARGS[@]}"

NPROC="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)"
echo "==> Building speechie_core (parallel=${NPROC})"
cmake --build "${BUILD_DIR}" --config "${BUILD_TYPE}" --parallel "${NPROC}"

echo "==> Built libraries in ${BUILD_DIR}:"
ls -lh "${BUILD_DIR}"/lib* "${BUILD_DIR}"/*.dll 2>/dev/null || true

if [[ "${UNAME_S}" == "Linux" ]] && command -v nm >/dev/null 2>&1; then
  for backend in libspeechie_whisper_backend.so libspeechie_llama_backend.so; do
    if [[ -f "${BUILD_DIR}/${backend}" ]]; then
      ggml_leaks="$(nm -D --defined-only "${BUILD_DIR}/${backend}" | grep -c ' ggml_' || true)"
      echo "==> Exported ggml_* symbols in ${backend}: ${ggml_leaks}"
      if [[ "${ggml_leaks}" -ne 0 ]]; then
        echo "ERROR: ${backend} leaked ggml_* dynamic symbols!" >&2
        exit 1
      fi
    fi
  done
fi

if [[ "${RUN_TESTS}" == "1" ]]; then
  echo "==> Running C++ tests (ctest)"
  SPEECHIE_TEST_MODELS_DIR="${TEST_MODELS_DIR}" \
    ctest --test-dir "${BUILD_DIR}" --output-on-failure
fi
