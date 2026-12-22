cmake_minimum_required(VERSION 3.20)
project(projection_core_gdext LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

include(FetchContent)
set(GODOT_CPP_TAG "godot-4.5-stable" CACHE STRING "godot-cpp tag to build against")
if(DEFINED GODOT_CPP_DIR)
    add_subdirectory(${GODOT_CPP_DIR} godot-cpp)
else()
    FetchContent_Declare(godot-cpp
        GIT_REPOSITORY https://github.com/godotengine/godot-cpp.git
        GIT_TAG ${GODOT_CPP_TAG}
        GIT_SHALLOW TRUE)
    FetchContent_MakeAvailable(godot-cpp)
endif()

set(PM_BUILD_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/../core pm_core)

add_library(projection_core SHARED
    src/register_types.cpp
    src/projection_core.cpp
)
target_link_libraries(projection_core PRIVATE pm_core godot::cpp)

# Drop the library straight into the Godot project. The editor and debug builds load the
# template_debug library; exported release builds need one built with
# -DGODOTCPP_TARGET=template_release (a debug one crashes the release engine on exit).
set(PM_GODOT_BIN ${CMAKE_CURRENT_SOURCE_DIR}/../godot/bin)
set(PM_LIB_NAME "projection_core")
if(GODOTCPP_TARGET STREQUAL "template_release")
    set(PM_LIB_NAME "projection_core.release")
endif()
set_target_properties(projection_core PROPERTIES
    PREFIX "lib"
    OUTPUT_NAME "${PM_LIB_NAME}"
    LIBRARY_OUTPUT_DIRECTORY ${PM_GODOT_BIN}
    RUNTIME_OUTPUT_DIRECTORY ${PM_GODOT_BIN}
    LIBRARY_OUTPUT_DIRECTORY_DEBUG ${PM_GODOT_BIN}
    RUNTIME_OUTPUT_DIRECTORY_DEBUG ${PM_GODOT_BIN}
    LIBRARY_OUTPUT_DIRECTORY_RELEASE ${PM_GODOT_BIN}
    RUNTIME_OUTPUT_DIRECTORY_RELEASE ${PM_GODOT_BIN})

if(WIN32)
    # Copy the OpenCV DLLs next to the extension so Godot can load it.
    add_custom_command(TARGET projection_core POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_RUNTIME_DLLS:projection_core> ${PM_GODOT_BIN}
        COMMAND_EXPAND_LISTS)
endif()
