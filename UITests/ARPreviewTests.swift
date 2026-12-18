import XCTest

nonisolated final class ARPreviewTests: XCTestCase {
    @MainActor func testDoneReturnsToModelAndAllowsReopening() {
        let app = XCUIApplication()
        app.launchArguments = ["-open", "Lumen", "-testARPreview"]
        app.launch()
        let open = app.buttons["View in AR"]
        let done = app.buttons["closeARPreview"]
        for _ in 0..<2 {
            XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 10))
            open.tap()
            XCTAssertTrue(done.wait(for: \.isHittable, toEqual: true, timeout: 10))
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }
}
