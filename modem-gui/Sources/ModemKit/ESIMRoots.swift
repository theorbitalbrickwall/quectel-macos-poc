// SPDX-License-Identifier: CC0-1.0
// The eSIM root certificates (GSMA Certificate Issuers) for SGP.22. An SM-DP+
// may use a TLS certificate under one of them instead of a public CA
// (SGP.22 V3.0, 2.6.6), and macOS does not know them. Copied from the
// certificate list of the osmocom eUICC and eSIM Developer Manual,
// https://euicc-manual.osmocom.org/docs/pki/ci/ .
import Foundation
import Security

public enum ESIMRoots {
    /// Name, SHA-256 fingerprint and the certificate (DER in base64).
    static let all: [(name: String, sha256: String, der: String)] = [
        ("GSM Association - RSP2 Root CI1",
         "5e3e91fd454327c3af5d32a7a73bbc59fe43aa7d85fd32d5db44423f80a56bb3",
         "MIICSTCCAe+gAwIBAgIQbmhWeneg7nyF7hg5Y9+qejAKBggqhkjOPQQDAjBEMRgwFgYDVQQKEw9HU00gQXNzb2Np" +
         "YXRpb24xKDAmBgNVBAMTH0dTTSBBc3NvY2lhdGlvbiAtIFJTUDIgUm9vdCBDSTEwIBcNMTcwMjIyMDAwMDAwWhgP" +
         "MjA1MjAyMjEyMzU5NTlaMEQxGDAWBgNVBAoTD0dTTSBBc3NvY2lhdGlvbjEoMCYGA1UEAxMfR1NNIEFzc29jaWF0" +
         "aW9uIC0gUlNQMiBSb290IENJMTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABJ1qutL0HCMX52GJ6/jeibsAqZfU" +
         "LWj/X10p/Min6seZN+hf5llovbCNuB2nunLz+O8UD0SUCBUVo8e6n9X1TuajgcAwgb0wDgYDVR0PAQH/BAQDAgEG" +
         "MA8GA1UdEwEB/wQFMAMBAf8wEwYDVR0RBAwwCogIKwYBBAGC6WAwFwYDVR0gAQH/BA0wCzAJBgdngRIBAgEAME0G" +
         "A1UdHwRGMEQwQqBAoD6GPGh0dHA6Ly9nc21hLWNybC5zeW1hdXRoLmNvbS9vZmZsaW5lY2EvZ3NtYS1yc3AyLXJv" +
         "b3QtY2kxLmNybDAdBgNVHQ4EFgQUgTcPUSXQsdQI1MOyMubSXnlb6/swCgYIKoZIzj0EAwIDSAAwRQIgIJdYsOMF" +
         "WziPK7l8nh5mu0qiRiVf25oa9ullG/OIASwCIQDqCmDrYf+GziHXBOiwJwnBaeBOaFsiLzIEOaUuZwdNUw=="),
        ("OISTE GSMA CI G1",
         "9c9fa2e94602c260137122d9704d79993a6ef6d067ce0999ec2f4c109dd7a1a2",
         "MIIB9zCCAZ2gAwIBAgIUSpBSCCDYPOEG/IFHUCKpZ2pIAQMwCgYIKoZIzj0EAwIwQzELMAkGA1UEBhMCQ0gxGTAX" +
         "BgNVBAoMEE9JU1RFIEZvdW5kYXRpb24xGTAXBgNVBAMMEE9JU1RFIEdTTUEgQ0kgRzEwIBcNMjQwMTE2MjMxNzM5" +
         "WhgPMjA1OTAxMDcyMzE3MzhaMEMxCzAJBgNVBAYTAkNIMRkwFwYDVQQKDBBPSVNURSBGb3VuZGF0aW9uMRkwFwYD" +
         "VQQDDBBPSVNURSBHU01BIENJIEcxMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEvZ3s3PFC4NgrCcCMmHJ6DJ66" +
         "uzAHuLcvjJnOn+TtBNThS7YHLDyHCa2v7D+zTP+XTtgqgcLoB56Gha9EQQQ4xKNtMGswDwYDVR0TAQH/BAUwAwEB" +
         "/zAQBgNVHREECTAHiAVghXQFDjAXBgNVHSABAf8EDTALMAkGB2eBEgECAQAwHQYDVR0OBBYEFEwnlnrSDBSzkelg" +
         "HkHmBK1XwCIvMA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQDAgNIADBFAiBVcywTj017jKpAQ+gwy4MqK2hQvzve" +
         "6lkvQkgSP6ykHwIhAI0KFwCDjnPbmcJsG41hUrWNlf+IcrMvFuYii0DasBNi"),
    ]

    public static let certificates: [SecCertificate] = all.compactMap { entry in
        Data(base64Encoded: entry.der).flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }
    }
}
