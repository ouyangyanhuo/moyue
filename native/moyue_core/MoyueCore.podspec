Pod::Spec.new do |s|
  s.name = 'MoyueCore'
  s.version = '1.0.0'
  s.summary = 'Native document processing and ink rendering for Moyue'
  s.homepage = 'https://github.com/ouyangyanhuo/moyue'
  s.author = 'Moyue contributors'
  s.license = { :type => 'AGPL-3.0', :file => '../../LICENSE' }
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.source_files = 'include/*.h', 'src/*.cpp', 'third_party/**/*.c', 'ios/*.c'
  # Xcode derives object names from basenames. Compile one of each pair via a unique wrapper.
  s.exclude_files = %w[
    dom/interface dom/interfaces/element dom/interfaces/document
    dom/interfaces/text html/tokenizer/error tag/tag
  ].map { |name| "third_party/lexbor/#{name}.c" }
  s.public_header_files = 'include/moyue_core.h'
  s.libraries = 'z', 'c++'
  s.pod_target_xcconfig = {
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/include" "$(PODS_TARGET_SRCROOT)/third_party" "$(PODS_TARGET_SRCROOT)/third_party/sha256"',
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) LEXBOR_STATIC=1',
    'OTHER_CPLUSPLUSFLAGS' => '$(inherited) -fno-fast-math -ffp-contract=off',
    'GCC_SYMBOLS_PRIVATE_EXTERN' => 'YES'
  }
end
