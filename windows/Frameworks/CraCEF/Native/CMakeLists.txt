cmake_minimum_required(VERSION 3.21)
project(CraCefFetch LANGUAGES C CXX)

if(NOT WIN32 OR NOT MSVC OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
    message(FATAL_ERROR "The sandboxed probe requires Windows x64 MSVC.")
endif()

list(APPEND CMAKE_MODULE_PATH "${CEF_ROOT}/cmake")
set(USE_SANDBOX ON CACHE BOOL "Use CEF's Windows bootstrap sandbox" FORCE)
set(CEF_RUNTIME_LIBRARY_FLAG "/MD" CACHE STRING "Use the MSVC dynamic runtime" FORCE)
find_package(CEF REQUIRED)

add_subdirectory("${CEF_LIBCEF_DLL_WRAPPER_PATH}" cef-wrapper)
foreach(client IN ITEMS CraCefFetch CraCefPage)
    add_library(${client} SHARED "${client}.cpp")
    SET_LIBRARY_TARGET_PROPERTIES(${client})
    target_compile_features(${client} PRIVATE cxx_std_20)
    target_link_libraries(${client} PRIVATE
        libcef_dll_wrapper "${CEF_LIB_RELEASE}" ${CEF_STANDARD_LIBS} shell32)
    target_link_options(${client} PRIVATE /DELAYLOAD:libcef.dll)
    set_target_properties(${client} PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/native"
        RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/native")
endforeach()
target_sources(CraCefPage PRIVATE ../Transport/CraCefTransport.cpp)
set_property(SOURCE ../Transport/CraCefTransport.cpp APPEND PROPERTY COMPILE_OPTIONS /EHsc)
target_link_libraries(CraCefPage PRIVATE advapi32)
