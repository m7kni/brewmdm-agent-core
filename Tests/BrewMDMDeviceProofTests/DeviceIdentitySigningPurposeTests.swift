import BrewMDMDeviceProof
import Testing

@Test("signing purposes are a closed protocol vocabulary")
func signingPurposesAreClosedProtocolVocabulary() {
    #expect(
        DeviceIdentitySigningPurpose.deviceAuthenticationV2.rawValue
            == "device-authentication-v2"
    )
    #expect(
        DeviceIdentitySigningPurpose.deviceLifecycleV1.rawValue
            == "device-lifecycle-v1"
    )
    #expect(
        DeviceIdentitySigningPurpose.deviceEnrollmentCommitmentV1.rawValue
            == "device-enrollment-commitment-v1"
    )
    #expect(
        DeviceIdentitySigningPurpose.endpointLogBatchV1.rawValue
            == "endpoint-log-batch-v1"
    )
    #expect(
        DeviceIdentitySigningPurpose.versionLockApplicationReceiptV1.rawValue
            == "version-lock-application-receipt-v1"
    )
    #expect(DeviceIdentitySigningPurpose(rawValue: "arbitrary") == nil)
}
