cmake_minimum_required(VERSION 3.25)
project(ForzaHorizonMobile LANGUAGES C CXX OBJC OBJCXX)
if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
  message(FATAL_ERROR "Configure with -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos")
endif()
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(REXGLUE_ENABLE_TRACY OFF CACHE BOOL "")
set(REXGLUE_BUILD_TESTS OFF CACHE BOOL "")

set(root "${CMAKE_CURRENT_SOURCE_DIR}/..")
set(FORZA_SDK "${root}/build/ios-sdk-source" CACHE PATH "Patched ReXGlue v0.13.1 source")
add_subdirectory("${FORZA_SDK}" sdk EXCLUDE_FROM_ALL)

# System libc++ grows and releases strings passed across framework boundaries.
# Use its global new/delete throughout the iOS process, including SDK plugins.
foreach(module IN ITEMS rexbase rexppc rexkernel rexxam rexxbdm rexapp rexfilesystem
    rexhid rexapu rexui rexgpu rexapu-sdl3 rexhid-sdl3 rexui-sdl3 rexgpu-xenos-vulkan)
  get_target_property(module_sources ${module} SOURCES)
  list(FILTER module_sources EXCLUDE REGEX "rexglue_host_alloc_stub[.]cpp$")
  set_property(TARGET ${module} PROPERTY SOURCES "${module_sources}")
endforeach()

# The Darwin ucontext calls used by the POSIX backend fail on iPadOS.
get_target_property(base_sources rexbase SOURCES)
list(FILTER base_sources EXCLUDE REGEX "fiber_posix[.]cpp$")
set_property(TARGET rexbase PROPERTY SOURCES "${base_sources}")
target_sources(rexbase PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/fiber_arm64.cpp")
set_source_files_properties("${CMAKE_CURRENT_SOURCE_DIR}/fiber_arm64.cpp"
  TARGET_DIRECTORY rexbase PROPERTIES SKIP_PRECOMPILE_HEADERS ON)

# Recompiled guest code (isolated OBJECT library so PCH stays C++-only)
include("${root}/generated/default/sources.cmake")
list(FILTER GENERATED_SOURCES EXCLUDE REGEX "ForzaHorizon_register[.]cpp$")
add_library(ForzaHorizon_recompiled OBJECT ${GENERATED_SOURCES})
target_include_directories(ForzaHorizon_recompiled PRIVATE "${root}" "${root}/generated/default")
target_precompile_headers(ForzaHorizon_recompiled PRIVATE "${root}/generated/default/ForzaHorizon_pch.h")
target_compile_options(ForzaHorizon_recompiled PRIVATE -fasynchronous-unwind-tables)
target_link_libraries(ForzaHorizon_recompiled PRIVATE rexppc rexkernel rexbase)

set_source_files_properties(
  "${root}/src/graphics_settings.mm"
  "${root}/src/launcher_ios.mm"
  "${root}/src/touch_controller_ios.mm"
  PROPERTIES COMPILE_FLAGS "-fobjc-arc")

add_executable(ForzaHorizonMobile MACOSX_BUNDLE
  "${root}/src/main.cpp"
  "${root}/src/contact_solver.cpp"
  "${root}/src/engine_config.cpp"
  "${root}/src/iso_extractor.cpp"
  "${root}/src/graphics_settings.mm"
  "${root}/src/launcher_ios.mm"
  "${root}/src/touch_controller_ios.mm"
  $<TARGET_OBJECTS:ForzaHorizon_recompiled>)

target_include_directories(ForzaHorizonMobile PRIVATE
  "${root}"
  "${root}/src"
  "${root}/generated/default")
target_link_libraries(ForzaHorizonMobile PRIVATE
  rexapp rexxam rexxbdm rexxenos rexkernel rexppc rexbase SDL3::SDL3-shared
  "-fobjc-link-runtime"
  "-framework Foundation"
  "-framework UIKit"
  "-framework Metal"
  "-framework WebKit"
  "-framework UniformTypeIdentifiers"
  "-framework CoreGraphics"
  "-framework QuartzCore")

# Guest facade modules
function(forza_ios_facade target_name subdir)
  unset(GENERATED_SOURCES)
  include("${root}/generated/${subdir}/sources.cmake")
  add_library(${target_name} SHARED ${GENERATED_SOURCES})
  target_include_directories(${target_name} PRIVATE "${root}" "${root}/generated/${subdir}")
  target_precompile_headers(${target_name} PRIVATE "${root}/generated/${subdir}/ForzaHorizon_pch.h")
  target_compile_options(${target_name} PRIVATE -fasynchronous-unwind-tables)
  target_link_libraries(${target_name} PRIVATE rexkernel rexppc rexbase)
  set_target_properties(${target_name} PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_RPATH "@executable_path/Frameworks")
endfunction()

forza_ios_facade(ForzaHorizon_XMediaFacade_default xmediafacade)
forza_ios_facade(ForzaHorizon_SpeechFacade_default speechfacade)

add_dependencies(ForzaHorizonMobile
  rexfilesystem rexapu rexhid rexui rexgpu-xenos-vulkan rexui-sdl3 rexapu-sdl3 rexhid-sdl3
  ForzaHorizon_XMediaFacade_default ForzaHorizon_SpeechFacade_default)

set_target_properties(ForzaHorizonMobile PROPERTIES
  MACOSX_BUNDLE_GUI_IDENTIFIER local.srishantkumar.forzahorizon
  MACOSX_BUNDLE_BUNDLE_NAME "Forza Horizon"
  MACOSX_BUNDLE_BUNDLE_VERSION 12
  MACOSX_BUNDLE_SHORT_VERSION_STRING 1.0
  XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
  BUILD_WITH_INSTALL_RPATH TRUE
  INSTALL_RPATH "@executable_path/Frameworks")
set_property(TARGET ForzaHorizonMobile PROPERTY MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist")
