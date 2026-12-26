import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  /// Collegamento ciesign://pair?... con cui è stata aperta l'app, letto da CieNfc.
  static var launchURL: URL?

  /// Vero finché si vede una pagina con il PIN: iOS non permette di bloccare
  /// le catture, ma l'immagine nell'elenco delle app aperte si può coprire.
  static var hideInBackground = false
  private var cover: UIView?

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    guard SceneDelegate.hideInBackground, cover == nil, let window else { return }
    let v = UIView(frame: window.bounds)
    v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    v.backgroundColor = .systemBackground
    window.addSubview(v)
    cover = v
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    cover?.removeFromSuperview()
    cover = nil
  }

  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    if let url = connectionOptions.urlContexts.first?.url { SceneDelegate.launchURL = url }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    if let url = URLContexts.first?.url { CieNfc.shared?.open(url: url) }
  }
}
