import Security
import XCTest
import WhatchaCore
@testable import Whatcha

final class ReleaseTests: XCTestCase {
    func testLockedKeychainDoesNotCreateAReplacementIdentity() {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, _ in errSecInteractionNotAllowed },
            write: { _ in XCTFail("Unexpected write"); return errSecSuccess })) {
            XCTAssertEqual($0 as? IdentityStorageError, .read(errSecInteractionNotAllowed))
        }
    }

    func testInvalidSeedDoesNotOverwriteExistingItem() {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, result in
            result.pointee = Data([1]) as CFData
            return errSecSuccess
        }, write: { _ in XCTFail("Unexpected write"); return errSecSuccess })) {
            XCTAssertEqual($0 as? IdentityStorageError, .invalidSeed)
        }
    }

    func testWriteFailureAndRetryWithExistingIdentity() throws {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, _ in errSecItemNotFound },
            write: { _ in errSecDuplicateItem })) {
            XCTAssertEqual($0 as? IdentityStorageError, .write(errSecDuplicateItem))
        }
        let saved = Identity()
        let restored = try Identity.loadFromKeychain(read: { _, result in
            result.pointee = saved.seed as CFData
            return errSecSuccess
        }, write: { _ in XCTFail("Unexpected write"); return errSecSuccess })
        XCTAssertEqual(restored.address, saved.address)
    }

    func testEnglishResourcesAreBundled() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(english.localizedString(forKey: "隐私政策", value: nil, table: nil), "Privacy policy")
        XCTAssertEqual(english.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist"), "Whatcha")
        for key in ["NSMicrophoneUsageDescription", "NSPhotoLibraryUsageDescription"] {
            XCTAssertNotEqual(english.localizedString(forKey: key, value: nil, table: "InfoPlist"), key)
        }
    }

    func testFamilyDataIsDeclaredForAppFunctionalityOnly() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let raw = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let types = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertEqual(Set(types.compactMap { $0["NSPrivacyCollectedDataType"] as? String }),
                       Set(["EmailsOrTextMessages", "PhotosorVideos", "AudioData", "DeviceID"].map {
                           "NSPrivacyCollectedDataType" + $0
                       }))
        for type in types {
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeLinked"] as? Bool, true)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypePurposes"] as? [String],
                           ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
        }
    }
}

extension ReleaseTests {
    func testPendingInviteDoesNotDuplicateOrReplacePairedPhones() {
        let rows = FamilyMember.rows([
            .init(id: "old", label: "Mom", paired: false),
            .init(id: "phone", label: "Mom", paired: true),
            .init(id: "tablet", label: "Mom", paired: true),
            .init(id: "latest", label: "Mom", paired: false)
        ])
        XCTAssertEqual(rows.map(\.id), ["phone", "tablet"])
        XCTAssertEqual(rows.compactMap { $0.pending?.id }, ["latest"])
    }
}
