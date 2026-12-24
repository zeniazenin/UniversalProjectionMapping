cmake_minimum_required(VERSION 3.20)
project(pm_core LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

find_package(OpenCV REQUIRED COMPONENTS core imgproc calib3d videoio imgcodecs)

add_library(pm_core STATIC
    src/graycode.cpp
    src/calibration.cpp
    src/display.cpp
    src/placement.cpp
    src/camera.cpp
    src/outline.cpp
)
target_include_directories(pm_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_link_libraries(pm_core PUBLIC ${OpenCV_LIBS})

option(PM_BUILD_TESTS "Build pm_core tests" ON)
if(PM_BUILD_TESTS)
    enable_testing()
    add_executable(pm_core_tests tests/test_main.cpp)
    target_link_libraries(pm_core_tests PRIVATE pm_core)
    add_test(NAME pm_core_tests COMMAND pm_core_tests)
    add_executable(cal_lab tools/cal_lab.cpp)
    target_link_libraries(cal_lab PRIVATE pm_core)
endif()
