import Foundation

public final class Hamon {

  // MARK: - Singleton
  public static let shared = Hamon()

  // MARK: - Properties

  /// Everything below is guarded by `lock` — setters run on the caller's thread
  /// while `updateUserDataSync` and the public getters read from elsewhere.
  private let lock = NSLock()

  private var isInitialized = false
  private var baseURL: String?
  private var _userId: String?
  private var fcmToken: String?
  private var firebaseMessagingId: String?
  private var affiseID: String?
  private var promoCode: String?
  private var webCustomerID: String?
  private var gdprConsentStatus: String?
  /// The IDFA the last PATCH carried — lets `checkTrackingAuthorization` tell a fresh
  /// grant from one already reported.
  private var reportedIdfa: String?
  private var networkService: HNetworkService?
  private var updateGeneration = 0

  private let deviceInfoService = HDeviceInfoService()
  private let encryptionService = HEncryptionService()
  private let eventQueue = HEventQueue()
  /// Ad load attempts: own queue, so their volume does not delay custom events. A failed batch is put back.
  /// Kept on disk, so attempts made offline are sent at the next launch if the app is closed meanwhile.
  private let adRequestQueue = HEventQueue(
    label: "com.hamon.adrequestqueue",
    maxEventsBeforeFlush: 50,
    maxTimeBeforeFlush: 30,
    maxBatchSize: 100,
    maxQueuedEvents: 5000,
    persistenceFile: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("Hamon", isDirectory: true)
      .appendingPathComponent("ad_requests.json")
  )
  private let storage = HStorage()
  private let connectivityService = HConnectivityService()
  private let publicIPService = HPublicIPService()
  private let sessionTracker: HSessionTracker
  private let paywallTracker: HPaywallTracker
  private let onDeviceConversionService: HOnDeviceConversionService
  private let trackingMonitor = HTrackingMonitor()

  /// Serial, so two PATCHes can never overlap or land out of order.
  private let updateQueue = DispatchQueue(label: "com.hamon.userdata", qos: .utility)

  /// Setters tend to arrive in bursts at launch (`setUserId`, `setFCM`, `setAffiseId`
  /// within the same run loop). Collapsing them into one PATCH avoids a storm of
  /// near-identical requests.
  private static let updateCoalescingDelay: DispatchTimeInterval = .milliseconds(300)

  private init() {
    sessionTracker = HSessionTracker(storage: storage)
    paywallTracker = HPaywallTracker(storage: storage)
    onDeviceConversionService = HOnDeviceConversionService(storage: storage)
    if recordFirstOpenIfNeeded() {
      onDeviceConversionService.markNewInstall()
    }
    restoreState()
    setupEventQueueCallback()
    setupAdRequestQueueCallback()
    sessionTracker.onMetricLocked = { [weak self] in
      self?.scheduleUserDataUpdate()
    }
    onDeviceConversionService.onInfoAvailable = { [weak self] in
      self?.scheduleUserDataUpdate()
    }
    trackingMonitor.onCheck = { [weak self] in
      self?.checkTrackingAuthorization()
    }
  }

  // MARK: - Configuration

  /// Configure SDK with server IP
  /// - Parameters:
  ///   - host: Server IP address (e.g., "192.168.1.100" or "your.domain.com" for https)
  ///   - useHTTPS: Use HTTPS protocol (default: false)
  ///   - userId: Optional user identifier (Only if using custom user id instead of Firebase App Instance ID)
  public func configure(host: String, useHTTPS: Bool = false, userId: String? = nil) {
    HConfigHelper.checkATSConfiguration(for: host, useHTTPS: useHTTPS)

    let service = HNetworkService(
      serverIP: host,
      useHTTPS: useHTTPS,
      encryptionService: encryptionService
    )

    synchronized {
      self.baseURL = host
      self.networkService = service
      self.isInitialized = true
    }

    sessionTracker.start()

    let firstLaunch = Date(
      timeIntervalSince1970: TimeInterval(storage.integer(for: .firstOpenTimestamp)) / 1000
    )
    trackingMonitor.start(firstLaunch: firstLaunch)
    onDeviceConversionService.fetchIfNeeded(firstLaunch: firstLaunch)

    if let userId = userId {
      setUserId(userId)
    }

    // Report on every cold start, whether the id was just supplied or restored from
    // a previous launch — so the first PATCH carries the cached identifiers instead
    // of overwriting the server with nulls while we wait for the host app to hand
    // them over again. `setUserId` above may well have been a no-op (same id as last
    // launch), so this cannot be left to the setters. The debounce collapses the
    // duplicate into one request.
    guard self.userId != nil else {
#if DEBUG
      debugPrint("[Hamon] ⚠️ Waiting for userId (Firebase App Instance ID preffered)")
#endif
      return
    }
    scheduleUserDataUpdate()
  }

