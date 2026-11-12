#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint bg_camera.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'bg_camera'
  s.version          = '0.0.1'
  s.summary          = 'A new Flutter plugin project.'
  s.description      = <<-DESC
A new Flutter plugin project.
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }
  s.source           = { :path => '.' }
  s.source_files = 'bg_camera/Sources/bg_camera/**/*.swift'
  s.dependency 'Flutter'
  # Face landmarks for the beauty editor (Apache 2.0).
  s.dependency 'MediaPipeTasksVision', '~> 1.0'
  s.resource_bundles = {
    'bg_camera_models' => [
      'bg_camera/Sources/bg_camera/Resources/face_landmarker.task',
      # Core Image kernels for the live skin chain, precompiled with
      # `xcrun -sdk iphoneos metal -fcikernel` (see SkinChain.ci.metal).
      'bg_camera/Sources/bg_camera/SkinChain.ci.metallib',
    ]
  }
  s.platform = :ios, '16.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'bg_camera_privacy' => ['bg_camera/Sources/bg_camera/PrivacyInfo.xcprivacy']}
end
