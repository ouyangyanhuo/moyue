cmake_minimum_required(VERSION 3.14)
project(moyue_core LANGUAGES C CXX)

add_library(moyue_core SHARED src/moyue_core.cpp src/ink_image.cpp src/html.cpp
            src/html_section.cpp src/html_style.cpp src/epub_section.cpp src/rss_article.cpp
            src/txt.cpp src/markdown.cpp src/hash.cpp
            third_party/sha256/sha-256.c)
target_include_directories(moyue_core PUBLIC include PRIVATE third_party/sha256)
target_compile_features(moyue_core PRIVATE cxx_std_17)

add_subdirectory(third_party/lexbor)

# 误差会沿像素传播，禁止合并乘加改变舍入结果。
if(MSVC)
  set_source_files_properties(src/ink_image.cpp PROPERTIES COMPILE_OPTIONS "/fp:strict")
else()
  set_source_files_properties(src/ink_image.cpp PROPERTIES COMPILE_OPTIONS "-fno-fast-math;-ffp-contract=off")
endif()
if(MINGW)
  set(CMAKE_FIND_LIBRARY_SUFFIXES ".a")
  target_link_options(moyue_core PRIVATE -static)
endif()
find_package(ZLIB)
if(ZLIB_FOUND)
  find_package(Threads REQUIRED)
  target_sources(moyue_core PRIVATE src/archive.cpp src/archive_writer.cpp src/epub.cpp
               src/epub_scan.cpp)
  target_link_libraries(moyue_core PRIVATE ZLIB::ZLIB Threads::Threads)
  if(ANDROID)
    target_link_options(moyue_core PRIVATE "-Wl,--exclude-libs,ALL")
    # Android 6.0 起支持压缩重定位表，主要减少 Lexbor 静态查找表的重定位开销。
    if(ANDROID_NATIVE_API_LEVEL GREATER_EQUAL 23)
      target_link_options(moyue_core PRIVATE "-Wl,--pack-dyn-relocs=android")
    endif()
  endif()
elseif(ANDROID)
  message(FATAL_ERROR "Android NDK zlib is required")
else()
  target_compile_definitions(moyue_core PRIVATE MOYUE_NO_ARCHIVE)
  message(STATUS "zlib unavailable, using Dart archive import and export")
endif()
set_target_properties(moyue_core PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  C_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES
)
if(WIN32)
  set_target_properties(moyue_core PROPERTIES PREFIX "")
endif()
