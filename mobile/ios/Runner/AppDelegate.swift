import BackgroundTasks
import Flutter
import NetworkExtension
import network_info_plus
import path_provider_foundation
import permission_handler_apple
import photo_manager
import shared_preferences_foundation
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Required for flutter_local_notification
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }

    GeneratedPluginRegistrant.register(with: self)
    let controller: FlutterViewController = window?.rootViewController as! FlutterViewController
    AppDelegate.registerPlugins(with: controller.engine)
    BackgroundServicePlugin.register(with: self.registrar(forPlugin: "BackgroundServicePlugin")!)

    BackgroundServicePlugin.registerBackgroundProcessing()
    BackgroundWorkerApiImpl.registerBackgroundWorkers()

    BackgroundServicePlugin.setPluginRegistrantCallback { registry in
      if !registry.hasPlugin("org.cocoapods.path-provider-foundation") {
        PathProviderPlugin.register(with: registry.registrar(forPlugin: "org.cocoapods.path-provider-foundation")!)
      }

      if !registry.hasPlugin("org.cocoapods.photo-manager") {
        PhotoManagerPlugin.register(with: registry.registrar(forPlugin: "org.cocoapods.photo-manager")!)
      }

      if !registry.hasPlugin("org.cocoapods.shared-preferences-foundation") {
        SharedPreferencesPlugin.register(with: registry.registrar(forPlugin: "org.cocoapods.shared-preferences-foundation")!)
      }

      if !registry.hasPlugin("org.cocoapods.permission-handler-apple") {
        PermissionHandlerPlugin.register(with: registry.registrar(forPlugin: "org.cocoapods.permission-handler-apple")!)
      }

      if !registry.hasPlugin("org.cocoapods.network-info-plus") {
        FPPNetworkInfoPlusPlugin.register(with: registry.registrar(forPlugin: "org.cocoapods.network-info-plus")!)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
  
  public static func registerPlugins(with engine: FlutterEngine) {
    NativeSyncApiImpl.register(with: engine.registrar(forPlugin: NativeSyncApiImpl.name)!)
    LocalImageApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: LocalImageApiImpl())
    RemoteImageApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: RemoteImageApiImpl())
    BackgroundWorkerFgHostApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: BackgroundWorkerApiImpl())
    ConnectivityApiSetup.setUp(binaryMessenger: engine.binaryMessenger, api: ConnectivityApiImpl())
    HeadfwdTailscalePlugin.register(with: engine.registrar(forPlugin: "HeadfwdTailscalePlugin")!)
  }
  
  public static func cancelPlugins(with engine: FlutterEngine) {
    (engine.valuePublished(byPlugin: NativeSyncApiImpl.name) as? NativeSyncApiImpl)?.detachFromEngine()
  }
}

