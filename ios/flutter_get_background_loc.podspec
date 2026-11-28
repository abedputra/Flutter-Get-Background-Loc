#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint flutter_get_background_loc.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'flutter_get_background_loc'
  s.version          = '0.11.2'
  s.summary          = 'Accurate background location (foreground service / background updates), fake GPS detection, filtering and sending.'
  s.description      = <<-DESC
Accurate background location for Flutter with GNSS quality metrics, fake GPS detection, Kalman filtering and offline-safe HTTP sending.
                       DESC
  s.homepage         = 'https://github.com/abedputra/Flutter-Get-Background-Loc'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'Abed Putra'
  s.source           = { :path => '.' }
  s.source_files = 'flutter_get_background_loc/Sources/flutter_get_background_loc/**/*.swift'
  s.frameworks = 'CoreLocation', 'CoreMotion'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  s.resource_bundles = {'flutter_get_background_loc_privacy' => ['flutter_get_background_loc/Sources/flutter_get_background_loc/PrivacyInfo.xcprivacy']}
end
