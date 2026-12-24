cmake_minimum_required(VERSION 3.20)

# Normalizes "./licenses"-style destinations (flat release layout).
if(POLICY CMP0177)
    cmake_policy(SET CMP0177 NEW)
endif()

# -----------------------------------------------------------------------------
# Compiler selection
# -----------------------------------------------------------------------------

if(NOT CMAKE_TOOLCHAIN_FILE)
    if(CMAKE_HOST_WIN32)
        # LLVM's exported Windows targets carry link.exe-style flags
        # (-INCLUDE:, -delayload:), which only the MSVC-style driver accepts.
        find_program(_CLANG NAMES clang-cl)
        set(_CLANGPP "${_CLANG}")
    else()
        find_program(_CLANG NAMES clang-20 clang-19 clang)
        find_program(_CLANGPP NAMES clang++-20 clang++-19 clang++)
    endif()

    # A compiler given with -DCMAKE_<LANG>_COMPILER takes precedence.
    if(_CLANG AND NOT CMAKE_C_COMPILER)
        set(CMAKE_C_COMPILER "${_CLANG}")
    endif()

    if(_CLANGPP AND NOT CMAKE_CXX_COMPILER)
        set(CMAKE_CXX_COMPILER "${_CLANGPP}")
    endif()
endif()

############ SET VERSION HERE ###############
project(kriol VERSION 1.17.1 LANGUAGES C CXX)

# -----------------------------------------------------------------------------
# Build configuration
# -----------------------------------------------------------------------------

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Debug CACHE STRING "Build type" FORCE)
endif()

option(KRIOL_STATIC "Statically link the kriol binary in Release builds" OFF)
# WASI output needs a WASI sysroot at build time, not yet set up on Windows.
if(WIN32)
    set(_KRIOL_ENABLE_WASM_DEFAULT OFF)
else()
    set(_KRIOL_ENABLE_WASM_DEFAULT ON)
endif()

option(KRIOL_ENABLE_WASM "Build the kriol compiler with wasm32-wasi output support" ${_KRIOL_ENABLE_WASM_DEFAULT})
option(KRIOL_WASI_ENABLE_GC "Build and embed Boehm GC for wasm32-wasi output" OFF)
option(KRIOL_USE_EMBEDDED_LLD "Use LLD as an embedded library for wasm32-wasi final linking" OFF)
option(KRIOL_ENABLE_FUZZING "Build libFuzzer targets for the Kriol compiler" OFF)
option(KRIOL_ENABLE_COVERAGE "Instrument the compiler for source-based code coverage (Clang)" OFF)

set(KRIOL_MINGW_SYSROOT "" CACHE PATH
    "Root of an llvm-mingw (msvcrt) toolchain; enables x86_64-windows output")
if(KRIOL_MINGW_SYSROOT)
    set(KRIOL_ENABLE_WINDOWS_TARGET ON)
else()
    set(KRIOL_ENABLE_WINDOWS_TARGET OFF)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(KRIOL_SYSTEM_LIBS)
if(UNIX)
    list(APPEND KRIOL_SYSTEM_LIBS m)
endif()

# -----------------------------------------------------------------------------
# macOS deployment target
# -----------------------------------------------------------------------------

# Generated programs link the embedded libgc archive compiled here; record its
# deployment target so the link step asks for the same one instead of letting
# whichever clang it finds apply that clang's own default. Not a user knob:
# -DCMAKE_OSX_DEPLOYMENT_TARGET sets it, as it already sets libgc's.
set(_KRIOL_MACOS_DEPLOYMENT_TARGET "")

