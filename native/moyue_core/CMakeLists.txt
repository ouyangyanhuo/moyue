cmake_minimum_required(VERSION 3.14)
project(moyue_core LANGUAGES C CXX)

add_library(moyue_core SHARED src/moyue_core.cpp)
target_include_directories(moyue_core PUBLIC include)
target_compile_features(moyue_core PRIVATE cxx_std_17)
if(MINGW)
  set(CMAKE_FIND_LIBRARY_SUFFIXES ".a")
endif()
find_package(ZLIB)
if(ZLIB_FOUND)
  target_sources(moyue_core PRIVATE src/archive.cpp third_party/sha256/sha-256.c)
  target_include_directories(moyue_core PRIVATE third_party/sha256)
  target_link_libraries(moyue_core PRIVATE ZLIB::ZLIB)
elseif(ANDROID)
  message(FATAL_ERROR "Android NDK zlib is required")
else()
  target_compile_definitions(moyue_core PRIVATE MOYUE_NO_ARCHIVE)
  message(STATUS "zlib unavailable, using Dart archive extraction")
endif()
set_target_properties(moyue_core PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  C_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES
)
if(WIN32)
  set_target_properties(moyue_core PROPERTIES PREFIX "")
endif()