  // MARK: - Set userId externally

  /// Set user ID (Firebase App Instance ID recommended)
  public func setUserId(_ userId: String) {
    guard store(userId, in: \._userId, as: .userId) else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ userId set: \(userId)")
#endif
    scheduleUserDataUpdate()
  }

  // MARK: - Set affise id

  /// Set Affise ID (Affise Integration with click id)
  public func setAffiseId(_ id: String) {
    guard store(id, in: \.affiseID, as: .affiseId) else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ Affise ID set: \(id)")
#endif
    scheduleUserDataUpdate()
  }

  // MARK: - Set web customer id

  /// Set Web Customer ID (web-to-app user linking)
  public func setWebCustomerId(_ id: String) {
    guard store(id, in: \.webCustomerID, as: .webCustomerId) else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ Web Customer ID set: \(id)")
#endif
    scheduleUserDataUpdate()
  }

  // MARK: - Set FCM Token

  /// Set Firebase Cloud Messaging token, reported as `firebase_token`.
  ///
  /// Call this from `MessagingDelegate.messaging(_:didReceiveRegistrationToken:)`
  /// rather than reading `Messaging.messaging().fcmToken` once — the delegate also
  /// fires when the token arrives late or rotates. The value is cached across
  /// launches, so it only has to be supplied once per token.
  ///
  /// Apps in FID registration mode call `setFCM(installationId:)` instead. Only one push
  /// target is ever sent: this clears a previously set installation ID.
  public func setFCM(token: String) {
    guard !token.isEmpty else { return }
    let changed = store(token, in: \.fcmToken, as: .fcmToken)
    let cleared = clear(\.firebaseMessagingId, as: .firebaseMessagingId)
    guard changed || cleared else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ FCM token set")
#endif
    scheduleUserDataUpdate()
  }

  /// Set the Firebase Installation ID (FID), reported as `firebase_messaging_id`.
  ///
  /// For apps with `FirebaseMessagingInstallationIdEnabled` in Info.plist: in that mode
  /// FCM addresses pushes by FID and issues no registration token. Call this from
  /// `MessagingDelegate.messaging(_:didReceiveRegistration:)`, which fires on every launch
  /// and whenever the FID changes.
  ///
  /// Only one push target is ever sent: this clears a previously set FCM token, so a
  /// token cached before the switch to FID mode stops being reported.
  public func setFCM(installationId: String) {
    guard !installationId.isEmpty else { return }
    let changed = store(installationId, in: \.firebaseMessagingId, as: .firebaseMessagingId)
    let cleared = clear(\.fcmToken, as: .fcmToken)
    guard changed || cleared else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ FCM installation ID set")
#endif
    scheduleUserDataUpdate()
  }

  // MARK: - Set Promo Code
  public func setPromoCode(_ code: String) {
    guard store(code, in: \.promoCode, as: .promoCode) else { return }
    scheduleUserDataUpdate()
  }

  // MARK: - Set GDPR consent

  /// Record the user's GDPR consent decision, reported as `gdpr_consent_status`.
  ///
  /// Accepts only ``GdprConsent`` values. Until it is set, the SDK reports
  /// ``GdprConsent/unknown`` — the field is never null.
  public func setGdprConsent(_ status: GdprConsent) {
    guard store(status.rawValue, in: \.gdprConsentStatus, as: .gdprConsentStatus) else {
      return
    }
#if DEBUG
    debugPrint("[Hamon] ✅ GDPR consent set: \(status.rawValue)")
#endif
    scheduleUserDataUpdate()
  }

