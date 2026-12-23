import Flutter
import UIKit
import BackgroundTasks
import app_links
import UserNotifications
#if compiler(>=6.4)
import CoreSpotlight
import AppIntents
#endif

/// Flutter owns the scene's implicit engine; process services remain in AppDelegate.
final class OmiSceneDelegate: FlutterSceneDelegate {
    private var hadShareOverlayBeforeForeground = false
    private static let shareLogMaxBytes = 24 * 1024
    private static let shareKeywords = ["Activity", "Share", "Extension", "SHSheet", "Remote", "SLCompose"]

    override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                        options connectionOptions: UIScene.ConnectionOptions) {
        #if OMI_SIRI_PROBE && compiler(>=6.4)
        for activity in connectionOptions.userActivities { logSpotlightProbe(activity, phase: "cold") }
        #endif
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            connectionOptions.userActivities.forEach(OmiSpotlightActivityRoute.handle)
        }
        #endif
        #if OMI_SIRI_PROBE && compiler(>=6.4)
        if SiriDebugProbe.spotlightModeActive ||
           ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-omi-siri-probe") }),
           let windowScene = scene as? UIWindowScene, #available(iOS 26.0, *) {
            window = UIWindow(windowScene: windowScene)
            SiriDebugProbe.runIfRequested() // No Flutter scene or engine has been created.
            (UIApplication.shared.delegate as? AppDelegate)?.showFlutterEngineUnavailableNotice(in: window)
            return
        }
        #endif
        OmiSceneLinkRouter.forward(
            urls: connectionOptions.urlContexts.map(\.url),
            activities: Array(connectionOptions.userActivities))
        #if OMI_SIRI_PROBE && compiler(>=6.4)
        let firstLink = Mirror(reflecting: AppLinks.shared).children
            .first(where: { $0.label == "initialLink" })?.value as? String
        NSLog("[SiriSceneProbe] coldURL=%@ coldActivity=%@ appLinksInitial=%@",
              connectionOptions.urlContexts.first?.url.absoluteString ?? "nil",
              connectionOptions.userActivities.first?.webpageURL?.absoluteString ?? "nil",
              firstLink ?? "nil")
        #endif
        super.scene(scene, willConnectTo: session, options: connectionOptions)
        #if OMI_SIRI_PROBE && compiler(>=6.4)
        NSLog("[SiriSceneProbe] notificationDelegateAfterRegistration=%@",
              String(describing: type(of: UNUserNotificationCenter.current().delegate)))
        #endif
        for context in connectionOptions.urlContexts { forwardOAuthCallback(context.url) }
        let controller = window?.rootViewController as? FlutterViewController
        guard FlutterLaunchEngineGuard.canRegisterPlugins(
            hasFlutterRootViewController: controller != nil, hasEngine: controller?.engine != nil
        ) else {
            #if OMI_SIRI_PROBE && compiler(>=6.4)
            if #available(iOS 26.0, *) { SiriDebugProbe.runIfRequested() }
            #endif
            (UIApplication.shared.delegate as? AppDelegate)?.showFlutterEngineUnavailableNotice(in: window)
            return
        }
    }

    override func sceneWillResignActive(_ scene: UIScene) {
        if hasShareOverlay(in: scene) {
            hadShareOverlayBeforeForeground = true
            appendShareLifecycleLog("willResignActive (share overlay detected):\n\(describeSceneHierarchy(scene))")
        }
        super.sceneWillResignActive(scene)
    }

    override func sceneDidEnterBackground(_ scene: UIScene) {
        if hasShareOverlay(in: scene) {
            hadShareOverlayBeforeForeground = true
            appendShareLifecycleLog("didEnterBackground (share overlay detected):\n\(describeSceneHierarchy(scene))")
        }
        super.sceneDidEnterBackground(scene)
        OmiBleManager.shared.markBackgroundTelemetryStart()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: "com.pravera.flutter_foreground_task.refresh")
    }

    override func sceneWillEnterForeground(_ scene: UIScene) {
        super.sceneWillEnterForeground(scene)
        OmiBleManager.shared.reconnectStalePeripherals()
        if hadShareOverlayBeforeForeground || hasShareOverlay(in: scene) {
            hadShareOverlayBeforeForeground = true
            appendShareLifecycleLog("willEnterForeground (checking share overlay):\n\(describeSceneHierarchy(scene))")
        }
    }

    override func sceneDidBecomeActive(_ scene: UIScene) {
        OmiBleManager.shared.markBackgroundTelemetryEnd()
        super.sceneDidBecomeActive(scene)
        let shouldRecover = hadShareOverlayBeforeForeground || hasShareOverlay(in: scene)
        hadShareOverlayBeforeForeground = false
        guard shouldRecover else { return }

        appendShareLifecycleLog("didBecomeActive (starting recovery):\n\(describeSceneHierarchy(scene))")
        DispatchQueue.main.async { [weak self] in
            self?.recoverFromStaleShareOverlay(in: scene, pass: "t+0.00s")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.recoverFromStaleShareOverlay(in: scene, pass: "t+0.25s")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self = self else { return }
            self.recoverFromStaleShareOverlay(in: scene, pass: "t+0.75s")
            self.appendShareLifecycleLog("postRecovery (t+0.75s):\n\(self.describeSceneHierarchy(scene))")
        }
    }

    private func allWindows(in scene: UIScene) -> [UIWindow] {
        var result = (scene as? UIWindowScene)?.windows ?? []
        if let primary = window, !result.contains(where: { $0 === primary }) {
            result.insert(primary, at: 0)
        }
        return result
    }

    private func isShareRelatedViewController(_ vc: UIViewController) -> Bool {
        if vc is UIActivityViewController { return true }
        let name = String(describing: type(of: vc))
        return Self.shareKeywords.contains { name.contains($0) }
    }

    private func isOrphanedModalTransitionView(_ subview: UIView, in win: UIWindow, flutterView: UIView) -> Bool {
        guard subview !== flutterView, !flutterView.isDescendant(of: subview) else { return false }
        let name = String(describing: type(of: subview))
        guard name.contains("TransitionView") else { return false }
        return subview.subviews.contains { String(describing: type(of: $0)).contains("DimmingView") }
    }

    private func hasShareOverlay(in scene: UIScene) -> Bool {
        for win in allWindows(in: scene) {
            var current = win.rootViewController
            while let vc = current {
                if isShareRelatedViewController(vc) { return true }
                current = vc.presentedViewController
            }
            if let flutterRoot = win.rootViewController as? FlutterViewController,
               flutterRoot.presentedViewController == nil,
               let flutterView = flutterRoot.view,
               win.subviews.contains(where: { $0 === flutterView || flutterView.isDescendant(of: $0) }),
               win.subviews.contains(where: { isOrphanedModalTransitionView($0, in: win, flutterView: flutterView) }) {
                return true
            }
        }
        return false
    }

    private func recoverFromStaleShareOverlay(in scene: UIScene, pass: String) {
        let windows = allWindows(in: scene)
        for (index, win) in windows.enumerated() {
            // 1. Dismiss any share-related presented view controller chain (nested child first).
            var current = win.rootViewController
            while let presenter = current, let presented = presenter.presentedViewController {
                if isShareRelatedViewController(presented) {
                    if let nested = presented.presentedViewController {
                        appendShareLifecycleLog("[\(pass)] w\(index) dismissing nested \(type(of: nested)) on \(type(of: presented))")
                        presented.dismiss(animated: false)
                    }
                    appendShareLifecycleLog("[\(pass)] w\(index) dismissing \(type(of: presented)) from \(type(of: presenter)) (isBeingDismissed=\(presented.isBeingDismissed))")
                    presenter.dismiss(animated: false)
                    break
                }
                current = presented
            }

            // 2. Surgically remove orphaned non-Flutter UITransitionView containing UIDimmingView.
            // Strictly guarded so the UITransitionView hosting FlutterView can never be touched.
            if let flutterRoot = win.rootViewController as? FlutterViewController,
               flutterRoot.presentedViewController == nil,
               let flutterView = flutterRoot.view,
               win.subviews.contains(where: { $0 === flutterView || flutterView.isDescendant(of: $0) }) {
                for subview in win.subviews where isOrphanedModalTransitionView(subview, in: win, flutterView: flutterView) {
                    appendShareLifecycleLog("[\(pass)] w\(index) removing orphaned non-Flutter \(type(of: subview)) frame=\(NSCoder.string(for: subview.frame)) alpha=\(subview.alpha)")
                    subview.removeFromSuperview()
                }
                flutterView.isUserInteractionEnabled = true
            }

            if win !== self.window,
               !(win.rootViewController is FlutterViewController),
               let auxRoot = win.rootViewController {
                let auxShare = isShareRelatedViewController(auxRoot)
                    || (auxRoot.presentedViewController.map(isShareRelatedViewController) ?? false)
                if auxShare {
                    appendShareLifecycleLog("[\(pass)] w\(index) hiding auxiliary share window \(type(of: win)) root=\(type(of: auxRoot))")
                    auxRoot.dismiss(animated: false)
                    win.isHidden = true
                    self.window?.makeKeyAndVisible()
                }
            }
        }
    }

    private func describeSceneHierarchy(_ scene: UIScene) -> String {
        let windows = allWindows(in: scene)
        var lines: [String] = []
        for (idx, win) in windows.enumerated() {
            let rootDesc = win.rootViewController.map { String(describing: type(of: $0)) } ?? "nil"
            let flutterView = win.rootViewController?.view
            lines.append("  w\(idx): \(type(of: win)) key=\(win.isKeyWindow) hidden=\(win.isHidden) alpha=\(String(format: "%.2f", win.alpha)) level=\(win.windowLevel.rawValue) root=\(rootDesc)")
            var vc = win.rootViewController
            var depth = 0
            while let current = vc, depth < 8 {
                let hasTC = current.transitionCoordinator != nil
                lines.append("    vc[\(depth)]: \(type(of: current)) dismissing=\(current.isBeingDismissed) presenting=\(current.isBeingPresented) hasTC=\(hasTC)")
                vc = current.presentedViewController
                depth += 1
            }
            for sub in win.subviews {
                let hasFlutter = flutterView.map { sub === $0 || $0.isDescendant(of: sub) } ?? false
                lines.append("    sub: \(type(of: sub)) hidden=\(sub.isHidden) alpha=\(String(format: "%.2f", sub.alpha)) uie=\(sub.isUserInteractionEnabled) containsFlutter=\(hasFlutter) frame=\(NSCoder.string(for: sub.frame))")
                for child in sub.subviews.prefix(6) {
                    let childHasFlutter = flutterView.map { child === $0 || $0.isDescendant(of: child) } ?? false
                    lines.append("      child: \(type(of: child)) hidden=\(child.isHidden) alpha=\(String(format: "%.2f", child.alpha)) uie=\(child.isUserInteractionEnabled) containsFlutter=\(childHasFlutter) frame=\(NSCoder.string(for: child.frame))")
                    for grand in child.subviews.prefix(4) {
                        lines.append("        grand: \(type(of: grand)) hidden=\(grand.isHidden) alpha=\(String(format: "%.2f", grand.alpha)) uie=\(grand.isUserInteractionEnabled) frame=\(NSCoder.string(for: grand.frame))")
                    }
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func appendShareLifecycleLog(_ message: String) {
        NSLog("[OmiSceneDelegate] %@", message)
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let fileURL = docs.appendingPathComponent("share_lifecycle.log")
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let entry = "[\(timestamp)] \(message)\n"
        guard let entryData = entry.data(using: .utf8) else { return }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            if let existing = try? Data(contentsOf: fileURL), existing.count + entryData.count > Self.shareLogMaxBytes {
                let combined = existing + entryData
                let trimmed = combined.suffix(Self.shareLogMaxBytes / 2)
                try? Data(trimmed).write(to: fileURL, options: .atomic)
                return
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                handle.seekToEndOfFile()
                handle.write(entryData)
                return
            }
        }
        try? entryData.write(to: fileURL, options: .atomic)
    }

    override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            if (UIApplication.shared.delegate as? AppDelegate)?.rayBanMetaHostApi?.handleUrl(context.url) == true {
                continue
            }
            OmiSceneLinkRouter.forward(context.url)
            forwardOAuthCallback(context.url)
        }
        super.scene(scene, openURLContexts: URLContexts)
    }

    override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        #if OMI_SIRI_PROBE && compiler(>=6.4)
        logSpotlightProbe(userActivity, phase: "warm")
        #endif
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) { OmiSpotlightActivityRoute.handle(userActivity) }
        #endif
        if let url = userActivity.webpageURL { OmiSceneLinkRouter.forward(url) }
        super.scene(scene, continue: userActivity)
    }

    #if OMI_SIRI_PROBE && compiler(>=6.4)
    private func logSpotlightProbe(_ activity: NSUserActivity, phase: String) {
        let entityType: String
        let entityID: String
        if #available(iOS 18.2, *) {
            let entity = activity.appEntityIdentifier
            entityType = entity.map { String(describing: $0.entityType) } ?? "nil"
            entityID = entity?.identifier ?? "nil"
        } else {
            entityType = "unavailable"
            entityID = "unavailable"
        }
        NSLog("[SiriSceneProbe] phase=%@ type=%@ itemID=%@ entityType=%@ entityID=%@ userInfo=%@",
              phase, activity.activityType,
              activity.userInfo?[CSSearchableItemActivityIdentifier] as? String ?? "nil",
              entityType, entityID, String(describing: activity.userInfo ?? [:]))
    }
    #endif

    private func forwardOAuthCallback(_ url: URL) {
        guard url.scheme?.hasPrefix("com.googleusercontent.apps.") == true,
              let app = UIApplication.shared.delegate as? AppDelegate else { return }
        _ = app.application(UIApplication.shared, open: url, options: [:])
    }
}

