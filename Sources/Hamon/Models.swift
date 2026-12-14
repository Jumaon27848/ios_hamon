import Foundation

// MARK: - User Data Models

public struct HUserData: Codable {
  public let libId: String? = nil
  public let package: String?
  public let appFirstOpenTimestamp: Int?
  public let appLastUpdateTimestamp: Int?
  public let appDeleteTimestamp: Int? = nil
  public let firebaseToken: String?
  /// Firebase Installation ID, set instead of `firebaseToken` in FID registration mode.
  public let firebaseMessagingId: String?
  public let geo: String?
  public let osVersion: String?
  public let device: String?
  public let deviceModel: String?
  public let appVersion: String?
  public let referrer: String?
  public let tenjinAnalyticsInstallationId: String?
  public let isLimitedAdTracking: Bool?
  public let advertisingId: String?
  public let osVersionInt: Int? = nil
  public let appVersionCode: Int?
  public let buildId: String?
  public let locale: String?
  public let hints: HUserHints?
  public let affiseID: String?
  public let promoCode: String?
  public let webCustomerID: String?
  public let connectionType: String?
  public let screenResolution: String?
  public let ramTotalBytes: Int?
  public let manufacturer: String?
  public let brand: String?
  public let storageTotal: Int?
  public let storageFree: Int?
  public let gdprConsentStatus: String?
  public let hamonVersion: String?
  /// Milliseconds.
  public let timeToPaywall: Int?
  public let actionsBeforePaywall: Int?
  public let intersShownBeforePaywall: Int?
  public let aoaShownBeforePaywall: Int?
  /// **Microseconds** — not milliseconds, despite the neighbouring field's name.
  public let paywallConversionTime: Int?
  /// **Whole seconds**, floored.
  public let clickToPayTime: Int?
  /// Milliseconds.
  public let sessionLengthFirst: Int?
  public let tapsCountFirst30s: Int?
  /// Always present on iOS.
  public let idfv: String?
  /// Only when ATT is authorized and the id isn't zeroed — omitted from the payload otherwise.
  public let idfa: String?
  /// Google on-device conversion info (ICM) — omitted from the payload until there is one.
  public let odmInfo: String?
  /// Public IPv4 as reported by `api.ipify.org` — null when it didn't answer.
  public let reportedIpv4: String?
  /// Public IPv6 as reported by `api6.ipify.org` — null when it didn't answer, which
  /// includes every network without IPv6.
  public let reportedIpv6: String?
  /// `UIScreen.main.scale` — points-to-pixels factor (DPR), e.g. `3.0`.
  public let screenScale: Double?
  /// `Locale.preferredLanguages`, most preferred first, e.g. `["uk-UA", "en-US"]`.
  public let preferredLanguages: [String]?
  /// `TimeZone.current.identifier`, e.g. `"Europe/Kyiv"`.
  public let deviceTimezone: String?
  /// `UIScreen.nativeBounds` in pixels, `"<width>x<height>"`, portrait-referenced.
  public let nativeScreenResolution: String?

  // Note: Android also sends `carrier`, which iOS cannot collect — CTCarrier is
  // deprecated since iOS 16 and returns the placeholder "--" from 16.4 on. The key is
  // deliberately absent from this payload rather than filled with a fake value.