  /// String overload for hosts bridging from Kotlin/JS where the enum isn't available.
  /// Invalid values are ignored — the previous decision survives, matching Android.
  public func setGdprConsent(_ status: String) {
    guard let consent = GdprConsent(rawValue: status) else {
#if DEBUG
      debugPrint("[Hamon] ⚠️ setGdprConsent ignored: invalid status \"\(status)\"")
#endif
      return
    }
    setGdprConsent(consent)
  }

  /// The three values the backend accepts for `gdpr_consent_status`.
  public enum GdprConsent: String {
    case accepted
    case rejected
    case unknown
  }

  // MARK: - Paywall Funnel

  /// Signals that the paywall was shown.
  ///
  /// The first call ever locks in `time_to_paywall` (milliseconds since first app open)
  /// and freezes `actions_before_paywall`, `inters_shown_before_paywall` and
  /// `aoa_shown_before_paywall` from the running counters. Later calls are no-ops.
  /// Locked values survive process death.
  public func notifyPaywallOpened() {
    guard paywallTracker.notifyPaywallOpened() else { return }
    scheduleUserDataUpdate()
  }

  /// Signals that the user pressed the buy button.
  ///
  /// The first call after ``notifyPaywallOpened()`` locks in `paywall_conversion_time`,
  /// **in microseconds**. Ignored if no paywall has been reported yet — there is no
  /// retro-fill, so the ordering matters.
  public func notifyPurchaseStarted() {
    guard paywallTracker.notifyPurchaseStarted() else { return }
    scheduleUserDataUpdate()
  }

  /// Signals that the billing flow finished and the purchase was granted.
  ///
  /// The first call after ``notifyPurchaseStarted()`` locks in `click_to_pay_time`,
  /// **in whole seconds** — a sub-second flow reports `0`. Ignored if no purchase was
  /// started.
  public func notifyPurchaseCompleted() {
    guard paywallTracker.notifyPurchaseCompleted() else { return }
    scheduleUserDataUpdate()
  }

  /// Increments the count of user interactions before the paywall.
  ///
  /// Frozen into `actions_before_paywall` by the first ``notifyPaywallOpened()``. What
  /// counts as an action is entirely up to the host app — typically a tap handler in a
  /// base view controller. Distinct from `taps_count_first_30s`, which is automatic.
  public func notifyUserAction() {
    paywallTracker.notifyUserAction()
  }

  /// Increments the count of interstitial ads shown, frozen into
  /// `inters_shown_before_paywall` by the first ``notifyPaywallOpened()``.
  public func notifyInterstitialShown() {
    paywallTracker.notifyInterstitialShown()
  }

  /// Increments the count of App Open Ads shown, frozen into `aoa_shown_before_paywall`
  /// by the first ``notifyPaywallOpened()``.
  public func notifyAoaShown() {
    paywallTracker.notifyAoaShown()
  }

  // MARK: - Tap tracking

  /// Opt into collecting `taps_count_first_30s`.
  ///
  /// Counting taps requires swizzling `UIWindow.sendEvent(_:)`, which is process-wide and
  /// can collide with other SDKs that hook the same method — so it is off unless the host
  /// app asks for it. Uses public API only. Call once, early, alongside `configure`.
  public func enableTapTracking() {
    sessionTracker.enableTapTracking()
  }

  // MARK: - Identity

  /// The identifier this instance reports to Hamon — the Firebase App Instance ID
  /// unless a custom id was supplied. Restored automatically across launches.
  public var userId: String? {
    synchronized { _userId }
  }

