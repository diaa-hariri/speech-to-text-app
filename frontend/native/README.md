# Native build — whisper.cpp wrapper

The Dart side loads a shared library named:

| Platform | Library file | Loaded via |
|---|---|---|
| Android | `libwhisper_wrapper.so`              | `DynamicLibrary.open('libwhisper_wrapper.so')` |
| iOS / macOS | `whisper_wrapper.framework`       | linked into the app bundle (process) |
| Windows | `whisper_wrapper.dll`                  | `DynamicLibrary.open('whisper_wrapper.dll')` |
| Linux | `libwhisper_wrapper.so`                  | `DynamicLibrary.open('libwhisper_wrapper.so')` |

You compile `libwhisper_wrapper.c` (in this folder) plus `whisper.cpp` into one shared library per platform.

## 1. Get whisper.cpp + a model

```bash
# from this `native/` directory
git clone https://github.com/ggerganov/whisper.cpp
cd whisper.cpp
# build a minimal static lib
cmake -B build -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF
cmake --build build --config Release -j

# fetch the base English model (~140 MB)
bash ./models/download-ggml-model.sh base.en
# produces whisper.cpp/models/ggml-base.en.bin
```

## 2. Place the model on the device

The Dart side looks for the model at `<app documents>/whisper-models/ggml-base.en.bin`.

- **Android:** `/data/data/<package>/app_flutter/whisper-models/ggml-base.en.bin`
- **iOS:** `<app sandbox>/Documents/whisper-models/ggml-base.en.bin`
- **Desktop:** the platform's documents directory.

For local dev, you can push it via `adb push`, drag it into a simulator's container, etc. For production, ship a download UI on first launch (out of scope for Phase 3).

## 3. Build the wrapper into the Flutter app

### Android (`android/app/src/main/cpp/CMakeLists.txt`)

```cmake
cmake_minimum_required(VERSION 3.18.1)
project(whisper_wrapper)

set(WHISPER_DIR ${CMAKE_SOURCE_DIR}/../../../../../native/whisper.cpp)
add_subdirectory(${WHISPER_DIR} whisper_build)

add_library(whisper_wrapper SHARED
    ${CMAKE_SOURCE_DIR}/../../../../../native/libwhisper_wrapper.c
)
target_include_directories(whisper_wrapper PRIVATE
    ${WHISPER_DIR}
    ${WHISPER_DIR}/include
    ${WHISPER_DIR}/ggml/include
)
target_link_libraries(whisper_wrapper whisper)
```

In `android/app/build.gradle`:

```gradle
android {
    defaultConfig {
        externalNativeBuild {
            cmake { cppFlags '-std=c++17' }
        }
        ndk {
            abiFilters 'arm64-v8a', 'armeabi-v7a', 'x86_64'
        }
    }
    externalNativeBuild {
        cmake {
            path file('src/main/cpp/CMakeLists.txt')
            version '3.18.1'
        }
    }
}
```

The resulting `libwhisper_wrapper.so` is bundled automatically; Dart's `DynamicLibrary.open('libwhisper_wrapper.so')` finds it.

### iOS / macOS

Wrap whisper.cpp + `libwhisper_wrapper.c` in an Xcode framework target named `whisper_wrapper`, link it into the Runner target. With `DEFINES_MODULE = YES`, Dart resolves symbols from the running process — no `DynamicLibrary.open` argument needed (use `DynamicLibrary.process()`).

The whisper.cpp repo includes a CoreML-accelerated path that's worth enabling on iOS:

```bash
WHISPER_COREML=1 cmake --build build --config Release
```

### Windows / Linux desktop

Standard CMake build producing `whisper_wrapper.dll` / `libwhisper_wrapper.so`. Place next to the app executable.

## 4. Verify

`flutter run` and watch the console for one of:

```
WhisperLocal: ready (model=ggml-base.en.bin, threads=4)
```

or

```
WhisperLocal: model not found at <path> — local transcription disabled
```

The pipeline fails open: if the lib or the model is missing, recordings go straight to the cloud route.
