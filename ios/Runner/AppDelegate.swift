import UIKit
import Flutter
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  private var referralChannel: FlutterMethodChannel?
  private static var latestDriverCode: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    setupLiveActivityChannel()
    setupReferralLinkChannel()
    setupScreenAwakeChannel()
    // Show notifications even when app is in foreground
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // The driver island belongs to a running shift (owner spec 2026-10-29).
  // When the user terminates the app from the switcher while it is still
  // running, end it here — best effort: `end` is async and the system
  // grants only a few seconds, and a SUSPENDED app killed from the
  // switcher never receives this callback at all. The stale sweep in
  // `start(status:)` and the backend's push end cover that case.
  override func applicationWillTerminate(_ application: UIApplication) {
    // The manager is @available(iOS 16.2, *): without this guard the whole
    // archive fails ("only available in iOS 16.2 or newer", OTA run 2026-10-29).
    if #available(iOS 16.2, *) {
      CruiseLiveActivityManager.shared.stop()
    }
    super.applicationWillTerminate(application)
  }

  // ── Screen on while the driver is online / on a trip (Dart ScreenAwake,
  //    owner 2026-11-17). iOS only honors the flag while Cruise is the app
  //    on screen, so a backgrounded app never keeps the phone awake.
  private func setupScreenAwakeChannel() {
    guard let registrar = self.registrar(forPlugin: "CruiseScreenAwakeChannel") else { return }
    let channel = FlutterMethodChannel(
      name: "cruise/screen",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "keepOn" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let on = call.arguments as? Bool ?? false
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = on
      }
      result(nil)
    }
  }

  // ── Live Activity bridge (driver online → Cruise logo in the Dynamic
  //    Island). Uses the plugin registrar's messenger rather than
  //    window.rootViewController so it works under the UIScene lifecycle
  //    (SceneDelegate owns the window; it may not exist yet here).
  private func setupLiveActivityChannel() {
    guard let registrar = self.registrar(forPlugin: "CruiseLiveActivityChannel") else { return }
    let channel = FlutterMethodChannel(
      name: "cruise/live_activity",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      // 16.2, not 16.1: the modern ActivityKit calls used below
      // (request(content:), update(_:), end(_:dismissalPolicy:)) shipped
      // in 16.2, and using them inside a 16.1 context does not compile.
      guard #available(iOS 16.2, *) else {
        result(false) // older iOS: silently unsupported, never an error
        return
      }
      let args = call.arguments as? [String: Any]
      let status = args?["status"] as? String ?? "online"
      let fare = args?["fare"] as? String ?? ""
      let perHour = args?["perHour"] as? String ?? ""
      let miles = args?["miles"] as? String ?? ""
      let minutes = args?["minutes"] as? String ?? ""
      switch call.method {
      case "start":
        CruiseLiveActivityManager.shared.start(status: status)
        result(true)
      case "update":
        CruiseLiveActivityManager.shared.update(status: status)
        result(true)
      case "driverState":
        // The driver's card as the owner-approved drawing (2026-11-09):
        // the shift (earnings, time online), the trip leg (rider, address,
        // minutes, the free wait) and "Ganaste $X" after a ride. Older
        // binaries answer NotImplemented here and Dart falls back to
        // "update" with the plain status.
        CruiseLiveActivityManager.shared.driverState(
          CruiseActivityAttributes.ContentState(
            status: status,
            since: Date(),
            phase: args?["phase"] as? String ?? "",
            riderName: args?["riderName"] as? String ?? "",
            riderRating: args?["riderRating"] as? String ?? "",
            riderPhotoUrl: args?["riderPhotoUrl"] as? String ?? "",
            address: args?["address"] as? String ?? "",
            legStart: optionalEpochSeconds(args?["legStart"]),
            legEnd: optionalEpochSeconds(args?["legEnd"]),
            freeWaitEnd: optionalEpochSeconds(args?["freeWaitEnd"]),
            waitRate: args?["waitRate"] as? String ?? "",
            earnedToday: args?["earnedToday"] as? String ?? "",
            tripsToday: args?["tripsToday"] as? String ?? "",
            tripEarned: args?["tripEarned"] as? String ?? "",
            onlineSince: optionalEpochSeconds(args?["onlineSince"])))
        result(true)
      case "offer":
        // A ride offer came in — put it on the running activity. `true`
        // here means the call was accepted, not that the island changed:
        // the work is enqueued and ActivityKit can still refuse it.
        CruiseLiveActivityManager.shared.offer(
          fare: fare, perHour: perHour, miles: miles, minutes: minutes)
        result(true)
      case "pushTokenHookReady":
        // Dart's pushToken handler just came up. Replay whatever Apple
        // handed us before anybody was listening — the push-to-start
        // token emits at process start, seconds before Dart runs, and
        // without this replay that first emission is dropped and the
        // backend never learns the channel (prod had every driver row
        // with NULL Live Activity tokens: offers to a backgrounded app
        // could only ever arrive as the plain FCM banner).
        CruiseLiveActivityManager.shared.flushPendingTokens()
        result(true)
      case "activitiesEnabled":
        // Settings > Cruise > Live Activities: when it is off, every
        // island path (start, offer, push-to-start) silently no-ops and
        // prod showed zero token registrations fleet-wide. The app asks
        // this so the driver gets told to switch it on instead of silence.
        result(ActivityAuthorizationInfo().areActivitiesEnabled)
      case "stop":
        CruiseLiveActivityManager.shared.stop()
        result(true)
      case "startRide":
        CruiseLiveActivityManager.shared.startRide(
          phase: args?["phase"] as? String ?? "en_route",
          startedAt: epochSeconds(args?["startedAt"]),
          dropoffAt: epochSeconds(args?["dropoffAt"]),
          dropoffAddress: args?["dropoffAddress"] as? String ?? "",
          driverName: args?["driverName"] as? String ?? "",
          driverRating: args?["driverRating"] as? String ?? "",
          driverPhotoUrl: args?["driverPhotoUrl"] as? String ?? "",
          carImage: args?["carImage"] as? String ?? "",
          carLine: args?["carLine"] as? String ?? "",
          plate: args?["plate"] as? String ?? "")
        result(true)
      case "updateRide":
        CruiseLiveActivityManager.shared.updateRide(
          phase: args?["phase"] as? String ?? "en_route",
          startedAt: epochSeconds(args?["startedAt"]),
          dropoffAt: epochSeconds(args?["dropoffAt"]),
          dropoffAddress: args?["dropoffAddress"] as? String ?? "",
          driverName: args?["driverName"] as? String ?? "",
          driverRating: args?["driverRating"] as? String ?? "",
          driverPhotoUrl: args?["driverPhotoUrl"] as? String ?? "",
          carImage: args?["carImage"] as? String ?? "",
          carLine: args?["carLine"] as? String ?? "",
          plate: args?["plate"] as? String ?? "")
        result(true)
      case "endRide":
        CruiseLiveActivityManager.shared.endRide()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Push channels for the offer card on a backgrounded/killed app. The
    // tokens flow native → Dart → backend; dispatch then paints the Live
    // Activity directly over APNs (FCM cannot touch a Live Activity).
    if #available(iOS 16.2, *) {
      CruiseLiveActivityManager.shared.onPushToken = { kind, token in
        channel.invokeMethod("pushToken", arguments: ["kind": kind, "token": token])
      }
      CruiseLiveActivityManager.shared.startPushToStartObserver()
    }
  }

  // Driver referral Universal Links (/drive/{code}) use the same Dart channel
  // as Android. The latest code is cached natively so a cold start can ask for
  // it after Flutter is ready instead of dropping the first event.
  private func setupReferralLinkChannel() {
    guard let registrar = self.registrar(forPlugin: "CruiseReferralLinkChannel") else { return }
    let channel = FlutterMethodChannel(
      name: "cruise/referral_link",
      binaryMessenger: registrar.messenger()
    )
    referralChannel = channel
    channel.setMethodCallHandler { call, result in
      if call.method == "getPendingDriverCode" {
        result(AppDelegate.latestDriverCode)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // Handles /drive/{code} on the backend host and the brand domain (the
  // brand site's hosting redirects it to the backend when the app is not
  // installed; when it IS installed, the AASA file served there opens the
  // app directly). Under the UIScene lifecycle NSUserActivity is delivered
  // to the SceneDelegate (scene(_:continue:) / willConnectTo options),
  // NEVER to application(_:continue:) — so the SceneDelegate forwards here.
  static func handleDriverReferralUrl(_ url: URL) -> Bool {
    let allowedHosts = [
      "cruiseapp2-production.up.railway.app",
      "cruiseinride.com",
      "www.cruiseinride.com",
    ]
    guard let host = url.host, allowedHosts.contains(host),
          url.path.hasPrefix("/drive/") else { return false }
    let parts = url.path.split(separator: "/")
    guard parts.count >= 2, !parts[1].isEmpty else { return true }
    let code = String(parts[1]).uppercased()
    AppDelegate.latestDriverCode = code
    (UIApplication.shared.delegate as? AppDelegate)?
      .referralChannel?.invokeMethod("driverReferralLink", arguments: code)
    return true
  }

  // Show notification banner/alert/sound even when app is open
  @available(iOS 10, *)
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // User spec 2026-09-17: a ride OFFER while the driver is inside the app
    // must NOT banner — the in-app offer card owns the screen (and plays its
    // own sound). The phone notification is the BACKGROUND path only. This
    // delegate beats FCM's setForegroundNotificationPresentationOptions, so
    // the suppression has to live here.
    let type = notification.request.content.userInfo["type"] as? String ?? ""
    let offerTypes: Set<String> = ["trip_offer", "new_offer", "ride_offer", "offer"]
    if offerTypes.contains(type) {
      completionHandler([])
      return
    }
    // Owner spec 2026-11-01: every FCM push that lands with the app OPEN is
    // drawn by Flutter as the glass banner (GlassNotificationBanner, from
    // FirebaseMessaging.onMessage — the firebase_messaging plugin delivers
    // onMessage first and then forwards here). A system banner too would put
    // two on screen, so FCM keeps only its sound and badge. Local
    // notifications (no gcm.message_id: scheduled reminders, …) never reach
    // onMessage and keep the system banner below.
    if notification.request.content.userInfo["gcm.message_id"] != nil {
      completionHandler([.sound, .badge])
      return
    }
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .sound, .badge])
    } else {
      completionHandler([.alert, .sound, .badge])
    }
  }

  // Handle notification tap
  @available(iOS 10, *)
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }
}

