"""iPhone server push notifications (Firebase Cloud Messaging) — native, no Dart changes needed.

usage: python3 patch_push_ios.py <app.json>   (Flutter project root, after fcm_config_ios.py wrote ios_fcm.json
                                                 and `flutter pub add firebase_core firebase_messaging`)
- AppDelegate.swift: configure Firebase from the options (no GoogleService-Info.plist), ask notification permission,
  register with APNs, subscribe to the topics "<appId>" and "all" (same topics as Android), show banners in foreground
- Info.plist: remote-notification background mode
- Runner.entitlements: aps-environment (used when the IPA is signed by the builder; Sideloadly signs with its own profile)
"""
import json
import plistlib
import re
import sys

app = json.load(open(sys.argv[1], encoding='utf-8'))
app_id = app.get('appId') or 'com.aibuilder.app'
topic = re.sub(r'[^A-Za-z0-9_.~%-]', '_', app_id)
o = json.load(open('ios_fcm.json', encoding='utf-8'))
q = lambda s: json.dumps(str(s))  # Swift string literal (JSON escaping is valid Swift)

# Podfile first (FirebaseMessaging pod directly — no Flutter Firebase plugins, so nothing takes over the delegates).
# If the Podfile is missing nothing is changed, so the build still succeeds without push.
try:
    pf = open('ios/Podfile', encoding='utf-8').read()
except FileNotFoundError:
    # Flutter writes the Podfile only during a full build; write the standard Flutter template ourselves.
    pf = """platform :ios, '15.0'
ENV['COCOAPODS_DISABLE_STATS'] = 'true'

project 'Runner', {
  'Debug' => :debug,
  'Profile' => :release,
  'Release' => :release,
}

def flutter_root
  generated_xcode_build_settings_path = File.expand_path(File.join('..', 'Flutter', 'Generated.xcconfig'), __FILE__)
  unless File.exist?(generated_xcode_build_settings_path)
    raise "#{generated_xcode_build_settings_path} must exist. If you're running pod install manually, make sure flutter pub get is executed first"
  end
  File.foreach(generated_xcode_build_settings_path) do |line|
    matches = line.match(/FLUTTER_ROOT\\=(.*)/)
    return matches[1].strip if matches
  end
  raise "FLUTTER_ROOT not found in #{generated_xcode_build_settings_path}. Try deleting Generated.xcconfig, then run flutter pub get"
end

require File.expand_path(File.join('packages', 'flutter_tools', 'bin', 'podhelper'), flutter_root)

flutter_ios_podfile_setup

target 'Runner' do
  use_frameworks!

  flutter_install_all_ios_pods File.dirname(File.realpath(__FILE__))
end

post_install do |installer|
  installer.pods_project.targets.each do |target|
    flutter_additional_ios_build_settings(target)
  end
end
"""
    print('iOS push: wrote standard Flutter Podfile')
pf = re.sub(r"^#?\s*platform :ios, '[0-9.]+'", "platform :ios, '15.0'", pf, count=1, flags=re.M)
if 'platform :ios' not in pf:
    pf = "platform :ios, '15.0'\n" + pf
if "pod 'FirebaseMessaging'" not in pf:
    pf, n = re.subn(r"(target 'Runner' do\s*\n)", r"\1  pod 'FirebaseMessaging'\n", pf, count=1)
    if not n:
        print("::warning title=iOS push::ما لقيت target 'Runner' في Podfile — تم تخطي إشعارات الآيفون")
        sys.exit(3)
open('ios/Podfile', 'w', encoding='utf-8').write(pf)

# Make sure Runner picks up the CocoaPods settings (PODS_ROOT etc.), otherwise Xcode can't find the Pods file lists.
for cfg, low in (('Debug', 'debug'), ('Release', 'release'), ('Profile', 'profile')):
    xc = 'ios/Flutter/%s.xcconfig' % cfg
    inc = '#include? "Pods/Target Support Files/Pods-Runner/Pods-Runner.%s.xcconfig"' % low
    try:
        t = open(xc, encoding='utf-8').read()
    except FileNotFoundError:
        if cfg == 'Profile':
            continue
        t = '#include "Generated.xcconfig"\n'
    if 'Pods-Runner.%s.xcconfig' % low not in t:
        open(xc, 'w', encoding='utf-8').write(inc + '\n' + t)

