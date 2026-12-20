// MIT License
// Copyright (c) 2021-2026 LinearMouse

@testable import LinearMouse
import XCTest

final class PermissionNamingTests: XCTestCase {
    func testEarlierSystemsUseAccessibilityWithoutFootnoteOrMarker() {
        for version in [10, 11, 12, 13, 14, 15, 26] {
            let naming = AccessibilityPermission.Naming(macOSMajorVersion: version, macOSMinorVersion: 5)
            XCTAssertEqual(naming.settingsPaneKey, "Accessibility")
            XCTAssertNil(naming.formerNameKey)
            XCTAssertFalse(naming.usesAppPicker)
        }
    }

    func testEarlyMacOS27RetainsDragGuideAndFormerSystemName() {
        for minor in 0 ... 2 {
            let naming = AccessibilityPermission.Naming(macOSMajorVersion: 27, macOSMinorVersion: minor)
            XCTAssertEqual(naming.settingsPaneKey, "Device Control and Data Access")
            XCTAssertEqual(naming.formerNameKey, "Accessibility")
            XCTAssertFalse(naming.usesAppPicker)
        }
    }

    func testMacOS27Point3AndLaterUseAppPickerWithoutAccessibilityFootnote() {
        for (major, minor) in [(27, 3), (27, 4), (27, 10), (28, 0)] {
            let naming = AccessibilityPermission.Naming(macOSMajorVersion: major, macOSMinorVersion: minor)
            XCTAssertEqual(naming.settingsPaneKey, "System & App Protection Override")
            XCTAssertNil(naming.formerNameKey)
            XCTAssertTrue(naming.usesAppPicker)
        }
    }
}