// MethodChannel numbers land as NSNumber and may cast to either side.
private func epochSeconds(_ v: Any?) -> Date {
  if let d = v as? Double { return Date(timeIntervalSince1970: d) }
  if let i = v as? Int { return Date(timeIntervalSince1970: TimeInterval(i)) }
  return Date()
}

/// Same, but nil when Dart sent nothing — "no free wait", "no leg yet".
private func optionalEpochSeconds(_ v: Any?) -> Date? {
  if let d = v as? Double { return Date(timeIntervalSince1970: d) }
  if let i = v as? Int { return Date(timeIntervalSince1970: TimeInterval(i)) }
  return nil
}

// ═══════════════════════════════════════════════════════════════════
//  ActivityKit manager — one activity at a time. start() ends any
//  stale activities first (the handle is lost across app restarts, so
//  it sweeps Activity<...>.activities rather than trusting its own
//  reference). Every call is fail-soft: a Live Activity is cosmetic
//  and must never take the driver flow down with it.
// ═══════════════════════════════════════════════════════════════════

#if canImport(ActivityKit)
@available(iOS 16.2, *)
final class CruiseLiveActivityManager {
  static let shared = CruiseLiveActivityManager()
  private var activity: Activity<CruiseActivityAttributes>?

  /// Called with ("push_to_start" | "activity", hexToken) whenever Apple
  /// hands us a Live Activity push channel. Set by the AppDelegate, which
  /// forwards it to Dart for registration with the backend.
  var onPushToken: ((String, String) -> Void)?
  private var pushToStartObserverStarted = false

