import XCTest
@testable import GhostLane

/// Real banner only for a confirmed production App Store install in a release build; test banner everywhere else.
final class AdUnitSelectorTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "AdUnitSelectorTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testIDs() {
        XCTAssertEqual(AdUnitSelector.testBannerID, "ca-app-pub-3940256099942544/2435281174")
        XCTAssertEqual(AdUnitSelector.productionBannerID, "ca-app-pub-7377182278016021/2226188484")
        XCTAssertTrue(AdUnitSelector.cacheKey.hasPrefix("ghostlane."))
    }

    /// The full environment x build matrix.
    func testMatrix() {
        for env in AdEnvironment.allCases {
            XCTAssertEqual(AdUnitSelector.bannerID(for: env, isDebug: true), AdUnitSelector.testBannerID,
                           "DEBUG \(env) must use the test banner")
            let expected = env == .production ? AdUnitSelector.productionBannerID : AdUnitSelector.testBannerID
            XCTAssertEqual(AdUnitSelector.bannerID(for: env, isDebug: false), expected, "release \(env)")
        }
    }

    func testTestFlightXcodeUnknownAndErrorUseTheTestBanner() {
        for env: AdEnvironment in [.sandbox, .xcode, .unknown, .error] {
            XCTAssertEqual(AdUnitSelector.bannerID(for: env, isDebug: false), AdUnitSelector.testBannerID, "\(env)")
        }
    }

    func testOnlyOnePathReachesTheRealBanner() {
        var real: [String] = []
        for env in AdEnvironment.allCases {
            for debug in [true, false] where AdUnitSelector.bannerID(for: env, isDebug: debug) == AdUnitSelector.productionBannerID {
                real.append("\(env)/\(debug)")
            }
        }
        XCTAssertEqual(real, ["production/false"])
    }

    func testLaunchWithoutCacheWaitsInReleaseButNotInDebug() {
        XCTAssertNil(AdUnitSelector.launchBannerID(cached: nil, isDebug: false))
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: nil, isDebug: true), AdUnitSelector.testBannerID)
    }

    func testLaunchWithCacheUsesItImmediately() {
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: .production, isDebug: false), AdUnitSelector.productionBannerID)
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: .production, isDebug: true), AdUnitSelector.testBannerID)
        for env: AdEnvironment in [.sandbox, .xcode, .unknown, .error] {
            XCTAssertEqual(AdUnitSelector.launchBannerID(cached: env, isDebug: false), AdUnitSelector.testBannerID, "\(env)")
        }
    }

    func testCacheRoundTripAndOverwrite() {
        XCTAssertNil(AdUnitSelector.cachedEnvironment(defaults))
        for env in AdEnvironment.allCases {
            AdUnitSelector.storeEnvironment(env, in: defaults)
            XCTAssertEqual(AdUnitSelector.cachedEnvironment(defaults), env)
        }
        // TestFlight -> App Store: the next launch's resolution overwrites the cache and flips to real ads.
        AdUnitSelector.storeEnvironment(.sandbox, in: defaults)
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: AdUnitSelector.cachedEnvironment(defaults), isDebug: false),
                       AdUnitSelector.testBannerID)
        AdUnitSelector.storeEnvironment(.production, in: defaults)
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: AdUnitSelector.cachedEnvironment(defaults), isDebug: false),
                       AdUnitSelector.productionBannerID)
    }

    func testGarbageCacheCountsAsNoCache() {
        defaults.set("Production", forKey: AdUnitSelector.cacheKey)   // not our raw value
        XCTAssertNil(AdUnitSelector.cachedEnvironment(defaults))
        XCTAssertNil(AdUnitSelector.launchBannerID(cached: AdUnitSelector.cachedEnvironment(defaults), isDebug: false))
        defaults.set(42, forKey: AdUnitSelector.cacheKey)
        XCTAssertNil(AdUnitSelector.cachedEnvironment(defaults))
    }

    /// A failed or unverified AppTransaction check is stored as .error and means test ads, even after production.
    func testErrorMeansTestEvenIfPreviouslyProduction() {
        AdUnitSelector.storeEnvironment(.production, in: defaults)
        AdUnitSelector.storeEnvironment(.error, in: defaults)
        XCTAssertEqual(AdUnitSelector.cachedEnvironment(defaults), .error)
        XCTAssertEqual(AdUnitSelector.bannerID(for: .error, isDebug: false), AdUnitSelector.testBannerID)
        XCTAssertEqual(AdUnitSelector.launchBannerID(cached: .error, isDebug: false), AdUnitSelector.testBannerID)
    }
}
