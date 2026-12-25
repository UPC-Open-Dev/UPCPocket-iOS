import XCTest

final class AppLaunchTests: XCTestCase {
    @MainActor
    func testMeasureLaunchUntilResponsive() {
        let app = XCUIApplication()
        app.launchArguments.append("-upcpocket.skipAutoGuide")
        let options = XCTMeasureOptions()
        options.iterationCount = 3

        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
        }
    }
}