public class HeadfwdTailscalePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "headfwd/tailscale", binaryMessenger: registrar.messenger())
    let instance = HeadfwdTailscalePlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_args", message: "Missing arguments", details: nil))
        return
      }

      let loginServer = args["loginServer"] as? String ?? ""
      let preauthKey = args["preauthKey"] as? String ?? ""
      let deviceName = args["deviceName"] as? String ?? UIDevice.current.name

      if loginServer.isEmpty || preauthKey.isEmpty {
        result(FlutterError(code: "invalid_args", message: "Missing loginServer or preauthKey", details: nil))
        return
      }

      TailscaleManager.shared.start(loginServer: loginServer, preauthKey: preauthKey, deviceName: deviceName) { error in
        if let error = error {
          result(FlutterError(code: "start_failed", message: error.localizedDescription, details: nil))
        } else {
          result(["state": "starting"])
        }
      }
    case "status":
      TailscaleManager.shared.status { status in
        result(status.toMap())
      }
    case "stop":
      TailscaleManager.shared.stop { error in
        if let error = error {
          result(FlutterError(code: "stop_failed", message: error.localizedDescription, details: nil))
        } else {
          result(true)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

private struct TailscaleStatus {
  let state: String
  let message: String?

  func toMap() -> [String: Any] {
    var payload: [String: Any] = ["state": state]
    if let message = message {
      payload["message"] = message
    }
    return payload
  }
}

private final class TailscaleManager {
  static let shared = TailscaleManager()

  private let queue = DispatchQueue(label: "headfwd.tailscale.manager")

  private init() {}

  func start(loginServer: String, preauthKey: String, deviceName: String, completion: @escaping (Error?) -> Void) {
    queue.async {
      self.loadManager { manager, error in
        if let error = error {
          completion(error)
          return
        }
        guard let manager = manager else {
          completion(NSError(domain: "HeadfwdTailscale", code: -1, userInfo: [NSLocalizedDescriptionKey: "VPN manager unavailable"]))
          return
        }

        let protocolConfiguration = NETunnelProviderProtocol()
        protocolConfiguration.providerBundleIdentifier = self.providerBundleIdentifier()
        protocolConfiguration.serverAddress = loginServer
        protocolConfiguration.providerConfiguration = [
          "loginServer": loginServer,
          "preauthKey": preauthKey,
          "deviceName": deviceName,
        ]

        manager.localizedDescription = "Headfwd Tailscale"
        manager.protocolConfiguration = protocolConfiguration
        manager.isEnabled = true

        manager.saveToPreferences { saveError in
          if let saveError = saveError {
            completion(saveError)
            return
          }

          manager.loadFromPreferences { loadError in
            if let loadError = loadError {
              completion(loadError)
              return
            }

            do {
              try manager.connection.startVPNTunnel()
              completion(nil)
            } catch {
              completion(error)
            }
          }
        }
      }
    }
  }

  func stop(completion: @escaping (Error?) -> Void) {
    queue.async {
      self.loadManager { manager, error in
        if let error = error {
          completion(error)
          return
        }
        guard let manager = manager else {
          completion(NSError(domain: "HeadfwdTailscale", code: -1, userInfo: [NSLocalizedDescriptionKey: "VPN manager unavailable"]))
          return
        }
        manager.connection.stopVPNTunnel()
        completion(nil)
      }
    }
  }

  func status(completion: @escaping (TailscaleStatus) -> Void) {
    loadManager { manager, error in
      if let error = error {
        completion(TailscaleStatus(state: "error", message: error.localizedDescription))
        return
      }

      guard let manager = manager else {
        completion(TailscaleStatus(state: "unknown", message: "VPN manager unavailable"))
        return
      }

      let status = manager.connection.status
      let mapped = self.mapStatus(status)
      completion(mapped)
    }
  }

  private func mapStatus(_ status: NEVPNStatus) -> TailscaleStatus {
    switch status {
    case .connected:
      return TailscaleStatus(state: "connected", message: nil)
    case .connecting:
      return TailscaleStatus(state: "connecting", message: nil)
    case .disconnecting:
      return TailscaleStatus(state: "disconnecting", message: nil)
    case .disconnected:
      return TailscaleStatus(state: "disconnected", message: nil)
    case .invalid:
      return TailscaleStatus(state: "invalid", message: nil)
    case .reasserting:
      return TailscaleStatus(state: "reasserting", message: nil)
    @unknown default:
      return TailscaleStatus(state: "unknown", message: nil)
    }
  }

  private func loadManager(completion: @escaping (NETunnelProviderManager?, Error?) -> Void) {
    NETunnelProviderManager.loadAllFromPreferences { managers, error in
      if let error = error {
        completion(nil, error)
        return
      }
      if let manager = managers?.first {
        completion(manager, nil)
      } else {
        completion(NETunnelProviderManager(), nil)
      }
    }
  }

  private func providerBundleIdentifier() -> String {
    if let bundleId = Bundle.main.bundleIdentifier {
      return "\(bundleId).tailscale"
    }
    return "com.headfwd.tailscale"
  }
}