  /// ``userId`` reshaped into the RFC 4122 layout StoreKit requires for
  /// `appAccountToken`, or `nil` when no id is set or it isn't 32 hex characters.
  ///
  /// ```swift
  /// var options: Set<Product.PurchaseOption> = []
  /// if let token = Hamon.shared.appAccountToken {
  ///   options.insert(.appAccountToken(token))
  /// }
  /// let result = try await product.purchase(options: options)
  /// ```
  ///
  /// Apple writes the token into the transaction permanently and echoes it back in
  /// App Store Server Notifications, which is what lets the backend match a purchase
  /// to this instance. Pass it on every purchase — subscription, resubscription and
  /// one-off alike; renewals inherit it automatically.
  public var appAccountToken: UUID? {
    guard let userId = userId else { return nil }
    return Hamon.appAccountToken(from: userId)
  }

  /// Converts a Firebase App Instance ID (32 hex characters, no dashes) into the
  /// RFC 4122 layout Apple requires for `appAccountToken`.
  ///
  /// `"b9660c2a16297c54d42d5a3986c6e6c8"` → `"b9660c2a-1629-7c54-d42d-5a3986c6e6c8"`
  ///
  /// Only dashes are inserted — the characters themselves are untouched, so the
  /// backend recovers the original App Instance ID by stripping them back out. The
  /// result is therefore usually not a valid UUIDv4 (the version nibble is whatever
  /// Firebase produced), which is fine: StoreKit only requires the 8-4-4-4-12 shape.
  ///
  /// - Returns: `nil` unless the input is exactly 32 hexadecimal characters.
  public static func appAccountToken(from appInstanceID: String) -> UUID? {
    let normalized = appInstanceID
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()

    // Deliberately not `Character.isHexDigit`, which also accepts fullwidth and
    // other Unicode hex forms that UUID(uuidString:) would reject.
    guard normalized.count == 32,
          normalized.allSatisfy({ hexDigits.contains($0) }) else {
      return nil
    }

    let characters = Array(normalized)
    let hyphenated = String(characters[0..<8]) + "-"
      + String(characters[8..<12]) + "-"
      + String(characters[12..<16]) + "-"
      + String(characters[16..<20]) + "-"
      + String(characters[20..<32])

    return UUID(uuidString: hyphenated)
  }

  private static let hexDigits = Set("0123456789abcdef")

  // MARK: - Event Tracking

  /// Log analytics event
  /// - Parameters:
  ///   - name: Event name
  ///   - parameters: Event parameters (optional)
  public func logEvent(_ name: String, parameters: [String: Any] = [:]) {
    guard synchronized({ isInitialized }) else {
#if DEBUG
      debugPrint("[Hamon] ❌ SDK not initialized")
#endif
      return
    }

    let event = HAnalyticsEvent(name: name, parameters: parameters)
    eventQueue.add(event: event)
#if DEBUG
    debugPrint("[Hamon] ✅ Event logged: \(name)")
#endif
  }

  /// Reports an ad load attempt, successful or not, for fill rate by user, format and network.
  /// Call it in every load callback, including retries and banner auto refresh. Attempts are sent
  /// in batches through their own queue; a batch that fails (e.g. offline) is sent again later.
  ///
  /// With AppLovin MAX use ``maxAdLoaded(_:adUnitName:)`` and
  /// ``maxAdLoadFailed(adUnitIdentifier:error:format:adUnitName:)`` instead.
  /// - Parameters:
  ///   - mediation: Mediation, e.g. `max`.
  ///   - loaded: Whether the ad loaded.
  ///   - format: One of `appopen`, `inter`, `banner`, `mrec`, `rewarded`, `native`.
  ///   - adUnitId: Ad unit id.
  ///   - adUnitName: Name of the ad unit, if the app knows it.
  ///   - errorCode: Error code of a failed load.
  ///   - errorMessage: Error message of a failed load.
  ///   - winnerNetwork: Network that filled a successful load.
  ///   - latencyMs: Load time in milliseconds.
  public func logAdRequest(
    mediation: String,
    loaded: Bool,
    format: String? = nil,
    adUnitId: String? = nil,
    adUnitName: String? = nil,
    errorCode: Int? = nil,
    errorMessage: String? = nil,
    winnerNetwork: String? = nil,
    latencyMs: Int? = nil
  ) {
    guard synchronized({ isInitialized }) else {
#if DEBUG
      debugPrint("[Hamon] ❌ SDK not initialized")
#endif
      return
    }
    let parameters: [String: Any?] = [
      "mediation": mediation,
      "result": loaded ? "loaded" : "failed",
      "format": format,
      "ad_unit_id": adUnitId,
      "ad_unit_name": adUnitName,
      "error_code": errorCode,
      "error_message": errorMessage,
      "winner_network": winnerNetwork,
      "latency_ms": latencyMs,
    ]
    adRequestQueue.add(event: HAnalyticsEvent(name: "ad_request", parameters: parameters.compactMapValues { $0 }))
  }

