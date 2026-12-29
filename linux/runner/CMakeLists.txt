cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

pkg_check_modules(LAYER_SHELL IMPORTED_TARGET gtk-layer-shell-0>=0.6)
pkg_check_modules(X11 REQUIRED IMPORTED_TARGET x11)
pkg_check_modules(XI REQUIRED IMPORTED_TARGET xi)
pkg_check_modules(JSONGLIB REQUIRED IMPORTED_TARGET json-glib-1.0)
pkg_check_modules(SQLITE REQUIRED IMPORTED_TARGET sqlite3)
pkg_check_modules(FONTCONFIG REQUIRED IMPORTED_TARGET fontconfig)
# Counts the frames of a game; without it the overlay shows no FPS.
pkg_check_modules(XCB_PRESENT IMPORTED_TARGET xcb xcb-present)
add_executable(tintcade-game-overlay "game_overlay.cc" "overlay_ui.cc"
  "overlay_panels.cc" "overlay_notes.cc" "overlay_widgets.cc"
  "overlay_system.cc" "steam_events.cc" "steam_web_helper.cc"
  "steam_windows.cc")
apply_standard_settings(tintcade-game-overlay)
target_compile_features(tintcade-game-overlay PRIVATE cxx_std_17)
target_link_libraries(tintcade-game-overlay PRIVATE
  PkgConfig::GTK
  PkgConfig::SOUP
  PkgConfig::JSONGLIB
  PkgConfig::X11
  PkgConfig::XI
  PkgConfig::SQLITE
  PkgConfig::FONTCONFIG
  ${CMAKE_DL_LIBS})
if(LAYER_SHELL_FOUND)
  target_link_libraries(tintcade-game-overlay PRIVATE PkgConfig::LAYER_SHELL)
  target_compile_definitions(tintcade-game-overlay PRIVATE HAVE_LAYER_SHELL)
endif()
if(XCB_PRESENT_FOUND)
  target_link_libraries(tintcade-game-overlay PRIVATE PkgConfig::XCB_PRESENT)
  target_compile_definitions(tintcade-game-overlay PRIVATE HAVE_XCB_PRESENT)
endif()
target_include_directories(tintcade-game-overlay PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
add_dependencies(${BINARY_NAME} tintcade-game-overlay)
