require 'json'
require 'digest'

root = File.dirname(__FILE__)
metadata_path = File.join(root, 'Frameworks', 'build.json')
framework_path = File.join(root, 'Frameworks', 'BakaFfi.xcframework', 'Info.plist')
unless File.file?(metadata_path) && File.file?(framework_path)
  raise 'Build Rust first: bash scripts/build-ios.sh --rust-only (from repository root)'
end
metadata = JSON.parse(File.read(metadata_path))
unless metadata.fetch('schema') == 1 && metadata.fetch('profile') == 'release' &&
       metadata.fetch('minimumIos') == '15.0' && metadata.fetch('rendererEnabled') == false
  raise 'Rebuild the Release Rust XCFramework with scripts/build-ios.sh --rust-only'
end
symbols = File.read(File.join(root, 'Headers', 'baka_ffi.h')).scan(/\b(baka_[a-zA-Z0-9_]+)\s*\(/).flatten.sort.uniq
unless symbols == metadata.fetch('symbols')
  raise 'Rust ABI inventory changed; rebuild the XCFramework before pod install'
end
unless Digest::SHA256.file(File.join(root, 'Headers', 'baka_ffi.h')).hexdigest == metadata.fetch('headerSha256')
  raise 'Rust C ABI types changed; rebuild the XCFramework before pod install'
end
native = metadata.fetch('nativeLibraries')
native.values.flatten.each do |name|
  raise 'Unexpected native library name in Rust build metadata' unless name.match?(/\A[A-Za-z0-9_+.-]+\z/)
end

Pod::Spec.new do |s|
  s.name = 'BakaFfi'
  s.version = '0.1.0'
  s.summary = 'Local static Rust C ABI for BakaMusic.'
  s.homepage = 'https://docs.flutter.dev/platform-integration/ios/c-interop'
  s.authors = 'BakaMusic contributors'
  # Internal, unpublished pod. This does not relicense vendored dependencies.
  s.license = { :type => 'UNLICENSED' }
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.static_framework = true
  s.vendored_frameworks = 'Frameworks/BakaFfi.xcframework'
  s.preserve_paths = 'Headers/baka_ffi.h', 'Frameworks/build.json'
  s.libraries = native.fetch('libraries')
  s.frameworks = native.fetch('frameworks')
  # -u both extracts the selected archive definitions and roots them for dead
  # stripping. Keep other plugins' exports intact: no exported-symbol whitelist,
  # global -all_load or global force-load is applied to the application.
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) ' + symbols.map { |name| "-Wl,-u,_#{name}" }.join(' ')
  }
end
