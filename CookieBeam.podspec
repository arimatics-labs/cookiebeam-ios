# Draft CocoaPods spec (not published; see sdks/ios/README.md "Publishing").
#
# Paths assume the podspec sits at the root of a dedicated SDK repository whose root is
# this sdks/ios directory (for example after `git subtree split --prefix=sdks/ios`).
# `pod lib lint` has not been run: it needs macOS with Xcode.
Pod::Spec.new do |s|
  s.name             = 'CookieBeam'
  s.version          = '0.2.0-rc.1'
  s.summary          = 'Native consent for iOS apps, driven by your published CookieBeam banner.'
  s.description      = <<-DESC
    Fetches the published CookieBeam banner configuration, decides when to ask for consent,
    stores the decision in the Keychain, logs it to CookieBeam and maps it to Google Consent
    Mode v2 for Firebase Analytics. Includes a minimal SwiftUI consent sheet.
  DESC
  s.homepage         = 'https://cookiebeam.com'
  s.license          = { :type => 'Apache-2.0', :file => 'LICENSE' }
  s.author           = { 'CookieBeam' => 'support@cookiebeam.com' }
  s.source           = { :git => 'OWNER_TO_SET_SDK_REPOSITORY_URL', :tag => "v#{s.version}" }
  s.ios.deployment_target = '15.0'
  s.swift_versions   = ['5.9']
  # Match the core/UI package boundary without exposing UI-only consent setters to apps.
  s.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '$(inherited) -package-name CookieBeam' }

  s.default_subspecs = 'Core'

  s.subspec 'Core' do |core|
    core.source_files = 'Sources/CookieBeam/**/*.swift'
    core.resource_bundles = { 'CookieBeam_Privacy' => ['Sources/CookieBeam/PrivacyInfo.xcprivacy'], 'CookieBeam_Tcf' => ['Sources/CookieBeam/TCFResources/*'] }
    core.frameworks = 'Foundation', 'Security', 'JavaScriptCore'
  end

  s.subspec 'UI' do |ui|
    ui.dependency 'CookieBeam/Core'
    ui.source_files = 'Sources/CookieBeamUI/**/*.swift'
    ui.frameworks = 'SwiftUI'
  end
end
