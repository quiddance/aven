cmake_minimum_required(VERSION 3.21)
project(AvenPrototype LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
set(CMAKE_BUILD_RPATH "$ORIGIN")
file(TO_CMAKE_PATH "${CEF_ROOT}" CEF_ROOT)
list(APPEND CMAKE_MODULE_PATH "${CEF_ROOT}/cmake")
find_package(CEF REQUIRED)
add_subdirectory("${CEF_LIBCEF_DLL_WRAPPER_PATH}" libcef_dll_wrapper)
ADD_LOGICAL_TARGET("libcef_lib" "${CEF_LIB_DEBUG}" "${CEF_LIB_RELEASE}")

if(WIN32)
  if(NOT USE_SANDBOX)
    message(FATAL_ERROR "The Windows prototype requires the CEF sandbox")
  endif()
  add_library(AvenPrototype SHARED ../../windows/prototype/window.cc)
  SET_LIBRARY_TARGET_PROPERTIES(AvenPrototype)
  target_link_libraries(AvenPrototype PRIVATE user32 gdi32 shell32 ole32 advapi32)
  add_custom_command(TARGET AvenPrototype POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${CEF_ROOT}/Release/bootstrap.exe" "$<TARGET_FILE_DIR:AvenPrototype>/AvenPrototype.exe")
else()
  add_executable(AvenPrototype ../../linux/prototype/window.cc)
endif()
target_include_directories(AvenPrototype PRIVATE "${CEF_ROOT}" "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(AvenPrototype PRIVATE libcef_dll_wrapper libcef_lib ${CEF_STANDARD_LIBS})

set(AVEN_CORE_BRIDGE_LIBRARY "" CACHE FILEPATH "AvenCoreDesktopBridge shared library or Windows import library")
if(AVEN_CORE_BRIDGE_LIBRARY)
  if(NOT IS_ABSOLUTE "${AVEN_CORE_BRIDGE_LIBRARY}" OR NOT EXISTS "${AVEN_CORE_BRIDGE_LIBRARY}")
    message(FATAL_ERROR "AVEN_CORE_BRIDGE_LIBRARY must identify an existing absolute library path")
  endif()
  if(WIN32)
    set(AVEN_CORE_BRIDGE_RUNTIME "" CACHE FILEPATH "AvenCoreDesktopBridge Windows DLL")
    if(NOT IS_ABSOLUTE "${AVEN_CORE_BRIDGE_RUNTIME}" OR NOT EXISTS "${AVEN_CORE_BRIDGE_RUNTIME}")
      message(FATAL_ERROR "AVEN_CORE_BRIDGE_RUNTIME must identify the matching Windows DLL")
    endif()
  else()
    set(AVEN_CORE_BRIDGE_RUNTIME "${AVEN_CORE_BRIDGE_LIBRARY}")
  endif()
  target_compile_definitions(AvenPrototype PRIVATE AVEN_CORE_BRIDGE)
  target_link_libraries(AvenPrototype PRIVATE "${AVEN_CORE_BRIDGE_LIBRARY}")
  add_custom_command(TARGET AvenPrototype POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${AVEN_CORE_BRIDGE_RUNTIME}" "$<TARGET_FILE_DIR:AvenPrototype>"
    VERBATIM)
endif()

foreach(file IN LISTS CEF_BINARY_FILES CEF_RESOURCE_FILES)
  if(file STREQUAL "chrome-sandbox")
    continue()
  endif()
  if(EXISTS "${CEF_ROOT}/Release/${file}")
    set(source "${CEF_ROOT}/Release/${file}")
  else()
    set(source "${CEF_ROOT}/Resources/${file}")
  endif()
  if(IS_DIRECTORY "${source}")
    set(copy copy_directory)
  else()
    set(copy copy_if_different)
  endif()
  add_custom_command(TARGET AvenPrototype POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E ${copy} "${source}" "$<TARGET_FILE_DIR:AvenPrototype>/${file}")
endforeach()

add_custom_command(TARGET AvenPrototype POST_BUILD
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/icons/LICENSE" "$<TARGET_FILE_DIR:AvenPrototype>/AvenIcons-LICENSE.txt"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${CEF_ROOT}/LICENSE.txt" "$<TARGET_FILE_DIR:AvenPrototype>/CEF-LICENSE.txt"
  COMMAND "${CMAKE_COMMAND}" -E copy_if_different
    "${CEF_ROOT}/CREDITS.html" "$<TARGET_FILE_DIR:AvenPrototype>/CEF-CREDITS.html")

if(WIN32)
  find_program(AVEN_POWERSHELL NAMES powershell REQUIRED)
  add_custom_command(TARGET AvenPrototype POST_BUILD
    COMMAND "${AVEN_POWERSHELL}" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass
      -File "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/install_access.ps1"
      -AppDirectory "$<TARGET_FILE_DIR:AvenPrototype>"
    VERBATIM)
endif()
