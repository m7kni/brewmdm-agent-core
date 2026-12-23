import BrewMDMProtocol
import Foundation

/// The platform and key custody a device declares when it enrols. A client without one is a Mac
/// and uses the records that have no custody member. A client never changes between the two.
public enum EnrollmentDeclaredCustody: Equatable, Sendable {
    /// A Linux device whose key is a file that only the root signer reads.
    case linuxRootSigner

    /// What this device expects its own binding record to name. The protocol accepts only a
    /// canonical origin here, so one it would refuse fails before anything is sent.
    public func bindingContext(origin: EnrollmentOrigin) throws -> DeviceEnrollmentBindingContextV5 {
        let text = origin.url.absoluteString
        guard EffectivePolicyProtocolV2.isCanonicalHTTPSOrigin(text) else {
            throw EnrollmentTransportError.invalidInput
        }
        switch self {
        case .linuxRootSigner:
            return DeviceEnrollmentBindingContextV5(
                origin: text, platform: "linux", deviceIdentityCustody: "root-key-file-root-signer/v1")
        }
    }
}
