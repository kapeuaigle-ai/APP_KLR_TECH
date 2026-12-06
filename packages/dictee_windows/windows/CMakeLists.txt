cmake_minimum_required(VERSION 3.14)
set(PROJECT_NAME "dictee_windows")
project(${PROJECT_NAME} LANGUAGES CXX)

# Nom imposé par Flutter : <paquet>_plugin.
set(PLUGIN_NAME "dictee_windows_plugin")

add_library(${PLUGIN_NAME} SHARED
  "dictee_windows_plugin.cpp"
  "include/dictee_windows/dictee_windows_plugin_c_api.h"
)

apply_standard_settings(${PLUGIN_NAME})
target_compile_features(${PLUGIN_NAME} PRIVATE cxx_std_17)
target_compile_options(${PLUGIN_NAME} PRIVATE /bigobj)
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")

# windowsapp : API WinRT (Windows.Media.SpeechRecognition) ; sapi : secours.
target_link_libraries(${PLUGIN_NAME} PRIVATE
  flutter flutter_wrapper_plugin windowsapp ole32 sapi)

set(dictee_windows_bundled_libraries "" PARENT_SCOPE)