/// Shared by cold and warm scene callbacks; the simulator probe exercises it
/// without depending on a live OAuth account or a Flutter engine.
enum OmiSceneLinkRouter {
    static func forward(_ url: URL) { AppLinks.shared.handleLink(url: url) }
    static func forward(urls: [URL], activities: [NSUserActivity]) {
        urls.forEach(forward)
        activities.compactMap(\.webpageURL).forEach(forward)
    }
}

#if compiler(>=6.4)
/// The Spotlight activity contains an App Entity identifier, not an Omi URL.
/// Only an entity still present in the current owner's snapshot may navigate.
@available(iOS 27.0, *)
enum OmiSpotlightActivityRoute {
    struct Target: Equatable {
        let kinds: [String]
        let id: String
    }

    static func target(_ activity: NSUserActivity) -> Target? {
        guard activity.activityType == CSSearchableItemActionType else { return nil }
        let raw = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        let entity = activity.appEntityIdentifier ?? raw.flatMap(EntityIdentifier.init(activityIdentifier:))
        if let entity, !entity.identifier.isEmpty {
            switch ObjectIdentifier(entity.entityType) {
            case ObjectIdentifier(ConversationEntity.self):
                if let explicit = urlTarget(raw), explicit.id == entity.identifier,
                   explicit.kinds.first == "conversation" || explicit.kinds.first == "memory" {
                    return explicit
                }
                return Target(kinds: ["conversation", "memory"], id: entity.identifier)
            case ObjectIdentifier(MemoryEntity.self):
                return Target(kinds: ["memory"], id: entity.identifier)
            case ObjectIdentifier(TaskEntity.self):
                return Target(kinds: ["task"], id: entity.identifier)
            default: break
            }
        }
        // Old iOS indexes included a URL as relatedUniqueIdentifier. Accept
        // one if Spotlight supplies it as its activity identifier, but never
        // trust it without the same current-owner snapshot check below.
        return urlTarget(raw)
    }

    private static func urlTarget(_ raw: String?) -> Target? {
        guard let raw, let url = URLComponents(string: raw), url.scheme == "omi",
              let kind = url.host, ["conversation", "memory", "task"].contains(kind),
              let id = url.path.split(separator: "/").first.map(String.init),
              url.path.split(separator: "/").count == 1, !id.isEmpty else { return nil }
        return Target(kinds: [kind], id: id)
    }

    static func handle(_ activity: NSUserActivity) {
        guard activity.activityType == CSSearchableItemActionType else { return }
        let started = Date()
        guard let target = target(activity) else {
            SiriTelemetry.intent("open", outcome: "server", started: started, entryPath: "user_activity")
            return
        }
        let matches = target.kinds.filter {
            SiriSnapshotStore.shared.containsCurrentEntity(type: $0, id: target.id)
        }
        guard matches.count == 1, let kind = matches.first else {
            SiriTelemetry.intent("open", outcome: "auth", started: started, entryPath: "user_activity")
            return
        }
        _ = SiriBridge.shared.navigate(SiriBridge.entityRoute(kind: kind, id: target.id),
                                       entryPath: "user_activity")
    }
}
#endif
