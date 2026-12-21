cmake_minimum_required(VERSION 3.22.1)
project(graphite_whisper)

# whisper.cpp (MIT), unpacked into vendor/ and kept out of git for now.
set(WHISPER_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../../../vendor/src/whisper.cpp-1.9.6)

set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(WHISPER_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
# Phones from about 2018 on. Older ones would need a second, slower build.
set(GGML_CPU_ARM_ARCH "armv8.2-a+dotprod+fp16" CACHE STRING "" FORCE)
add_subdirectory(${WHISPER_DIR} whisper)

add_library(graphite_whisper SHARED whisper_jni.cpp)
target_compile_options(graphite_whisper PRIVATE -O3)
target_link_libraries(graphite_whisper whisper log)