  enum CodingKeys: String, CodingKey {
    case libId = "lib_id"
    case package
    case appFirstOpenTimestamp = "app_first_open_timestamp"
    case appLastUpdateTimestamp = "app_last_update_timestamp"
    case appDeleteTimestamp = "app_delete_timestamp"
    case firebaseToken = "firebase_token"
    case firebaseMessagingId = "firebase_messaging_id"
    case geo
    case osVersion = "os_version"
    case device
    case deviceModel = "device_model"
    case appVersion = "app_version"
    case referrer
    case tenjinAnalyticsInstallationId = "tenjin_analytics_installation_id"
    case isLimitedAdTracking = "is_limited_ad_tracking"
    case advertisingId = "advertising_id"
    case osVersionInt = "os_version_int"
    case appVersionCode = "app_version_code"
    case buildId = "build_id"
    case locale
    case hints
    case affiseID = "affise_clickid"
    case promoCode = "affise_promo_code"
    case webCustomerID = "web_customer_id"
    case connectionType = "connection_type"
    case screenResolution = "screen_resolution"
    case ramTotalBytes = "ram_total_bytes"
    case manufacturer
    case brand
    case storageTotal = "storage_total"
    case storageFree = "storage_free"
    case gdprConsentStatus = "gdpr_consent_status"
    case hamonVersion = "hamon_version"
    case timeToPaywall = "time_to_paywall"
    case actionsBeforePaywall = "actions_before_paywall"
    case intersShownBeforePaywall = "inters_shown_before_paywall"
    case aoaShownBeforePaywall = "aoa_shown_before_paywall"
    case paywallConversionTime = "paywall_conversion_time"
    case clickToPayTime = "click_to_pay_time"
    case sessionLengthFirst = "session_length_first"
    case tapsCountFirst30s = "taps_count_first_30s"
    case idfv
    case idfa
    case odmInfo = "odm_info"
    case reportedIpv4 = "reported_ipv4"
    case reportedIpv6 = "reported_ipv6"
    case screenScale = "screen_scale"
    case preferredLanguages = "preferred_languages"
    case deviceTimezone = "device_timezone"
    case nativeScreenResolution = "native_screen_resolution"
  }
  
  // Кастомный энкодер, чтобы null явно отправлялся для всех Optional
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(libId, forKey: .libId)
    try container.encode(package, forKey: .package)
    try container.encode(appFirstOpenTimestamp, forKey: .appFirstOpenTimestamp)
    try container.encode(appLastUpdateTimestamp, forKey: .appLastUpdateTimestamp)
    try container.encode(appDeleteTimestamp, forKey: .appDeleteTimestamp)
    try container.encode(firebaseToken, forKey: .firebaseToken)
    try container.encode(firebaseMessagingId, forKey: .firebaseMessagingId)
    try container.encode(geo, forKey: .geo)
    try container.encode(osVersion, forKey: .osVersion)
    try container.encode(device, forKey: .device)
    try container.encode(deviceModel, forKey: .deviceModel)
    try container.encode(appVersion, forKey: .appVersion)
    try container.encode(referrer, forKey: .referrer)
    try container.encode(tenjinAnalyticsInstallationId, forKey: .tenjinAnalyticsInstallationId)
    try container.encode(isLimitedAdTracking, forKey: .isLimitedAdTracking)
    try container.encode(advertisingId, forKey: .advertisingId)
    try container.encode(osVersionInt, forKey: .osVersionInt)
    try container.encode(appVersionCode, forKey: .appVersionCode)
    try container.encode(buildId, forKey: .buildId)
    try container.encode(locale, forKey: .locale)
    try container.encode(hints, forKey: .hints)
    try container.encode(affiseID, forKey: .affiseID)
    try container.encode(promoCode, forKey: .promoCode)
    try container.encode(webCustomerID, forKey: .webCustomerID)
    try container.encode(connectionType, forKey: .connectionType)
    try container.encode(screenResolution, forKey: .screenResolution)
    try container.encode(ramTotalBytes, forKey: .ramTotalBytes)
    try container.encode(manufacturer, forKey: .manufacturer)
    try container.encode(brand, forKey: .brand)
    try container.encode(storageTotal, forKey: .storageTotal)
    try container.encode(storageFree, forKey: .storageFree)
    try container.encode(gdprConsentStatus, forKey: .gdprConsentStatus)
    try container.encode(hamonVersion, forKey: .hamonVersion)
    try container.encode(timeToPaywall, forKey: .timeToPaywall)
    try container.encode(actionsBeforePaywall, forKey: .actionsBeforePaywall)
    try container.encode(intersShownBeforePaywall, forKey: .intersShownBeforePaywall)
    try container.encode(aoaShownBeforePaywall, forKey: .aoaShownBeforePaywall)
    try container.encode(paywallConversionTime, forKey: .paywallConversionTime)
    try container.encode(clickToPayTime, forKey: .clickToPayTime)
    try container.encode(sessionLengthFirst, forKey: .sessionLengthFirst)
    try container.encode(tapsCountFirst30s, forKey: .tapsCountFirst30s)
    try container.encode(idfv, forKey: .idfv)
    try container.encode(reportedIpv4, forKey: .reportedIpv4)
    try container.encode(reportedIpv6, forKey: .reportedIpv6)
    try container.encode(screenScale, forKey: .screenScale)
    try container.encode(preferredLanguages, forKey: .preferredLanguages)
    try container.encode(deviceTimezone, forKey: .deviceTimezone)
    try container.encode(nativeScreenResolution, forKey: .nativeScreenResolution)
    // The two exceptions to the explicit-null rule: the spec asks for these keys to be
    // absent, not null, when there is no value.
    try container.encodeIfPresent(idfa, forKey: .idfa)
    try container.encodeIfPresent(odmInfo, forKey: .odmInfo)
  }
}