if(APPLE)
    if(CMAKE_OSX_DEPLOYMENT_TARGET)
        set(_KRIOL_MACOS_DEPLOYMENT_TARGET "${CMAKE_OSX_DEPLOYMENT_TARGET}")
    else()
        # Probe the compiler the way the build invokes it for libgc: Apple's
        # clang infers the default target from the sysroot and the C flags, not
        # from the host alone, so a probe missing either measures something the
        # archive does not have.
        set(_KRIOL_PREDEFINE_ARGS "")
        if(CMAKE_OSX_SYSROOT)
            list(APPEND _KRIOL_PREDEFINE_ARGS -isysroot "${CMAKE_OSX_SYSROOT}")
        endif()

        separate_arguments(_KRIOL_C_FLAGS NATIVE_COMMAND "${CMAKE_C_FLAGS}")
        list(APPEND _KRIOL_PREDEFINE_ARGS ${_KRIOL_C_FLAGS} -dM -E -x c /dev/null)

        execute_process(
            COMMAND "${CMAKE_C_COMPILER}" ${_KRIOL_PREDEFINE_ARGS}
            OUTPUT_VARIABLE _KRIOL_C_PREDEFINES
            ERROR_QUIET
        )

        if(_KRIOL_C_PREDEFINES MATCHES "__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__ ([0-9]+)")
            math(EXPR _KRIOL_MACOS_MAJOR "${CMAKE_MATCH_1} / 10000")
            math(EXPR _KRIOL_MACOS_MINOR "${CMAKE_MATCH_1} / 100 % 100")
            set(_KRIOL_MACOS_DEPLOYMENT_TARGET "${_KRIOL_MACOS_MAJOR}.${_KRIOL_MACOS_MINOR}")
        endif()
    endif()

    if(_KRIOL_MACOS_DEPLOYMENT_TARGET)
        message(STATUS "macOS deployment target ${_KRIOL_MACOS_DEPLOYMENT_TARGET}")
    else()
        message(WARNING
            "Could not read the macOS deployment target of ${CMAKE_C_COMPILER}; "
            "linking generated programs may warn about the embedded libgc archive."
        )
    endif()
endif()

# -----------------------------------------------------------------------------
# Tools
# -----------------------------------------------------------------------------

find_program(CLANG_PROGRAM NAMES clang-20 clang-19 clang REQUIRED)
find_program(VALGRIND valgrind)

# -----------------------------------------------------------------------------
# LLVM
# -----------------------------------------------------------------------------

find_package(LLVM REQUIRED CONFIG)

message(STATUS "Found LLVM ${LLVM_PACKAGE_VERSION}")

# The Windows LLVM release archives record the DIA SDK library by the absolute
# path it had on LLVM's build machine; point it at the local Visual Studio copy.
if(WIN32 AND TARGET LLVMDebugInfoPDB)
    get_target_property(_KRIOL_PDB_LIBS LLVMDebugInfoPDB INTERFACE_LINK_LIBRARIES)

    if(_KRIOL_PDB_LIBS MATCHES "([^;]*diaguids\\.lib)" AND NOT EXISTS "${CMAKE_MATCH_1}")
        set(_KRIOL_STALE_DIAGUIDS "${CMAKE_MATCH_1}")

        set(_KRIOL_VS_DIRS "$ENV{VSINSTALLDIR}")
        set(_KRIOL_PROGRAM_FILES_X86 "ProgramFiles(x86)")
        set(_KRIOL_VSWHERE "$ENV{${_KRIOL_PROGRAM_FILES_X86}}/Microsoft Visual Studio/Installer/vswhere.exe")
        if(EXISTS "${_KRIOL_VSWHERE}")
            execute_process(
                COMMAND "${_KRIOL_VSWHERE}" -latest -products * -property installationPath
                OUTPUT_VARIABLE _KRIOL_VSWHERE_DIR
                OUTPUT_STRIP_TRAILING_WHITESPACE
            )
            list(APPEND _KRIOL_VS_DIRS "${_KRIOL_VSWHERE_DIR}")
        endif()

        set(_KRIOL_DIA_HINTS)
        foreach(_KRIOL_VS_DIR IN LISTS _KRIOL_VS_DIRS)
            list(APPEND _KRIOL_DIA_HINTS "${_KRIOL_VS_DIR}/DIA SDK/lib/amd64")
        endforeach()

        find_library(KRIOL_DIAGUIDS_LIBRARY diaguids HINTS ${_KRIOL_DIA_HINTS})
        if(NOT KRIOL_DIAGUIDS_LIBRARY)
            message(FATAL_ERROR
                "LLVM links against '${_KRIOL_STALE_DIAGUIDS}', which does not exist here.\n"
                "Install the Visual Studio C++ tools (they include the DIA SDK) or pass "
                "-DKRIOL_DIAGUIDS_LIBRARY=<path to diaguids.lib>."
            )
        endif()

        list(TRANSFORM _KRIOL_PDB_LIBS REPLACE ".*diaguids\\.lib$" "${KRIOL_DIAGUIDS_LIBRARY}")
        set_target_properties(LLVMDebugInfoPDB PROPERTIES INTERFACE_LINK_LIBRARIES "${_KRIOL_PDB_LIBS}")
        message(STATUS "Using DIA SDK: ${KRIOL_DIAGUIDS_LIBRARY}")
    endif()
