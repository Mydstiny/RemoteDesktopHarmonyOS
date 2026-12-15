# CMakeLists.txt — 原生 C++ 测试构建配置

cmake_minimum_required(VERSION 3.5.0)
project(rdp_tests)

set(CMAKE_CXX_STANDARD 17)

include_directories(
    ${CMAKE_CURRENT_SOURCE_DIR}/../../main/cpp
    ${CMAKE_CURRENT_SOURCE_DIR}/../../main/cpp/extensions
)

# 扩展注册中心测试
add_executable(extension_registry_test extension_registry_test.cpp)
target_link_libraries(extension_registry_test libhilog_ndk.z.so)
