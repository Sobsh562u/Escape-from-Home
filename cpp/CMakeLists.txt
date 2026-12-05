cmake_minimum_required(VERSION 3.16)
project(EscapeFromHomeCpp LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(escape-home EscapeHome.cpp)

if(MSVC)
  target_compile_options(escape-home PRIVATE /utf-8 /W4)
else()
  target_compile_options(escape-home PRIVATE -Wall -Wextra -O2)
endif()

install(TARGETS escape-home RUNTIME DESTINATION bin)
