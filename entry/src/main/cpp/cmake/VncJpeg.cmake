# Offline pinned JPEG library. Production never executes a download/build script.
set(REMOTEDESK_JPEG_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../../../../libs")
if(RDP_BUILD_TESTS)
    # Host tests compile the pinned C source, rather than accepting an unrelated
    # system JPEG version. CMake's directory is isolated from both OHOS ABIs.
    if(CMAKE_VERSION VERSION_LESS "3.14")
        message(FATAL_ERROR "Pinned JPEG host tests require CMake 3.14 or newer")
    endif()
    include(FetchContent)
    if(POLICY CMP0135)
        cmake_policy(SET CMP0135 NEW)
    endif()
    FetchContent_Declare(remotedesk_jpeg_source
        URL "${REMOTEDESK_JPEG_ROOT}/jpeg-turbo-source/libjpeg-turbo-3.2.1.tar.gz"
        URL_HASH SHA256=c27ad72a68da151177929aa969ae773a2da5ac2af9ce946079314fdac8cece7f)
    FetchContent_GetProperties(remotedesk_jpeg_source)
    if(NOT remotedesk_jpeg_source_POPULATED)
        FetchContent_Populate(remotedesk_jpeg_source)
    endif()
    # Upstream deliberately rejects add_subdirectory. Its standalone build
    # also keeps JPEG option/cache changes out of the native test project.
    include(ExternalProject)
    set(_jpeg_host_build "${CMAKE_BINARY_DIR}/remotedesk-jpeg-host")
    ExternalProject_Add(remotedesk_jpeg_host_build
        SOURCE_DIR "${remotedesk_jpeg_source_SOURCE_DIR}"
        BINARY_DIR "${_jpeg_host_build}"
        DOWNLOAD_COMMAND "" UPDATE_COMMAND ""
        CMAKE_ARGS -DCMAKE_BUILD_TYPE=Release -DENABLE_STATIC=ON -DENABLE_SHARED=OFF
            -DWITH_TURBOJPEG=ON -DWITH_JAVA=OFF -DWITH_JNA=OFF
            -DWITH_TOOLS=OFF -DWITH_TESTS=OFF -DWITH_SYSTEM_SPNG=OFF -DWITH_SYSTEM_ZLIB=OFF
            -DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}
        BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR> --target turbojpeg-static --parallel 8
        INSTALL_COMMAND ""
        BUILD_BYPRODUCTS "${_jpeg_host_build}/libturbojpeg.a")
    add_library(remotedesk_vnc_jpeg_dependency STATIC IMPORTED)
    set_target_properties(remotedesk_vnc_jpeg_dependency PROPERTIES
        IMPORTED_LOCATION "${_jpeg_host_build}/libturbojpeg.a"
        INTERFACE_INCLUDE_DIRECTORIES "${remotedesk_jpeg_source_SOURCE_DIR}/src")
    add_dependencies(remotedesk_vnc_jpeg_dependency remotedesk_jpeg_host_build)
else()
    if(NOT OHOS_ARCH MATCHES "^(arm64-v8a|x86_64)$")
        message(FATAL_ERROR "VNC JPEG requires a verified OHOS ABI")
    endif()
    set(_jpeg_abi "${REMOTEDESK_JPEG_ROOT}/jpeg-turbo-ohos/${OHOS_ARCH}")
    file(READ "${_jpeg_abi}/manifest.json" _jpeg_manifest)
    foreach(_jpeg_file "lib/libturbojpeg.a" "include/turbojpeg.h")
        string(REGEX MATCH "\"${_jpeg_file}\": \"([0-9a-f]+)\"" _match "${_jpeg_manifest}")
        set(_expected "${CMAKE_MATCH_1}")
        string(LENGTH "${_expected}" _length)
        file(SHA256 "${_jpeg_abi}/${_jpeg_file}" _actual)
        if(NOT _length EQUAL 64 OR NOT _actual STREQUAL _expected)
            message(FATAL_ERROR "VNC JPEG manifest mismatch: ${OHOS_ARCH}/${_jpeg_file}")
        endif()
    endforeach()
    add_library(remotedesk_vnc_jpeg_dependency STATIC IMPORTED)
    set_target_properties(remotedesk_vnc_jpeg_dependency PROPERTIES
        IMPORTED_LOCATION "${_jpeg_abi}/lib/libturbojpeg.a"
        INTERFACE_INCLUDE_DIRECTORIES "${_jpeg_abi}/include")
endif()
