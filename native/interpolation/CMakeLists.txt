# libopx_interp: the frame interpolation engine mpv's vf_interpolate loads.
#   cmake -S native/interpolation -B <build> -DNCNN_SOURCE=<ncnn checkout with glslang>
cmake_minimum_required(VERSION 3.18)
project(opx_interp C CXX)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
set(NCNN_SOURCE "" CACHE PATH "ncnn checkout")
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)

# Everything runs on the GPU: no OpenMP and no per-CPU code.
foreach(option NCNN_BUILD_TOOLS NCNN_BUILD_EXAMPLES NCNN_BUILD_BENCHMARK NCNN_BUILD_TESTS NCNN_INSTALL_SDK
    NCNN_OPENMP NCNN_RUNTIME_CPU NCNN_AVX NCNN_AVX2 NCNN_AVX512 NCNN_ENABLE_LTO NCNN_INT8 NCNN_BF16 NCNN_PIXEL
    NCNN_PIXEL_ROTATE NCNN_PIXEL_AFFINE NCNN_PIXEL_DRAWING NCNN_C_API NCNN_PLATFORM_API NCNN_SYSTEM_GLSLANG)
  set(${option} OFF)
endforeach()
set(NCNN_VULKAN ON)
set(NCNN_SIMPLEVK ON) # opens the system's Vulkan loader when used
file(STRINGS ${NCNN_SOURCE}/src/CMakeLists.txt layers REGEX "^ncnn_add_layer\\(")
# The two networks' layers, and those that they use themselves.
set(used BinaryOp Concat Convolution Crop Deconvolution Eltwise Input Interp MemoryData PixelShuffle ReLU Sigmoid
  Slice Split Cast Flatten InnerProduct Packing Padding Reshape UnaryOp)
foreach(line IN LISTS layers)
  string(REGEX REPLACE "^ncnn_add_layer\\(([A-Za-z0-9_]+).*" "\\1" name "${line}")
  if(NOT name IN_LIST used)
    string(TOLOWER "${name}" name)
    set(WITH_LAYER_${name} OFF)
  endif()
endforeach()
add_subdirectory(${NCNN_SOURCE} ncnn EXCLUDE_FROM_ALL)
if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
  # With -ffast-math it would need glibc's libmvec, which an AppImage must not bundle.
  target_compile_options(ncnn PRIVATE -fno-tree-vectorize)
endif()

file(GLOB embedded CONFIGURE_DEPENDS shaders/*.comp *.param)
add_custom_command(OUTPUT embedded.h
  COMMAND ${CMAKE_COMMAND} -DOUT=${CMAKE_CURRENT_BINARY_DIR}/embedded.h -DDIR=${CMAKE_CURRENT_SOURCE_DIR}
    -P ${CMAKE_CURRENT_SOURCE_DIR}/embed.cmake
  DEPENDS embed.cmake ${embedded})
add_library(opx_interp SHARED opx_interp.cpp warp_layer.cpp ${CMAKE_CURRENT_BINARY_DIR}/embedded.h)
target_include_directories(opx_interp PRIVATE ${CMAKE_CURRENT_BINARY_DIR} ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(opx_interp PRIVATE ncnn)
if(UNIX AND NOT APPLE)
  target_link_options(opx_interp PRIVATE -Wl,--exclude-libs,ALL -Wl,--gc-sections -Wl,-Bsymbolic -Wl,-z,defs
    -static-libstdc++ -static-libgcc)
endif()

add_executable(opx_interp_check EXCLUDE_FROM_ALL check.cpp)
target_link_libraries(opx_interp_check PRIVATE opx_interp)
