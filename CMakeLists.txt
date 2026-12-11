cmake_minimum_required(VERSION 3.25)
project(ForzaHorizon LANGUAGES CXX OBJCXX)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(rexglue 0.13.1 EXACT REQUIRED CONFIG)
rexglue_project(ForzaHorizon OUTPUT_DIR generated/default)
set_source_files_properties(generated/default/ForzaHorizon_register.cpp PROPERTIES HEADER_FILE_ONLY TRUE)
set_source_files_properties(src/graphics_settings.mm src/launcher_macos.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
add_executable(ForzaHorizon MACOSX_BUNDLE
  src/main.cpp
  src/contact_solver.cpp
  src/engine_config.cpp
  src/iso_extractor.cpp
  src/graphics_settings.mm
  src/launcher_macos.mm)
set_target_properties(ForzaHorizon PROPERTIES
  MACOSX_BUNDLE_BUNDLE_NAME "Forza Horizon"
  MACOSX_BUNDLE_GUI_IDENTIFIER "local.srishantkumar.forzahorizon"
  MACOSX_BUNDLE_ICON_FILE "ForzaHorizon.icns"
  MACOSX_BUNDLE_SHORT_VERSION_STRING "1.0.0"
  MACOSX_BUNDLE_BUNDLE_VERSION "1"
  MACOSX_BUNDLE_COPYRIGHT "Port by Srishant Kumar (https://github.com/SrishantKumar)"
  BUILD_WITH_INSTALL_RPATH TRUE INSTALL_RPATH "@executable_path")
rexglue_setup_target(ForzaHorizon)
target_link_libraries(ForzaHorizon PRIVATE
  "-framework Metal"
  "-framework Cocoa"
  "-framework WebKit"
  "-framework UniformTypeIdentifiers")
set(runtime_dir "${PROJECT_SOURCE_DIR}/runtime/mac-arm64")
set(forza_runtime
  "${runtime_dir}/librexgpu-xenos-vulkan.dylib"
  "${runtime_dir}/librexui-sdl3.dylib"
  "${runtime_dir}/librexkernel.dylib"
  "${runtime_dir}/librexxam.dylib")
set_property(TARGET ForzaHorizon APPEND PROPERTY LINK_DEPENDS ${forza_runtime})
add_custom_command(TARGET ForzaHorizon POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${forza_runtime} "$<TARGET_FILE_DIR:ForzaHorizon>"
  COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_BUNDLE_DIR:ForzaHorizon>/Contents/Resources"
  COMMAND "${CMAKE_COMMAND}" -E remove_directory "$<TARGET_BUNDLE_DIR:ForzaHorizon>/Contents/Resources/game"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${PROJECT_SOURCE_DIR}/resources/ForzaHorizon.icns"
    "$<TARGET_BUNDLE_DIR:ForzaHorizon>/Contents/Resources/ForzaHorizon.icns"
  COMMAND /usr/bin/rsync -rt --delete "${PROJECT_SOURCE_DIR}/resources/launcher/"
    "$<TARGET_BUNDLE_DIR:ForzaHorizon>/Contents/Resources/launcher"
  VERBATIM)