  /// Force send all buffered events
  public func flush() {
    eventQueue.flush()
    adRequestQueue.flush()
  }

  /// Clear event queue without sending
  public func clearQueue() {
    eventQueue.clear()
  }

  /// Generate Info.plist XML for ATS configuration
  public func generateInfoPlistConfiguration(host: String) -> String {
    HConfigHelper.generateInfoPlistXML(for: host)
  }

  /// Test connection to server
  public func testConnection(host: String, completion: @escaping (Bool, String) -> Void) {
    HConfigHelper.testConnection(to: host) { status, message in
      completion(status, message)
    }
  }

  // MARK: - State

  private func synchronized<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  /// Stamped as early as possible — the SDK is constructed on the host's first touch of
  /// `Hamon.shared`. Recording it here rather than on the first successful PATCH means
  /// `time_to_paywall` has a baseline even when no `userId` is ever supplied, and
  /// `app_first_open_timestamp` is closer to the truth.
  ///
  /// - Returns: `true` on the very first launch of this install.
  private func recordFirstOpenIfNeeded() -> Bool {
    guard storage.integer(for: .firstOpenTimestamp) == 0 else { return false }
    storage.set(Int(Date().timeIntervalSince1970 * 1000), for: .firstOpenTimestamp)
    return true
  }

  /// Sends the IDFA as soon as ATT is granted, without waiting for the next launch.
  /// Driven by `trackingMonitor`.
  private func checkTrackingAuthorization() {
    guard let idfa = deviceInfoService.getIDFA() else { return }
    trackingMonitor.stopPolling()
    guard synchronized({ idfa != reportedIdfa }) else { return }
#if DEBUG
    debugPrint("[Hamon] ✅ Tracking authorized, reporting IDFA")
#endif
    scheduleUserDataUpdate()
  }

  private func restoreState() {
    _userId = storage.string(for: .userId)
    fcmToken = storage.string(for: .fcmToken)
    firebaseMessagingId = storage.string(for: .firebaseMessagingId)
    affiseID = storage.string(for: .affiseId)
    promoCode = storage.string(for: .promoCode)
    webCustomerID = storage.string(for: .webCustomerId)
    gdprConsentStatus = storage.string(for: .gdprConsentStatus)
  }

  /// Assigns `value` and persists it. Returns `false` when nothing changed, so
  /// callers can skip a pointless PATCH.
  private func store(
    _ value: String,
    in keyPath: ReferenceWritableKeyPath<Hamon, String?>,
    as key: HStorage.Key
  ) -> Bool {
    let changed = synchronized { () -> Bool in
      guard self[keyPath: keyPath] != value else { return false }
      self[keyPath: keyPath] = value
      return true
    }
    guard changed else { return false }
    storage.set(value, for: key)
    return true
  }

  /// Drops the value and its persisted copy. Returns `false` when there was nothing to clear.
  private func clear(
    _ keyPath: ReferenceWritableKeyPath<Hamon, String?>,
    as key: HStorage.Key
  ) -> Bool {
    let cleared = synchronized { () -> Bool in
      guard self[keyPath: keyPath] != nil else { return false }
      self[keyPath: keyPath] = nil
      return true
    }
    guard cleared else { return false }
    storage.set(nil, for: key)
    return true
  }

  // MARK: - Private Methods

