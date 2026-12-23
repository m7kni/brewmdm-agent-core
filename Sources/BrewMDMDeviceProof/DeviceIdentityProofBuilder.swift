import BrewMDMProtocol
import Foundation

public struct DeviceIdentityProof: Equatable, Sendable {
    public let publicKey: String
    public let signature: String
}

public struct DeviceIdentityProofBuilder: Sendable {
    private let signingKey: any DeviceIdentitySigningKey

    public init(signingKey: any DeviceIdentitySigningKey) {
        self.signingKey = signingKey
    }

    public func makeProof(
        envelope: DeviceAuthenticationSignedEnvelopeV2
    ) async throws -> DeviceIdentityProof {
        let signedBytes: Data
        do {
            signedBytes = try DeviceAuthenticationProtocolV2.buildSignedBytes(envelope)
        } catch {
            throw DeviceIdentityError.invalidProof
        }

        let publicKey: String
        do {
            let bytes = try await signingKey.publicKeyX963()
            publicKey = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(bytes)
            _ = try DeviceAuthenticationProtocolV2.validateP256PublicKey(publicKey)
        } catch {
            throw DeviceIdentityError.publicKeyUnavailable
        }

        let rawSignature: Data
        do {
            rawSignature = try await signingKey.sign(
                signedBytes,
                purpose: .deviceAuthenticationV2
            )
        } catch {
            throw DeviceIdentityError.signingFailed
        }
        let signature: String
        do {
            signature = try DeviceAuthenticationProtocolV2.normalizeP1363Signature(
                DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(rawSignature)
            )
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
        do {
            guard
                try DeviceAuthenticationProtocolV2.verifySignature(
                    publicKey: publicKey,
                    signature: signature,
                    envelope: envelope
                )
            else {
                throw DeviceIdentityError.invalidSignature
            }
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
        return DeviceIdentityProof(publicKey: publicKey, signature: signature)
    }

    public func makeProof(
        envelope: DeviceLifecycleSignedEnvelopeV1
    ) async throws -> DeviceIdentityProof {
        let signedBytes: Data
        do {
            signedBytes = try DeviceLifecycleProtocolV1.buildSignedBytes(envelope)
        } catch {
            throw DeviceIdentityError.invalidProof
        }

        let publicKey: String
        do {
            let bytes = try await signingKey.publicKeyX963()
            publicKey = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(bytes)
            _ = try DeviceAuthenticationProtocolV2.validateP256PublicKey(publicKey)
        } catch {
            throw DeviceIdentityError.publicKeyUnavailable
        }

        let rawSignature: Data
        do {
            rawSignature = try await signingKey.sign(
                signedBytes,
                purpose: .deviceLifecycleV1
            )
        } catch {
            throw DeviceIdentityError.signingFailed
        }
        let signature: String
        do {
            signature = try DeviceAuthenticationProtocolV2.normalizeP1363Signature(
                DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(rawSignature)
            )
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
        do {
            guard
                try DeviceLifecycleProtocolV1.verifySignature(
                    publicKey: publicKey,
                    signature: signature,
                    envelope: envelope
                )
            else {
                throw DeviceIdentityError.invalidSignature
            }
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
        return DeviceIdentityProof(publicKey: publicKey, signature: signature)
    }

    public func makeProof(
        envelope: DeviceEnrollmentCommitmentSignedEnvelopeV1
    ) async throws -> DeviceIdentityProof {
        let signedBytes: Data
        do {
            signedBytes = try DeviceEnrollmentCommitmentProtocolV1.buildSignedBytes(envelope)
        } catch {
            throw DeviceIdentityError.invalidProof
        }

        let publicKey: String
        do {
            let bytes = try await signingKey.publicKeyX963()
            publicKey = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(bytes)
            _ = try DeviceAuthenticationProtocolV2.validateP256PublicKey(publicKey)
        } catch {
            throw DeviceIdentityError.publicKeyUnavailable
        }

        let rawSignature: Data
        do {
            rawSignature = try await signingKey.sign(
                signedBytes,
                purpose: .deviceEnrollmentCommitmentV1
            )
        } catch {
            throw DeviceIdentityError.signingFailed
        }
        let signature: String
        do {
            signature = try DeviceAuthenticationProtocolV2.normalizeP1363Signature(
                DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(rawSignature)
            )
            guard
                try DeviceEnrollmentCommitmentProtocolV1.verifySignature(
                    publicKey: publicKey,
                    signature: signature,
                    envelope: envelope
                )
            else {
                throw DeviceIdentityError.invalidSignature
            }
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
        return DeviceIdentityProof(publicKey: publicKey, signature: signature)
    }

    public func makeProof(
        envelope: DeviceEnrollmentCommitmentSignedEnvelopeV2
    ) async throws -> DeviceIdentityProof {
        let signedBytes: Data
        do {
            signedBytes = try DeviceEnrollmentCommitmentProtocolV2.buildSignedBytes(envelope)
        } catch {
            throw DeviceIdentityError.invalidProof
        }
        let proof = try await unverifiedProof(signedBytes, purpose: .deviceEnrollmentCommitmentV2)
        let isValid = try? DeviceEnrollmentCommitmentProtocolV2.verifySignature(
            publicKey: proof.publicKey, signature: proof.signature, envelope: envelope)
        guard isValid == true else { throw DeviceIdentityError.invalidSignature }
        return proof
    }

    /// Signs a local binding and returns the record to store. Make the record durable before
    /// reporting enrolment complete. After a restart, read it with
    /// `DeviceEnrollmentBindingProtocolV5.openRecord` and the key's own public key.
    public func makeBindingRecord(_ binding: DeviceEnrollmentBindingV5) async throws -> Data {
        let signedBytes: Data
        do {
            signedBytes = try DeviceEnrollmentBindingProtocolV5.buildSignedBytes(binding)
        } catch {
            throw DeviceIdentityError.invalidProof
        }
        let proof = try await unverifiedProof(signedBytes, purpose: .deviceEnrollmentBindingV5)
        do {
            // Refuses a signature that does not verify and a key the binding does not name.
            return try DeviceEnrollmentBindingProtocolV5.encodeRecord(
                binding, publicKey: proof.publicKey, signature: proof.signature)
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
    }

    /// The caller must verify the signature before using the proof.
    private func unverifiedProof(
        _ signedBytes: Data, purpose: DeviceIdentitySigningPurpose
    ) async throws -> DeviceIdentityProof {
        let publicKey: String
        do {
            publicKey = DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(try await signingKey.publicKeyX963())
            _ = try DeviceAuthenticationProtocolV2.validateP256PublicKey(publicKey)
        } catch {
            throw DeviceIdentityError.publicKeyUnavailable
        }
        let rawSignature: Data
        do {
            rawSignature = try await signingKey.sign(signedBytes, purpose: purpose)
        } catch {
            throw DeviceIdentityError.signingFailed
        }
        do {
            let signature = try DeviceAuthenticationProtocolV2.normalizeP1363Signature(
                DeviceAuthenticationProtocolV2.encodeCanonicalBase64URL(rawSignature))
            return DeviceIdentityProof(publicKey: publicKey, signature: signature)
        } catch {
            throw DeviceIdentityError.invalidSignature
        }
    }
}
