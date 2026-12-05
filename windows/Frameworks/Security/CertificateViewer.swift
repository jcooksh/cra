import CraCertificateViewer
import Foundation

public func presentWebsiteCertificate(_ certificates: [Data], host: String, owner: UnsafeMutableRawPointer) {
    guard !certificates.isEmpty, !host.utf16.contains(0) else { return }
    var lengths: [UInt32] = []
    var chain = Data()
    for certificate in certificates {
        guard !certificate.isEmpty, let length = UInt32(exactly: certificate.count) else { return }
        lengths.append(length)
        chain.append(certificate)
    }
    let title = host.isEmpty ? "Website Certificate" : "Certificate for \(host)"
    _ = title.withCString(encodedAs: UTF16.self) { title in
        chain.withUnsafeBytes { der in
            CraShowCertificateChain(owner, title, der.bindMemory(to: UInt8.self).baseAddress,
                                    der.count, lengths, lengths.count)
        }
    }
}