endif()

# macOS has no system libzstd, so the Homebrew dylib LLVM links against would
# have to be installed on every machine; link its static archive instead.
if(APPLE AND TARGET zstd::libzstd_shared AND TARGET zstd::libzstd_static)
    get_target_property(_KRIOL_ZSTD_STATIC zstd::libzstd_static IMPORTED_LOCATION)
    set_target_properties(zstd::libzstd_shared PROPERTIES IMPORTED_LOCATION "${_KRIOL_ZSTD_STATIC}")
    message(STATUS "Linking zstd statically: ${_KRIOL_ZSTD_STATIC}")
endif()

set(KRIOL_LLVM_COMPONENTS
    core
    native
    linker
    bitreader
    passes
)

if(KRIOL_ENABLE_WASM)
    list(APPEND KRIOL_LLVM_COMPONENTS
        WebAssemblyCodeGen
        WebAssemblyDesc
        WebAssemblyInfo
        WebAssemblyUtils
    )
endif()

llvm_map_components_to_libnames(
    LLVM_LIBS
    ${KRIOL_LLVM_COMPONENTS}
)

separate_arguments(
    LLVM_DEFINITIONS_LIST
    UNIX_COMMAND
    "${LLVM_DEFINITIONS}"
)

list(FILTER LLVM_DEFINITIONS_LIST EXCLUDE REGEX "^-fno-exceptions$")
list(FILTER LLVM_DEFINITIONS_LIST EXCLUDE REGEX "^-std=")

set(KRIOL_LLD_LIBS)
if(KRIOL_USE_EMBEDDED_LLD)
    if(NOT KRIOL_ENABLE_WASM)
        message(FATAL_ERROR "KRIOL_USE_EMBEDDED_LLD requires KRIOL_ENABLE_WASM=ON")
    endif()

    string(REGEX MATCH "^[0-9]+" LLVM_VERSION_MAJOR "${LLVM_PACKAGE_VERSION}")

    find_path(
        LLD_INCLUDE_DIR
        lld/Common/Driver.h
        HINTS ${LLVM_INCLUDE_DIRS}
        REQUIRED
    )

    find_library(
        LLD_COMMON_LIBRARY
        NAMES lldCommon
        HINTS ${LLVM_LIBRARY_DIRS}
        REQUIRED
    )

    find_library(
        LLD_WASM_LIBRARY
        NAMES lldWasm
        HINTS ${LLVM_LIBRARY_DIRS}
        REQUIRED
    )

    find_library(
        LLVM_MONOLITHIC_LIBRARY
        NAMES LLVM-${LLVM_VERSION_MAJOR} LLVM
        HINTS ${LLVM_LIBRARY_DIRS}
        REQUIRED
    )

    set(LLVM_LIBS ${LLVM_MONOLITHIC_LIBRARY})

    list(APPEND KRIOL_LLD_LIBS
        ${LLD_WASM_LIBRARY}
        ${LLD_COMMON_LIBRARY}
    )

    message(STATUS "Using embedded LLD wasm linker")
    message(STATUS "  LLD include: ${LLD_INCLUDE_DIR}")
    message(STATUS "  LLD wasm lib: ${LLD_WASM_LIBRARY}")
    message(STATUS "  LLD common lib: ${LLD_COMMON_LIBRARY}")
    message(STATUS "  LLVM lib: ${LLVM_MONOLITHIC_LIBRARY}")
endif()

# -----------------------------------------------------------------------------
# Boehm GC
# -----------------------------------------------------------------------------

include(cmake/BoehmGC.cmake)

# -----------------------------------------------------------------------------
# Bison / Flex
# -----------------------------------------------------------------------------

find_package(BISON)
find_package(FLEX)

