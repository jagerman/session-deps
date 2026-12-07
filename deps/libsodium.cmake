set(LIBSODIUM_VERSION 1.0.22)
set(LIBSODIUM_MIRROR
  https://download.libsodium.org/libsodium/releases
  https://github.com/jedisct1/libsodium/releases/download/${LIBSODIUM_VERSION}-RELEASE)
set(LIBSODIUM_SOURCE libsodium-${LIBSODIUM_VERSION}.tar.gz)
set(LIBSODIUM_HASH SHA512=8f392de781f09578d9a32000a4198e8d199ab910743017af3b3c5cae8053f745bcc885a9417fcaffb03b832400d829aef3a93c065bbb77b92598d882b6dcf187)

if(MSVC)
    # ./configure needs a POSIX shell, which an MSVC build does not have, so build the Visual Studio
    # project libsodium ships for this instead.
    if(CMAKE_VS_MSBUILD_COMMAND)
        set(libsodium_msbuild "${CMAKE_VS_MSBUILD_COMMAND}")
    else()
        find_program(SESSIONDEPS_MSBUILD msbuild)
        if(NOT SESSIONDEPS_MSBUILD)
            message(FATAL_ERROR "libsodium: an MSVC build needs msbuild, which was not found")
        endif()
        set(libsodium_msbuild "${SESSIONDEPS_MSBUILD}")
    endif()

    if(CMAKE_VS_PLATFORM_NAME)
        set(libsodium_platform ${CMAKE_VS_PLATFORM_NAME})
    elseif(CMAKE_SIZEOF_VOID_P EQUAL 4)
        set(libsodium_platform Win32)
    elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(ARM64|aarch64)$")
        set(libsodium_platform ARM64)
    else()
        set(libsodium_platform x64)
    endif()

    # libsodium ships one project per Visual Studio release, and vs2022 is its newest.  That project
    # pins the VS 2022 toolset (v143), which a newer Visual Studio may not have installed, so it is
    # built with the consumer's toolset instead.  A bump that renames the folder fails the build.
    set(libsodium_vcxproj builds/msvc/vs2022/libsodium/libsodium.vcxproj)
    set(libsodium_toolset)
    if(CMAKE_VS_PLATFORM_TOOLSET)
        set(libsodium_toolset "/p:PlatformToolset=${CMAKE_VS_PLATFORM_TOOLSET}")
    endif()

    sessiondep_build_external(libsodium
        CONFIGURE_COMMAND ${CMAKE_COMMAND} -E echo_append
        BUILD_COMMAND ${libsodium_msbuild} ${libsodium_vcxproj} /nologo /m
          /p:Configuration=ReleaseLIB /p:Platform=${libsodium_platform} ${libsodium_toolset}
          "/p:OutDir=<SOURCE_DIR>/msvc-out/"
          "/p:SessionDepsRuntimeLibrary=${sessiondeps_msvc_runtime}"
          "/p:ForceImportBeforeCppTargets=${CMAKE_CURRENT_LIST_DIR}/extra/libsodium-msvc-runtime.props"
        INSTALL_COMMAND
          ${CMAKE_COMMAND} -E make_directory ${SESSIONDEPS_DESTDIR}/lib
          COMMAND ${CMAKE_COMMAND} -E copy <SOURCE_DIR>/msvc-out/libsodium.lib
            ${SESSIONDEPS_DESTDIR}/lib/libsodium.lib
          COMMAND ${CMAKE_COMMAND} -E copy src/libsodium/include/sodium.h ${SESSIONDEPS_DESTDIR}/include/
          COMMAND ${CMAKE_COMMAND} -E copy_directory src/libsodium/include/sodium
            ${SESSIONDEPS_DESTDIR}/include/sodium
        BUILD_BYPRODUCTS
          ${SESSIONDEPS_DESTDIR}/lib/libsodium.lib
          ${SESSIONDEPS_DESTDIR}/include/sodium.h
    )

    # Without SODIUM_STATIC the headers declare everything dllimport.  randombytes uses
    # RtlGenRandom, from advapi32.
    sessiondep_static_target(sessiondep_ext_libsodium libsodium libsodium.lib advapi32)
    target_compile_definitions(sessiondep_ext_libsodium INTERFACE SODIUM_STATIC)
else()
    sessiondep_build_external(libsodium
        CONFIGURE_COMMAND ./configure ${sessiondeps_cross_host} ${sessiondeps_cross_rc}
          --prefix=${SESSIONDEPS_DESTDIR} --disable-shared --enable-static
          --with-pic "CC=${sessiondeps_cc}" "CFLAGS=${sessiondeps_CFLAGS}"
    )

    sessiondep_static_simple(libsodium)
endif()