public struct HUserHints: Codable {
  public let firstAppInstanceUpdate: Bool?
  public let oldData: [String: AnyCodable]?
  public let deviceTimestampMillis: Int?
  
  enum CodingKeys: String, CodingKey {
    case firstAppInstanceUpdate = "first_app_instance_update"
    case oldData = "old_data"
    case deviceTimestampMillis = "device_timestamp_millis"
  }
  
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(firstAppInstanceUpdate, forKey: .firstAppInstanceUpdate)
    try container.encode(oldData, forKey: .oldData)
    try container.encode(deviceTimestampMillis, forKey: .deviceTimestampMillis)
  }
}

// MARK: - Event Models

public struct HAnalyticsEvent: Codable {
  public let uuid: String
  public let timestamp: Int
  public let name: String
  public let parameters: [String: AnyCodable]
  
  public init(name: String, parameters: [String: Any] = [:]) {
    self.uuid = UUID().uuidString
    self.timestamp = Int(Date().timeIntervalSince1970 * 1000)
    self.name = name
    self.parameters = parameters.mapValues { AnyCodable($0) }
  }
}

public struct EventsBatch: Codable {
  public let events: [HAnalyticsEvent]
}

/// Item of `POST /users/<id>/ad_requests`: an ad load attempt with its uuid and time (Unix ms).
/// Keys go snake_case through the encoder.
struct HAdRequestItem: Encodable {
  let uuid: String
  let timestamp: Int
  let package: String
  let platform: String
  let appVersion: String?
  let hamonVersion: String
  let mediation: String
  let result: String
  let format: String?
  let adUnitId: String?
  let adUnitName: String?
  let errorCode: Int?
  let errorMessage: String?
  let winnerNetwork: String?
  let latencyMs: Int?
}

struct HAdRequestsBatch: Encodable {
  let adRequests: [HAdRequestItem]
}

// MARK: - Network Models

public struct EncryptedPayload: Codable {
  public let payload: String
}

public struct APIResponse: Codable {
  public let status: String
}

public struct ValidationError: Codable {
  public let loc: [String]
  public let msg: String
  public let type: String
}

public struct ErrorResponse: Codable {
  public let detail: [ValidationError]
}

// MARK: - AnyCodable

public struct AnyCodable: Codable {
  public let value: Any
  
  public init(_ value: Any) {
    self.value = value
  }
  
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    
    if let intValue = try? container.decode(Int.self) {
      value = intValue
    } else if let doubleValue = try? container.decode(Double.self) {
      value = doubleValue
    } else if let boolValue = try? container.decode(Bool.self) {
      value = boolValue
    } else if let stringValue = try? container.decode(String.self) {
      value = stringValue
    } else if let arrayValue = try? container.decode([AnyCodable].self) {
      value = arrayValue.map { $0.value }
    } else if let dictValue = try? container.decode([String: AnyCodable].self) {
      value = dictValue.mapValues { $0.value }
    } else {
      value = NSNull()
    }
  }
  
  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    
    switch value {
    case let intValue as Int:
      try container.encode(intValue)
    case let doubleValue as Double:
      try container.encode(doubleValue)
    case let boolValue as Bool:
      try container.encode(boolValue)
    case let stringValue as String:
      try container.encode(stringValue)
    case let arrayValue as [Any]:
      try container.encode(arrayValue.map { AnyCodable($0) })
    case let dictValue as [String: Any]:
      try container.encode(dictValue.mapValues { AnyCodable($0) })
    default:
      try container.encodeNil()
    }
  }
}