  /// Coalesces bursts of setter calls into a single PATCH — only the last
  /// scheduled update survives the debounce window.
  private func scheduleUserDataUpdate() {
    let generation = synchronized { () -> Int in
      updateGeneration &+= 1
      return updateGeneration
    }

    updateQueue.asyncAfter(deadline: .now() + Hamon.updateCoalescingDelay) { [weak self] in
      guard let self = self else { return }
      guard self.synchronized({ generation == self.updateGeneration }) else { return }
      self.updateUserDataSync()
    }
  }

  private func setupEventQueueCallback() {
    eventQueue.onFlush = { [weak self] events in
      guard let self = self else { return }

      let (userId, networkService) = self.synchronized { (self._userId, self.networkService) }
      guard let userId = userId, let networkService = networkService else { return }

      networkService.sendEvents(
        firebaseAppId: userId,
        events: events
      ) { result in
        switch result {
        case .success:
#if DEBUG
          debugPrint("[Hamon] ✅ Sent \(events.count) events successfully")
#endif
        case .failure(let error):
#if DEBUG
          debugPrint("[Hamon] ❌ Error sending events: \(error.localizedDescription)")
#endif
        }
      }
    }
  }

  private func setupAdRequestQueueCallback() {
    adRequestQueue.onFlush = { [weak self] attempts in
      guard let self = self else { return }

      let (userId, networkService) = self.synchronized { (self._userId, self.networkService) }
      guard let userId = userId, let networkService = networkService else {
        // Not configured yet: keep them.
        self.adRequestQueue.postpone(events: attempts, retryAfter: Hamon.adRequestRetryDelay)
        return
      }
      guard let package = self.deviceInfoService.getAppleId() else {
        // Without AppStoreID nothing is sent, as with user data: drop them.
        self.adRequestQueue.confirm(events: attempts)
        return
      }
      let appVersion = self.deviceInfoService.getAppVersion()

      networkService.sendAdRequests(
        firebaseAppId: userId,
        adRequests: attempts.map { Hamon.adRequestItem($0, package: package, appVersion: appVersion) }
      ) { result in
        switch result {
        case .success:
          self.adRequestQueue.confirm(events: attempts)
#if DEBUG
          debugPrint("[Hamon] ✅ Sent \(attempts.count) ad requests")
#endif
        case .failure(let error):
          self.adRequestQueue.postpone(events: attempts, retryAfter: Hamon.adRequestRetryDelay)
#if DEBUG
          debugPrint("[Hamon] ❌ Error sending ad requests, retry later: \(error.localizedDescription)")
#endif
        }
      }
    }
  }

  private static let adRequestRetryDelay: TimeInterval = 30

  private static func adRequestItem(_ event: HAnalyticsEvent, package: String, appVersion: String?) -> HAdRequestItem {
    let p = event.parameters
    return HAdRequestItem(
      uuid: event.uuid,
      timestamp: event.timestamp,
      package: package,
      platform: "ios",
      appVersion: appVersion,
      hamonVersion: HamonConstants.libVersion,
      mediation: p["mediation"]?.value as? String ?? "",
      result: p["result"]?.value as? String ?? "",
      format: p["format"]?.value as? String,
      adUnitId: p["ad_unit_id"]?.value as? String,
      adUnitName: p["ad_unit_name"]?.value as? String,
      errorCode: p["error_code"]?.value as? Int,
      errorMessage: p["error_message"]?.value as? String,
      winnerNetwork: p["winner_network"]?.value as? String,
      latencyMs: p["latency_ms"]?.value as? Int
    )
  }

