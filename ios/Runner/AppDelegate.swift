import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    UNUserNotificationCenter.current().delegate = self
    if let controller = window?.rootViewController as? FlutterViewController {
      FlutterMethodChannel(name: "memo/notifications", binaryMessenger: controller.binaryMessenger)
        .setMethodCallHandler { call, result in
          guard call.method == "openNotificationSettings", let url = URL(string: UIApplication.openSettingsURLString) else {
            result(FlutterMethodNotImplemented)
            return
          }
          UIApplication.shared.open(url) { opened in
            if opened { result(nil) }
            else { result(FlutterError(code: "open_settings", message: "无法打开系统设置", details: nil)) }
          }
        }
      let channel = FlutterMethodChannel(
        name: "memo/timezone",
        binaryMessenger: controller.binaryMessenger
      )
      channel.setMethodCallHandler { call, result in
        if call.method == "getLocalTimezone" {
          result(TimeZone.current.identifier)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