  /// Latest token seen per kind ("push_to_start" | "activity"). iOS emits
  /// the push-to-start token at app launch — before Dart has installed
  /// its handler — and only re-emits on rotation, which effectively never
  /// happens within a session. The cache plus flushPendingTokens() is what
  /// keeps that first emission from being dropped.
  private var latestTokens: [String: String] = [:]

  private func forwardToken(_ kind: String, _ token: String) {
    latestTokens[kind] = token
    onPushToken?(kind, token)
  }

  /// Dart calls this once its pushToken handler is installed: replay any
  /// token that arrived while nobody was listening.
  func flushPendingTokens() {
    for (kind, token) in latestTokens {
      onPushToken?(kind, token)
    }
  }

  private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
  }

  /// The broadcast channel that can START a Live Activity on a killed app.
  /// Emits the current token on subscribe, and every rotation after.
  func startPushToStartObserver() {
    if pushToStartObserverStarted { return }
    pushToStartObserverStarted = true
    if #available(iOS 17.2, *) {
      Task {
        NSLog("[LiveActivity] push-to-start observer RUNNING (iOS 17.2+)")
        for await data in Activity<CruiseActivityAttributes>.pushToStartTokenUpdates {
          let t = hex(data)
          NSLog("[LiveActivity] push-to-start token EMITTED (%d bytes) — forwarding to Dart", data.count)
          forwardToken("push_to_start", t)
        }
        NSLog("[LiveActivity] push-to-start token stream ENDED")
      }
    } else {
      NSLog("[LiveActivity] push-to-start UNAVAILABLE — device below iOS 17.2; only running-activity updates can arrive")
    }
  }

  /// The running activity's own channel — used for offer updates.
  private func observeActivityPushToken(_ a: Activity<CruiseActivityAttributes>) {
    if let data = a.pushToken {
      NSLog("[LiveActivity] activity token EMITTED (%d bytes) — forwarding to Dart", data.count)
      forwardToken("activity", hex(data))
    }
    Task {
      for await data in a.pushTokenUpdates {
        NSLog("[LiveActivity] activity token ROTATED (%d bytes) — forwarding to Dart", data.count)
        forwardToken("activity", hex(data))
      }
    }
  }

  // Every operation chains on the previous one. Independent detached
  // Tasks raced on quick online→offline toggles: stop()'s sweep could
  // land AFTER start()'s request and kill the fresh activity — or the
  // reverse, leaving the island alive while offline.
  private var chain: Task<Void, Never>?

  private func enqueue(_ op: @escaping () async -> Void) {
    let previous = chain
    chain = Task {
      await previous?.value
      await op()
    }
  }

  func start(status: String) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      // Silent until now, and indistinguishable from our code never running.
      // This is the switch under Settings > Cruise > Live Activities: when it
      // is off nothing we do here can put anything on the lock screen.
      NSLog("[LiveActivity] start refused: Live Activities are disabled for "
        + "this app in Settings — nothing will appear on the lock screen")
      return
    }
    let state = CruiseActivityAttributes.ContentState(status: status, since: Date())
    enqueue {
      // End stale ones (e.g. left over from a force-killed session).
      for stale in Activity<CruiseActivityAttributes>.activities {
        await stale.end(nil, dismissalPolicy: .immediate)
      }
      do {
        let act = try Activity.request(
          attributes: CruiseActivityAttributes(),
          content: .init(state: state, staleDate: nil)
        )
        self.activity = act
        self.observeActivityPushToken(act)
        // Re-register the push-to-start channel on every shift start.
        // Its launch-time emission races Dart's handler install and
        // loses, and rotations are too rare to rely on — reading the
        // current value here, when Dart is guaranteed to be listening,
        // is what keeps the backend's copy fresh.
        if #available(iOS 17.2, *) {
          Task {
            if let data = await Activity<CruiseActivityAttributes>.pushToStartToken {
              self.forwardToken("push_to_start", self.hex(data))
            }
          }
        }
      } catch {
        // Denied in Settings, backgrounded, or system limit. Logged because
        // a start that quietly failed is why offer() later finds nothing
        // running.
        NSLog("[LiveActivity] start failed: %@", "\(error)")
      }
    }
  }

  func update(status: String) {
    let state = CruiseActivityAttributes.ContentState(status: status, since: Date())
    enqueue {
      for a in Activity<CruiseActivityAttributes>.activities {
        await a.update(.init(state: state, staleDate: nil))
      }
    }
  }

  /// The full driver card (shift / trip leg / just finished). Silent, like
  /// update(status:): the driver is driving — a sound on every minute
  /// would be noise; the offer is the one card that rings.
  func driverState(_ state: CruiseActivityAttributes.ContentState) {
    enqueue {
      for a in Activity<CruiseActivityAttributes>.activities {
        await a.update(.init(state: state, staleDate: nil))
      }
    }
  }

  /// A ride offer came in — show it on the Live Activity the shift
  /// already started.
  ///
  /// The `live.isEmpty` branch is a last resort, not the normal path.
  /// On iOS 16.x `Activity.request` only succeeds while the app is in the
  /// foreground; from the background it throws
  /// `ActivityAuthorizationError.visibility` (background starts arrived in
  /// iOS 17, and only for apps with an active background session). So the
  /// fallback covers "the app is open and somehow has no activity", and is
  /// a logged no-op in exactly the case — driver inside another app — where
  /// an offer card would matter most. The activity has to be started when
  /// the shift starts, which is what `start()` is for.
  func offer(fare: String, perHour: String, miles: String, minutes: String) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      NSLog("[LiveActivity] offer refused: Live Activities are disabled for "
        + "this app in Settings — the ride card cannot be shown")
      return
    }
    let state = CruiseActivityAttributes.ContentState(
      status: "offer", since: Date(),
      fare: fare, perHour: perHour, miles: miles, minutes: minutes)
    enqueue {
      let live = Activity<CruiseActivityAttributes>.activities
      if live.isEmpty {
        // Nothing to update: the shift never started one, or iOS ended it.
        // Try anyway — it works when the app is foregrounded — and say so
        // in the log when it does not, instead of reporting a card the
        // driver cannot see.
        do {
          let act = try Activity.request(
            attributes: CruiseActivityAttributes(),
            content: .init(state: state, staleDate: nil))
          self.activity = act
          self.observeActivityPushToken(act)
        } catch {
          NSLog("[LiveActivity] offer: no running activity and request "
            + "failed (backgrounded on iOS 16, denied in Settings, or "
            + "over the system limit): %@", "\(error)")
        }
        return
      }
      for a in live {
        // staleDate: the offer expires on its own, and a card still
        // showing a ride the driver can no longer take is worse than no
        // card. iOS dims it at that point without another round trip.
        //
        // The alert is what makes this VISIBLE. A plain update is silent by
        // design: iOS refreshes the content in place, leaves the Dynamic
        // Island collapsed and plays nothing — so a driver on their home
        // screen saw only the little dot and never knew a ride had come in.
        // An AlertConfiguration is what breaks the island out to its
        // expanded form, raises the banner on the lock screen, and makes the
        // handset sound. Without one there is no notification, only a
        // repaint nobody is looking at.
        let es = Locale.preferredLanguages.first?.hasPrefix("es") ?? false
        let alert = AlertConfiguration(
          title: LocalizedStringResource(stringLiteral:
            es ? "Nueva oferta de viaje" : "New ride offer"),
          body: "\(fare) · \(perHour)",
          sound: .named("cruise_online.wav"))
        await a.update(
          .init(state: state, staleDate: Date().addingTimeInterval(45)),
          alertConfiguration: alert)
      }
    }
  }

  func stop() {
    activity = nil
    enqueue {
      for a in Activity<CruiseActivityAttributes>.activities {
        await a.end(nil, dismissalPolicy: .immediate)
      }
    }
  }

  // ── Rider trip activity ────────────────────────────────────────────
  // A second, parallel activity type: the rider's trip on their own lock
  // screen. Same one-at-a-time rule, same stale sweep — the handle is
  // lost across restarts, so Activity<...>.activities is the truth.
  private var rideActivity: Activity<CruiseRideActivityAttributes>?

  /// The ride activity's own push channel, so the backend can repaint it
  /// (phase changes, ETA shifts) while the rider's app is killed.
  private func observeRidePushToken(_ a: Activity<CruiseRideActivityAttributes>) {
    if let data = a.pushToken {
      NSLog("[LiveActivity] ride activity token EMITTED (%d bytes) — forwarding to Dart", data.count)
      forwardToken("ride_activity", hex(data))
    }
    Task {
      for await data in a.pushTokenUpdates {
        NSLog("[LiveActivity] ride activity token ROTATED (%d bytes) — forwarding to Dart", data.count)
        forwardToken("ride_activity", hex(data))
      }
    }
  }

  private func rideState(
    phase: String, startedAt: Date, dropoffAt: Date,
    dropoffAddress: String, driverName: String, driverRating: String,
    driverPhotoUrl: String, carImage: String,
    carLine: String, plate: String
  ) -> CruiseRideActivityAttributes.ContentState {
    CruiseRideActivityAttributes.ContentState(
      phase: phase, startedAt: startedAt, dropoffAt: dropoffAt,
      dropoffAddress: dropoffAddress, driverName: driverName,
      driverRating: driverRating, driverPhotoUrl: driverPhotoUrl,
      carImage: carImage, carLine: carLine, plate: plate)
  }

  func startRide(
    phase: String, startedAt: Date, dropoffAt: Date,
    dropoffAddress: String, driverName: String, driverRating: String,
    driverPhotoUrl: String, carImage: String,
    carLine: String, plate: String
  ) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      NSLog("[LiveActivity] startRide refused: Live Activities are disabled "
        + "for this app in Settings — nothing will appear on the lock screen")
      return
    }
    let state = rideState(
      phase: phase, startedAt: startedAt, dropoffAt: dropoffAt,
      dropoffAddress: dropoffAddress, driverName: driverName,
      driverRating: driverRating, driverPhotoUrl: driverPhotoUrl,
      carImage: carImage, carLine: carLine, plate: plate)
    enqueue {
      for stale in Activity<CruiseRideActivityAttributes>.activities {
        await stale.end(nil, dismissalPolicy: .immediate)
      }
      do {
        let act = try Activity.request(
          attributes: CruiseRideActivityAttributes(),
          // staleDate (user report 2026-10-02, "la isla sigue activa con el
          // viaje terminado"): both end paths — the app's endRide and the
          // backend's APNs end — can fail when the rider kills the app and
          // no ride token ever reached the server. staleDate does NOT
          // remove the card (iOS keeps an activity up to 12 h): 90 min past
          // the shown ETA it only turns stale, and the widget then shows
          // "Abre Cruise para ver tu viaje" instead of a finished trip; the
          // app's next open ends it (LiveActivityService.endOrphanRideCard,
          // 2026-11-09). Every live updateRide re-anchors it forward, so an
          // active trip never goes stale mid-ride.
          content: .init(
            state: state,
            staleDate: dropoffAt.addingTimeInterval(90 * 60))
        )
        self.rideActivity = act
        self.observeRidePushToken(act)
      } catch {
        NSLog("[LiveActivity] startRide failed: %@", "\(error)")
      }
    }
  }

  func updateRide(
    phase: String, startedAt: Date, dropoffAt: Date,
    dropoffAddress: String, driverName: String, driverRating: String,
    driverPhotoUrl: String, carImage: String,
    carLine: String, plate: String
  ) {
    let state = rideState(
      phase: phase, startedAt: startedAt, dropoffAt: dropoffAt,
      dropoffAddress: dropoffAddress, driverName: driverName,
      driverRating: driverRating, driverPhotoUrl: driverPhotoUrl,
      carImage: carImage, carLine: carLine, plate: plate)
    enqueue {
      for a in Activity<CruiseRideActivityAttributes>.activities {
        // Silent repaint, no alert — a ringing phone on every ETA tick is
        // worse than a stale minute. Phase changes that must be seen
        // (driver arrived) come through as their own push/notification.
        // Same staleDate as startRide: 90 min past the shown ETA the card
        // turns stale ("Abre Cruise para ver tu viaje") if every end path
        // failed — stale, not removed; the app's next open ends it.
        await a.update(.init(
          state: state,
          staleDate: dropoffAt.addingTimeInterval(90 * 60)))
      }
    }
  }

  func endRide() {
    rideActivity = nil
    enqueue {
      for a in Activity<CruiseRideActivityAttributes>.activities {
        await a.end(nil, dismissalPolicy: .immediate)
      }
    }
  }
}
#endif
