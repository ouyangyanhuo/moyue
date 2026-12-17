cmake_minimum_required(VERSION 3.14)
project(moyue_core LANGUAGES CXX)

add_library(moyue_core SHARED src/moyue_core.cpp)
target_include_directories(moyue_core PUBLIC include)
target_compile_features(moyue_core PRIVATE cxx_std_17)
set_target_properties(moyue_core PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES
)
if(WIN32)
  set_target_properties(moyue_core PROPERTIES PREFIX "")
endif()