ad = 'ios/Runner/AppDelegate.swift'
s = open(ad, encoding='utf-8').read()
if 'AibPush' not in s:
    if 'import UIKit' in s:
        s = s.replace('import UIKit', 'import UIKit\nimport UserNotifications\nimport FirebaseCore\nimport FirebaseMessaging', 1)
    else:
        s = 'import UIKit\nimport UserNotifications\nimport FirebaseCore\nimport FirebaseMessaging\n' + s
    s, n = re.subn(r'(didFinishLaunchingWithOptions[^{]*\{\s*\n)', r'\1    AibPush.start(application)\n', s, count=1)
    if not n:
        print('::error title=iOS push::AppDelegate بدون didFinishLaunchingWithOptions')
        sys.exit(2)
    s, n2 = re.subn(r'(class AppDelegate\s*:\s*FlutterAppDelegate[^{]*\{\s*\n)', r'''\1  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    Messaging.messaging().apnsToken = deviceToken
    AibPush.report(["apns": "ok"])
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    AibPush.report(["apnsError": error.localizedDescription])
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

''', s, count=1)
    if not n2:
        print('::warning title=iOS push::ما لقيت class AppDelegate لإضافة تسجيل APNs')
    s += '''

/// Added by AI App Builder: server push notifications (Firebase Cloud Messaging).
final class AibPush: NSObject, UNUserNotificationCenterDelegate, MessagingDelegate {
  static let shared = AibPush()
  static let topics = [%(topic)s, "all"]

  static func start(_ application: UIApplication) {
    if FirebaseApp.app() == nil {
      let o = FirebaseOptions(googleAppID: %(gid)s, gcmSenderID: %(sid)s)
      o.apiKey = %(key)s
      o.projectID = %(pid)s
      o.bundleID = Bundle.main.bundleIdentifier ?? %(bid)s
      FirebaseApp.configure(options: o)
    }
    Messaging.messaging().delegate = shared
    let center = UNUserNotificationCenter.current()
    center.delegate = shared
    center.requestAuthorization(options: [.alert, .badge, .sound]) { granted, err in
      AibPush.report(["auth": granted ? "granted" : "denied", "authError": err?.localizedDescription ?? ""])
      DispatchQueue.main.async { application.registerForRemoteNotifications() }
    }
  }

  /// diagnostics for the builder's notification panel (token + errors, no personal data)
  static func report(_ info: [String: String]) {
    var body = info
    body["bundle"] = Bundle.main.bundleIdentifier ?? ""
    body["os"] = "ios"
    body["topic"] = AibPush.topics.first ?? ""
    body["model"] = UIDevice.current.model + " " + UIDevice.current.systemVersion
    guard let url = URL(string: "https://n8-yso.site/webhook/push-diag"),
          let data = try? JSONSerialization.data(withJSONObject: body) else { return }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = data
    URLSession.shared.dataTask(with: req).resume()
  }

  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    guard let tok = fcmToken else { return }
    AibPush.report(["fcm": tok])
    for t in AibPush.topics {
      Messaging.messaging().subscribe(toTopic: t) { err in
        AibPush.report(["sub": t, "subError": err?.localizedDescription ?? "ok"])
      }
    }
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    completionHandler([.banner, .list, .sound, .badge])
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                              withCompletionHandler completionHandler: @escaping () -> Void) {
    completionHandler()
  }
}
''' % {'topic': q(topic), 'gid': q(o['googleAppID']), 'sid': q(o['gcmSenderID']), 'key': q(o.get('apiKey', '')),
       'pid': q(o.get('projectID', '')), 'bid': q(o.get('bundleID', ''))}
    open(ad, 'w', encoding='utf-8').write(s)

ip = 'ios/Runner/Info.plist'
pl = plistlib.load(open(ip, 'rb'))
modes = set(pl.get('UIBackgroundModes', []))
modes.add('remote-notification')
pl['UIBackgroundModes'] = sorted(modes)
pl['FirebaseAppDelegateProxyEnabled'] = True
plistlib.dump(pl, open(ip, 'wb'))

# entitlements for builder-signed builds (ad-hoc / TestFlight); harmless for unsigned builds
ent = 'ios/Runner/Runner.entitlements'
import os
plistlib.dump({'aps-environment': 'production' if os.environ.get('IOS_SIGNED') == '1' else 'development'}, open(ent, 'wb'))
pp = 'ios/Runner.xcodeproj/project.pbxproj'
p = open(pp, encoding='utf-8').read()
if 'CODE_SIGN_ENTITLEMENTS' not in p:
    p = re.sub(r'(PRODUCT_BUNDLE_IDENTIFIER = (?![^;]*RunnerTests)[^;]*;)', r'\1\n\t\t\t\tCODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;', p)
    open(pp, 'w', encoding='utf-8').write(p)
print('ios push ready: topic', topic, '| firebase bundle', o.get('bundleID'))