if(BISON_FOUND AND FLEX_FOUND)

    BISON_TARGET(
        KriolParser
        ${CMAKE_SOURCE_DIR}/rules/parser.y
        ${CMAKE_BINARY_DIR}/parser.cc
        DEFINES_FILE ${CMAKE_BINARY_DIR}/parser.hh
        COMPILE_FLAGS "-dt"
    )

    FLEX_TARGET(
        KriolScanner
        ${CMAKE_SOURCE_DIR}/rules/scanner.l
        ${CMAKE_BINARY_DIR}/scanner.cc
    )

    ADD_FLEX_BISON_DEPENDENCY(KriolScanner KriolParser)

    set(PARSER_SRC ${BISON_KriolParser_OUTPUTS})
    set(SCANNER_SRC ${FLEX_KriolScanner_OUTPUTS})

else()

    message(STATUS "Using pre-generated parser/scanner")

    set(PARSER_SRC  ${CMAKE_SOURCE_DIR}/parser.cc)
    set(SCANNER_SRC ${CMAKE_SOURCE_DIR}/scanner.cc)

endif()

# -----------------------------------------------------------------------------
# Sources
# -----------------------------------------------------------------------------

# main.cc includes it as "include/kriol/version.hh", found through the build
# directory's place on the include path.
configure_file(
    ${CMAKE_SOURCE_DIR}/include/kriol/version.hh.in
    ${CMAKE_BINARY_DIR}/include/kriol/version.hh
    @ONLY
)

set(KRIOL_CORE_SOURCES
    src/kriol/sema.cc
    src/kriol/global_init_order.cc
    src/kriol/type_rules.cc
    src/kriol/words.cc
    ${PARSER_SRC}
    ${SCANNER_SRC}
)

set(KRIOL_LLVM_SOURCES
    src/kriol/cli.cc
    src/kriol/module_loader.cc
    src/kriol/codegen.cc
    src/kriol/codegen_prelude.cc
    src/kriol/codegen_spia.cc
    src/kriol/codegen_spia_throw.cc
)

# -----------------------------------------------------------------------------
# Embedded resources
# -----------------------------------------------------------------------------

include(cmake/EmbeddedResources.cmake)

# -----------------------------------------------------------------------------
# Executable
# -----------------------------------------------------------------------------

add_library(
    kriol_core
    STATIC
    ${KRIOL_CORE_SOURCES}
    ${KRIOL_LLVM_SOURCES}
)

add_executable(
    kriol
    main.cc
)

add_executable(
    kriol_api_compile_memory_test
    EXCLUDE_FROM_ALL
    tests/api/compile_memory.cc
)

add_executable(
    kriol_spia_codegen_test
    EXCLUDE_FROM_ALL
    tests/api/spia_unreachable_throw.cc
)

add_executable(
    kriol_spia_locals_test
    EXCLUDE_FROM_ALL
    tests/api/spia_volatile_locals.cc
)

add_executable(
    kriol_type_model_test
    EXCLUDE_FROM_ALL
    tests/api/type_model.cc
)

add_executable(
    kriol_gc_runtime_test
    EXCLUDE_FROM_ALL
    tests/runtime/gc_stress.c
    runtime/kriol_runtime.c
)

add_executable(
    kriol_spia_runtime_test
    EXCLUDE_FROM_ALL
    tests/runtime/spia_runtime.c
    runtime/kriol_runtime.c
)

add_executable(
    kriol_compile_fuzz_smoke
    EXCLUDE_FROM_ALL
    tests/fuzz/compile_fuzz_smoke.cc
)

add_executable(
    kriol_compile_random_fuzz
    EXCLUDE_FROM_ALL
    tests/fuzz/compile_random_fuzz.cc
)

