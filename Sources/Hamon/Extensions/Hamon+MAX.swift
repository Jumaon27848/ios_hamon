import Foundation

/// Ad load attempts of AppLovin MAX, see ``Hamon/logAdRequest(mediation:loaded:format:adUnitId:adUnitName:errorCode:errorMessage:winnerNetwork:latencyMs:)``.
///
/// The package does not depend on AppLovinSDK, so these take the MAX objects as `NSObject`
/// (`MAAd`, `MAError`, `MAAdFormat` are Objective-C classes) and read their properties by name.
/// A property a MAX version does not have is left empty, never a crash.
extension Hamon {

  /// Call from `didLoad(_ ad: MAAd)` of every MAX delegate (banners and MRECs call it on every refresh too).
  /// - Parameters:
  ///   - ad: The `MAAd` of the callback.
  ///   - adUnitName: Name of the ad unit, if the app knows it.
  public func maxAdLoaded(_ ad: NSObject, adUnitName: String? = nil) {
    let adUnitId = Hamon.maxString(ad, "adUnitIdentifier")
    let format = (Hamon.maxValue(ad, "format") as? NSObject).flatMap(Hamon.maxFormatName)
    if let adUnitId = adUnitId, let format = format {
      Hamon.maxUnitFormats.set(format, for: adUnitId)
    }
    logAdRequest(
      mediation: "max",
      loaded: true,
      format: format,
      adUnitId: adUnitId,
      adUnitName: adUnitName,
      winnerNetwork: Hamon.maxString(ad, "networkName"),
      latencyMs: Hamon.maxLatencyMs(ad)
    )
  }

  /// Call from `didFailToLoadAd(forAdUnitIdentifier:withError:)` of every MAX delegate.
  /// - Parameters:
  ///   - adUnitIdentifier: Ad unit id of the callback.
  ///   - error: The `MAError` of the callback.
  ///   - format: `MAAdFormat` of the unit (e.g. `MAAdFormat.interstitial`). Optional: without it the
  ///     format of the unit's last successful load in this process is used, if there was one.
  ///   - adUnitName: Name of the ad unit, if the app knows it.
  public func maxAdLoadFailed(
    adUnitIdentifier: String,
    error: NSObject,
    format: NSObject? = nil,
    adUnitName: String? = nil
  ) {
    let formatName = format.flatMap(Hamon.maxFormatName) ?? Hamon.maxUnitFormats.get(adUnitIdentifier)
    if format != nil, let formatName = formatName {
      Hamon.maxUnitFormats.set(formatName, for: adUnitIdentifier)
    }
    logAdRequest(
      mediation: "max",
      loaded: false,
      format: formatName,
      adUnitId: adUnitIdentifier,
      adUnitName: adUnitName,
      errorCode: (Hamon.maxValue(error, "code") as? NSNumber)?.intValue,
      errorMessage: Hamon.maxString(error, "message"),
      latencyMs: Hamon.maxLatencyMs(error)
    )
  }

  // MARK: - Private

  private static let maxUnitFormats = HUnitFormats()

  private static func maxValue(_ object: NSObject, _ key: String) -> Any? {
    guard object.responds(to: NSSelectorFromString(key)) else { return nil }
    return object.value(forKey: key)
  }

  private static func maxString(_ object: NSObject, _ key: String) -> String? {
    maxValue(object, key) as? String
  }

  /// `requestLatency` is a TimeInterval in seconds.
  private static func maxLatencyMs(_ object: NSObject) -> Int? {
    (maxValue(object, "requestLatency") as? NSNumber).map { Int(($0.doubleValue * 1000).rounded()) }
  }

  /// Format names of the table `general_ad_requests_raw`, from `MAAdFormat.label`.
  private static func maxFormatName(_ format: NSObject) -> String? {
    guard let label = maxString(format, "label")?.uppercased() else { return nil }
    switch label {
    case "APPOPEN", "APP_OPEN": return "appopen"
    case "INTER", "INTERSTITIAL": return "inter"
    // Leader is the tablet banner
    case "BANNER", "LEADER": return "banner"
    case "MREC": return "mrec"
    case "REWARDED": return "rewarded"
    case "NATIVE": return "native"
    default: return label.lowercased()
    }
  }
}

/// Format of each ad unit from the loads seen so far: a failed load has no `MAAd`.
private final class HUnitFormats {
  private let lock = NSLock()
  private var formats: [String: String] = [:]

  func get(_ adUnitId: String) -> String? {
    lock.lock()
    defer { lock.unlock() }
    return formats[adUnitId]
  }

  func set(_ format: String, for adUnitId: String) {
    lock.lock()
    defer { lock.unlock() }
    formats[adUnitId] = format
  }
}
