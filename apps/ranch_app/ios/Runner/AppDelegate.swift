import Flutter
import UIKit
import GoogleMaps
import Network

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let networkMonitor = NWPathMonitor()
  private var mapsConfigured = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    let key = (Bundle.main.object(forInfoDictionaryKey: "GoogleMapsAPIKey") as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if key.range(of: "^AIza[0-9A-Za-z_-]{35}$", options: .regularExpression) != nil {
      mapsConfigured = GMSServices.provideAPIKey(key)
    }
    networkMonitor.start(queue: DispatchQueue(label: "moxton.ranch.network"))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MoxtonRanchNetworkSettings") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "moxton.ranch/network_settings",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "installedVersion" {
        let info = Bundle.main.infoDictionary
        result([
          "version": info?["CFBundleShortVersionString"] as? String ?? "",
          "build": info?["CFBundleVersion"] as? String ?? ""
        ])
        return
      }
      if call.method == "mapsConfigured" {
        result(self?.mapsConfigured ?? false)
        return
      }
      if call.method == "connectionType" {
        // 未知、蜂窝和受限网络均按计费网络处理。
        let path = self?.networkMonitor.currentPath
        let unmetered = path?.status == .satisfied && path?.isExpensive == false
          && path?.isConstrained == false
          && (path?.usesInterfaceType(.wifi) == true || path?.usesInterfaceType(.wiredEthernet) == true)
        result(unmetered ? "unmetered" : "metered")
        return
      }
      guard call.method == "openWifi" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let settings = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(settings) { opened in
        result(opened)
      }
    }
  }
}