  private func updateUserDataSync() {
    let snapshot = synchronized {
      (
        userId: _userId,
        networkService: networkService,
        fcmToken: fcmToken,
        firebaseMessagingId: firebaseMessagingId,
        affiseID: affiseID,
        promoCode: promoCode,
        webCustomerID: webCustomerID,
        gdprConsentStatus: gdprConsentStatus
      )
    }

    guard let userId = snapshot.userId, let networkService = snapshot.networkService else {
      return
    }

    guard let appleId = deviceInfoService.getAppleId() else {
#if DEBUG
      debugPrint("[Hamon] ❌ Skipping user data update: AppStoreID is not configured in Info.plist")
#endif
      return
    }
#if DEBUG
    debugPrint("[Hamon] ℹ️ User ID: \(userId)")
#endif
    // Current timestamp in milliseconds
    let nowMillis = Int(Date().timeIntervalSince1970 * 1000)

    // appFirstOpenTimestamp
    let firstOpenTimestamp = storage.integer(for: .firstOpenTimestamp)
    if firstOpenTimestamp == 0 {
      storage.set(nowMillis, for: .firstOpenTimestamp)
    }

    let storageBytes = deviceInfoService.getStorageBytes()
    // Blocks this serial queue for at most a few seconds — later PATCHes simply queue
    // up behind it, and the debounce has already collapsed bursts.
    let publicIP = publicIPService.fetch()
    let idfa = deviceInfoService.getIDFA()
    synchronized { reportedIdfa = idfa }

    let userData = HUserData(
      package: appleId,
      appFirstOpenTimestamp: firstOpenTimestamp != 0 ? firstOpenTimestamp : nowMillis,
      appLastUpdateTimestamp: nowMillis,
      firebaseToken: snapshot.fcmToken,
      firebaseMessagingId: snapshot.firebaseMessagingId,
      geo: deviceInfoService.getCountryCode(),
      osVersion: deviceInfoService.getOSVersion(),
      device: nil,
      deviceModel: deviceInfoService.getDevice(),
      appVersion: deviceInfoService.getAppVersion(),
      referrer: nil,
      tenjinAnalyticsInstallationId: nil,
      isLimitedAdTracking: deviceInfoService.isLimitedAdTracking(),
      advertisingId: deviceInfoService.getAdvertisingId(),
      appVersionCode: deviceInfoService.getAppVersionCode(),
      buildId: deviceInfoService.getBuildId(),
      locale: deviceInfoService.getLocale(),
      hints: nil,
      affiseID: snapshot.affiseID,
      promoCode: snapshot.promoCode,
      webCustomerID: snapshot.webCustomerID,
      connectionType: connectivityService.getConnectionType(),
      screenResolution: deviceInfoService.screenResolution,
      ramTotalBytes: deviceInfoService.getRamTotalBytes(),
      manufacturer: HamonConstants.manufacturer,
      brand: HamonConstants.brand,
      storageTotal: storageBytes.total,
      storageFree: storageBytes.free,
      gdprConsentStatus: snapshot.gdprConsentStatus ?? GdprConsent.unknown.rawValue,
      hamonVersion: HamonConstants.libVersion,
      timeToPaywall: paywallTracker.timeToPaywall,
      actionsBeforePaywall: paywallTracker.actionsBeforePaywall,
      intersShownBeforePaywall: paywallTracker.intersShownBeforePaywall,
      aoaShownBeforePaywall: paywallTracker.aoaShownBeforePaywall,
      paywallConversionTime: paywallTracker.paywallConversionTime,
      clickToPayTime: paywallTracker.clickToPayTime,
      sessionLengthFirst: sessionTracker.sessionLengthFirst,
      tapsCountFirst30s: sessionTracker.tapsCountFirst30s,
      idfv: deviceInfoService.getIDFV(),
      idfa: idfa,
      odmInfo: onDeviceConversionService.odmInfo,
      reportedIpv4: publicIP.ipv4,
      reportedIpv6: publicIP.ipv6,
      screenScale: deviceInfoService.screenScale,
      preferredLanguages: deviceInfoService.getPreferredLanguages(),
      deviceTimezone: deviceInfoService.getDeviceTimezone(),
      nativeScreenResolution: deviceInfoService.nativeScreenResolution
    )

    networkService.updateUser(firebaseAppId: userId, userData: userData) { result in
      switch result {
      case .success:
#if DEBUG
        debugPrint("[Hamon] ✅ User data updated successfully")
#endif
      case .failure(let error):
#if DEBUG
        debugPrint("[Hamon] ❌ Error updating user data: \(error.localizedDescription)")
#endif
      }
    }
  }

}