if(KRIOL_ENABLE_FUZZING)
    if(NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang")
        message(FATAL_ERROR "KRIOL_ENABLE_FUZZING requires Clang with libFuzzer support")
    endif()

    # Compiles the sources itself: libFuzzer needs them instrumented.
    add_executable(
        kriol_compile_fuzzer
        tests/fuzz/compile_fuzzer.cc
        ${KRIOL_CORE_SOURCES}
        ${KRIOL_LLVM_SOURCES}
    )
endif()

set_source_files_properties(
    ${KRIOL_LLVM_SOURCES}
    PROPERTIES COMPILE_OPTIONS "${LLVM_DEFINITIONS_LIST}"
)

add_dependencies(kriol_core kriol_embedded_resources)

if(KRIOL_ENABLE_FUZZING)
    add_dependencies(kriol_compile_fuzzer kriol_embedded_resources)
endif()

function(kriol_configure_target TARGET_NAME)
    target_include_directories(
        ${TARGET_NAME}
        BEFORE PRIVATE
        ${BDWGC_DIR}/include
    )

    target_include_directories(
        ${TARGET_NAME}
        PRIVATE
        ${CMAKE_SOURCE_DIR}
        ${CMAKE_BINARY_DIR}
        ${LLVM_INCLUDE_DIRS}
        ${LLD_INCLUDE_DIR}
    )

    if(CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
        target_compile_options(
            ${TARGET_NAME}
            PRIVATE
            $<$<CONFIG:Debug>:/W3>
        )
    else()
        target_compile_options(
            ${TARGET_NAME}
            PRIVATE
            $<$<CONFIG:Debug>:-g -Wall>
            $<$<CONFIG:Release>:-O2 -DNDEBUG>
        )
    endif()

    # The compiler recurses over the syntax tree: match Linux's 8 MiB stack.
    if(WIN32)
        if(CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
            target_link_options(${TARGET_NAME} PRIVATE /STACK:8388608)
        else()
            target_link_options(${TARGET_NAME} PRIVATE -Wl,--stack,8388608)
        endif()
    endif()

    target_compile_definitions(
        ${TARGET_NAME}
        PRIVATE
        KRIOL_ENABLE_WASM=$<BOOL:${KRIOL_ENABLE_WASM}>
        KRIOL_WASI_ENABLE_GC=$<BOOL:${KRIOL_WASI_ENABLE_GC}>
        KRIOL_USE_EMBEDDED_LLD=$<BOOL:${KRIOL_USE_EMBEDDED_LLD}>
        KRIOL_ENABLE_WINDOWS_TARGET=$<BOOL:${KRIOL_ENABLE_WINDOWS_TARGET}>
        KRIOL_WASI_TARGET="${KRIOL_WASI_TARGET}"
        KRIOL_MACOS_DEPLOYMENT_TARGET="${_KRIOL_MACOS_DEPLOYMENT_TARGET}"
    )
endfunction()

kriol_configure_target(kriol_core)
kriol_configure_target(kriol)
kriol_configure_target(kriol_api_compile_memory_test)
kriol_configure_target(kriol_spia_codegen_test)
kriol_configure_target(kriol_spia_locals_test)
kriol_configure_target(kriol_type_model_test)
kriol_configure_target(kriol_gc_runtime_test)
kriol_configure_target(kriol_spia_runtime_test)
kriol_configure_target(kriol_compile_fuzz_smoke)
kriol_configure_target(kriol_compile_random_fuzz)

if(KRIOL_ENABLE_FUZZING)
    kriol_configure_target(kriol_compile_fuzzer)
    target_compile_options(
        kriol_compile_fuzzer
        PRIVATE
        -fsanitize=fuzzer,address,undefined
        -fno-omit-frame-pointer
    )
    target_link_options(
        kriol_compile_fuzzer
        PRIVATE
        -fsanitize=fuzzer,address,undefined
    )
endif()

if(KRIOL_ENABLE_COVERAGE)
    if(NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang")
        message(FATAL_ERROR "KRIOL_ENABLE_COVERAGE requires Clang")
    endif()

    foreach(_KRIOL_COVERED_TARGET IN ITEMS
        kriol_core
        kriol
        kriol_api_compile_memory_test
        kriol_type_model_test
    )
        target_compile_options(${_KRIOL_COVERED_TARGET} PRIVATE -fprofile-instr-generate -fcoverage-mapping)
        target_link_options(${_KRIOL_COVERED_TARGET} PRIVATE -fprofile-instr-generate)
    endforeach()

    # The profile format changes between releases: use the tools of the same Clang.
    string(REGEX MATCH "^[0-9]+" _KRIOL_CLANG_MAJOR ${CMAKE_CXX_COMPILER_VERSION})
    get_filename_component(_KRIOL_CLANG_DIR ${CMAKE_CXX_COMPILER} DIRECTORY)
    find_program(KRIOL_LLVM_PROFDATA NAMES llvm-profdata-${_KRIOL_CLANG_MAJOR} llvm-profdata
                 HINTS ${_KRIOL_CLANG_DIR} REQUIRED)
    find_program(KRIOL_LLVM_COV NAMES llvm-cov-${_KRIOL_CLANG_MAJOR} llvm-cov
                 HINTS ${_KRIOL_CLANG_DIR} REQUIRED)
endif()

# -----------------------------------------------------------------------------
# Linking
# -----------------------------------------------------------------------------

if(KRIOL_STATIC AND CMAKE_BUILD_TYPE STREQUAL "Release" AND NOT WIN32)
    list(FILTER LLVM_LIBS EXCLUDE REGEX "z3")
    target_link_options(
        kriol
        PRIVATE
        -static-libgcc
        -static-libstdc++
    )
endif()

target_link_libraries(
    kriol_core
    PUBLIC
    ${KRIOL_LLD_LIBS}
    ${LLVM_LIBS}
    ${KRIOL_SYSTEM_LIBS}
)

foreach(_KRIOL_COMPILER_TARGET IN ITEMS
    kriol
    kriol_api_compile_memory_test
    kriol_spia_codegen_test
    kriol_spia_locals_test
    kriol_compile_fuzz_smoke
    kriol_compile_random_fuzz
)
    target_link_libraries(${_KRIOL_COMPILER_TARGET} PRIVATE kriol_core)
endforeach()

target_link_libraries(
    kriol_gc_runtime_test
    PRIVATE
    gc
)

target_link_libraries(
    kriol_spia_runtime_test
    PRIVATE
    gc
)

if(KRIOL_ENABLE_FUZZING)
    target_link_libraries(
        kriol_compile_fuzzer
        PRIVATE
        ${KRIOL_LLD_LIBS}
        ${LLVM_LIBS}
        ${KRIOL_SYSTEM_LIBS}
    )
endif()

add_custom_target(
    random-fuzz
    COMMAND
        $<TARGET_FILE:kriol_compile_random_fuzz>
    DEPENDS kriol_compile_random_fuzz
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
)

# -----------------------------------------------------------------------------
# Installation
# -----------------------------------------------------------------------------

# Release archives are flat: -DCMAKE_INSTALL_BINDIR=. -DCMAKE_INSTALL_DOCDIR=.

include(GNUInstallDirs)

install(TARGETS kriol RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

# kriol.exe links Windows programs with the ld.lld next to it.
if(WIN32 AND KRIOL_ENABLE_WINDOWS_TARGET)
    find_program(KRIOL_BUNDLED_LLD NAMES ld.lld HINTS ${LLVM_TOOLS_BINARY_DIR} NO_DEFAULT_PATH)
    if(NOT KRIOL_BUNDLED_LLD)
        message(FATAL_ERROR "ld.lld was not found in ${LLVM_TOOLS_BINARY_DIR}; it is installed next to kriol.exe")
    endif()
    install(PROGRAMS ${KRIOL_BUNDLED_LLD} DESTINATION ${CMAKE_INSTALL_BINDIR})
endif()

install(FILES LICENSE README.md CHANGELOG.md DESTINATION ${CMAKE_INSTALL_DOCDIR})

set(_KRIOL_LICENSE_DIR ${CMAKE_INSTALL_DOCDIR}/licenses)
install(FILES licenses/LLVM.txt DESTINATION ${_KRIOL_LICENSE_DIR})
install(FILES ${BDWGC_DIR}/README.QUICK DESTINATION ${_KRIOL_LICENSE_DIR} RENAME bdwgc.txt)

# The zstd archive linked on macOS comes from Homebrew, which keeps the
# license at the root of the package, next to lib/. The archive found is
# usually a link from the Homebrew prefix into that package.
if(_KRIOL_ZSTD_STATIC)
    file(REAL_PATH "${_KRIOL_ZSTD_STATIC}" _KRIOL_ZSTD_ARCHIVE)
    get_filename_component(_KRIOL_ZSTD_PREFIX "${_KRIOL_ZSTD_ARCHIVE}" DIRECTORY)
    get_filename_component(_KRIOL_ZSTD_PREFIX "${_KRIOL_ZSTD_PREFIX}" DIRECTORY)
    set(_KRIOL_ZSTD_LICENSE ${_KRIOL_ZSTD_PREFIX}/LICENSE)
    if(EXISTS ${_KRIOL_ZSTD_LICENSE})
        install(FILES ${_KRIOL_ZSTD_LICENSE} DESTINATION ${_KRIOL_LICENSE_DIR} RENAME zstd.txt)
    else()
        message(WARNING "zstd license not found at ${_KRIOL_ZSTD_LICENSE}; it will be missing from installs")
    endif()
endif()

if(KRIOL_ENABLE_WINDOWS_TARGET)
    set(_KRIOL_MINGW_LICENSE
        ${KRIOL_MINGW_SYSROOT}/x86_64-w64-mingw32/share/mingw32/COPYING.MinGW-w64-runtime.txt)
    if(NOT EXISTS ${_KRIOL_MINGW_LICENSE})
        message(FATAL_ERROR "MinGW-w64 runtime license not found at ${_KRIOL_MINGW_LICENSE}")
    endif()
    install(FILES ${_KRIOL_MINGW_LICENSE} DESTINATION ${_KRIOL_LICENSE_DIR} RENAME MinGW-w64-runtime.txt)
endif()

if(KRIOL_ENABLE_WASM)
    # Debian/Ubuntu wasi-libc package layout; other sysroots may lack it.
    set(_KRIOL_WASI_LICENSE ${KRIOL_WASI_SYSROOT}/share/doc/wasi-libc/copyright)
    if(EXISTS ${_KRIOL_WASI_LICENSE})
        install(FILES ${_KRIOL_WASI_LICENSE} DESTINATION ${_KRIOL_LICENSE_DIR} RENAME wasi-libc.txt)
    else()
        message(WARNING "wasi-libc license not found at ${_KRIOL_WASI_LICENSE}; it will be missing from installs")
    endif()
endif()

# -----------------------------------------------------------------------------
# Utility targets
# -----------------------------------------------------------------------------

if(VALGRIND)

    add_custom_target(
        valgrind
        COMMAND ${VALGRIND}
                --leak-check=full
                --show-leak-kinds=all
                --error-exitcode=1
                $<TARGET_FILE:kriol>
                "$ENV{KRIOL_FILE}"
        DEPENDS kriol
    )

endif()

if(KRIOL_ENABLE_COVERAGE)
    add_custom_target(
        coverage
        COMMAND
            ${CMAKE_COMMAND} -E env
            LLVM_PROFDATA=${KRIOL_LLVM_PROFDATA}
            LLVM_COV=${KRIOL_LLVM_COV}
            ${CMAKE_SOURCE_DIR}/scripts/coverage.sh
            ${CMAKE_BINARY_DIR}
        DEPENDS kriol kriol_api_compile_memory_test kriol_type_model_test
        WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
        USES_TERMINAL
    )
endif()

add_custom_target(
    check
    COMMAND
        $<TARGET_FILE:kriol_api_compile_memory_test>
    COMMAND
        $<TARGET_FILE:kriol_type_model_test>
    COMMAND
        $<TARGET_FILE:kriol_spia_codegen_test>
    COMMAND
        $<TARGET_FILE:kriol_spia_locals_test>
    COMMAND
        $<TARGET_FILE:kriol_gc_runtime_test>
    COMMAND
        $<TARGET_FILE:kriol_spia_runtime_test>
    COMMAND
        $<TARGET_FILE:kriol_compile_fuzz_smoke>
    COMMAND
        ${CMAKE_COMMAND} -E env KRIOL_ENABLE_WASM=$<BOOL:${KRIOL_ENABLE_WASM}>
        KRIOL_VERSION=${PROJECT_VERSION}
        ${CMAKE_SOURCE_DIR}/run_tests.sh
        $<TARGET_FILE:kriol>
        ${CMAKE_SOURCE_DIR}
    DEPENDS kriol kriol_api_compile_memory_test kriol_type_model_test kriol_spia_codegen_test kriol_spia_locals_test kriol_gc_runtime_test kriol_spia_runtime_test kriol_compile_fuzz_smoke
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
)
