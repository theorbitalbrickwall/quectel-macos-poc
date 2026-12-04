// SPDX-License-Identifier: CC0-1.0
// Pending notifications of the eSIM (GSMA SGP.22 V3.0, 3.5). The eSIM stores
// one when a profile is installed, enabled, disabled or deleted, and the LPA
// has to send each to the profile's SM-DP+ and then remove it. The modem's
// `AT+QESIM` does that only at the end of a download, so after a switch it
// is done here: ES10b commands to the ISD-R over a logical channel
// (`AT+CCHO`, `AT+CGLA`, `AT+CCHC`) and ES9+ HandleNotification over HTTPS.
import Foundation
import Security

/// A BER-TLV data object.
struct TLV: Equatable {
    var tag: UInt32
    var value: [UInt8]

    /// The objects in `bytes`, nil unless they fill it exactly. Tags up to
    /// four bytes, definite lengths only.
    static func parse(_ bytes: [UInt8]) -> [TLV]? {
        var objects: [TLV] = []
        var index = 0
        while index < bytes.count {
            var tag = UInt32(bytes[index])
            index += 1
            if tag & 0x1F == 0x1F {
                var more = true
                var count = 1
                while more {
                    guard index < bytes.count, count < 4 else { return nil }
                    tag = tag << 8 | UInt32(bytes[index])
                    more = bytes[index] & 0x80 != 0
                    index += 1
                    count += 1
                }
            }
            guard index < bytes.count else { return nil }
            var length = Int(bytes[index])
            index += 1
            if length == 0x80 || length > 0x84 { return nil }
            if length > 0x80 {
                let count = length - 0x80
                guard index + count <= bytes.count else { return nil }
                length = bytes[index..<index + count].reduce(0) { $0 << 8 | Int($1) }
                index += count
            }
            guard length <= bytes.count - index else { return nil }
            objects.append(TLV(tag: tag, value: Array(bytes[index..<index + length])))
            index += length
        }
        return objects
    }

    var children: [TLV]? { TLV.parse(value) }

    var encoded: [UInt8] {
        var bytes: [UInt8] = []
        for shift in stride(from: 24, through: 0, by: -8) where tag >> UInt32(shift) != 0 || shift == 0 {
            bytes.append(UInt8(truncatingIfNeeded: tag >> UInt32(shift)))
        }
        switch value.count {
        case 0..<0x80: bytes.append(UInt8(value.count))
        case 0x80..<0x100: bytes += [0x81, UInt8(value.count)]
        default: bytes += [0x82, UInt8(value.count >> 8 & 0xFF), UInt8(value.count & 0xFF)]
        }
        return bytes + value
    }

    /// An INTEGER that is not negative and fits in an Int.
    var unsigned: Int? {
        guard let first = value.first, first & 0x80 == 0, value.count <= 8 else { return nil }
        return value.reduce(0) { $0 << 8 | Int($1) }
    }

    /// `number` as the shortest INTEGER.
    static func integer(tag: UInt32, _ number: Int) -> TLV {
        var bytes: [UInt8] = []
        var rest = max(0, number)
        repeat {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        } while rest > 0
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return TLV(tag: tag, value: bytes)
    }
}

/// One pending notification: its metadata (SGP.22 5.7.9) and, when it was
/// asked for, the signed data object that goes to the server (5.7.10).
public struct ESIMNotification: Equatable {
    public var sequenceNumber: Int
    /// "install", "enable", "disable", "delete", or "other".
    public var operation: String
    /// The SM-DP+ to send it to. From the profile, so not trusted.
    public var address: String
    public var iccid: String?
    /// The PendingNotification data object; empty when only listed.
    public var payload = Data()

    public init(sequenceNumber: Int, operation: String, address: String, iccid: String? = nil,
                payload: Data = Data()) {
        self.sequenceNumber = sequenceNumber
        self.operation = operation
        self.address = address
        self.iccid = iccid
        self.payload = payload
    }
}

public enum ESIMNotificationParser {
    /// ListNotificationRequest without a filter.
    static let listRequest: [UInt8] = [0xBF, 0x28, 0x00]

    /// RetrieveNotificationsListRequest for one sequence number.
    static func retrieveRequest(_ sequenceNumber: Int) -> [UInt8] {
        let criteria = TLV(tag: 0xA0, value: TLV.integer(tag: 0x80, sequenceNumber).encoded)
        return TLV(tag: 0xBF2B, value: criteria.encoded).encoded
    }

    /// NotificationSentRequest: remove one notification from the list.
    static func removeRequest(_ sequenceNumber: Int) -> [UInt8] {
        TLV(tag: 0xBF30, value: TLV.integer(tag: 0x80, sequenceNumber).encoded).encoded
    }

    /// The one object with `tag` that a response consists of.
    private static func body(_ response: [UInt8], tag: UInt32) -> [TLV]? {
        guard let objects = TLV.parse(response), objects.count == 1, objects[0].tag == tag else { return nil }
        return objects[0].children
    }

    /// NotificationEvent is a bit string with one bit set; bit 0 is the
    /// highest bit of the first byte after the count of unused bits.
    private static func operation(_ bits: [UInt8]) -> String {
        guard bits.count >= 2 else { return "other" }
        switch bits[1] {
        case 0x80: return "install"
        case 0x40: return "enable"
        case 0x20: return "disable"
        case 0x10: return "delete"
        default: return "other"
        }
    }

    /// The ICCID as written in EF.ICCID: two digits per byte, low one first.
    private static func iccid(_ bytes: [UInt8]) -> String? {
        guard bytes.count == 10 else { return nil }
        let digits = Array("0123456789ABCDEF")
        return String(bytes.flatMap { [digits[Int($0 & 0x0F)], digits[Int($0 >> 4)]] })
    }

    /// ListNotificationResponse: the notifications by sequence number, nil
    /// for an error or anything that is not such a response. Entries with
    /// fields missing are skipped.
    public static func list(_ response: [UInt8]) -> [ESIMNotification]? {
        guard let body = body(response, tag: 0xBF28), body.count == 1, body[0].tag == 0xA0,
              let entries = body[0].children else { return nil }
        return entries.compactMap { entry -> ESIMNotification? in
            guard entry.tag == 0xBF2F, let fields = entry.children,
                  let number = fields.first(where: { $0.tag == 0x80 })?.unsigned,
                  let event = fields.first(where: { $0.tag == 0x81 }),
                  let address = fields.first(where: { $0.tag == 0x0C }),
                  let text = String(bytes: address.value, encoding: .utf8) else { return nil }
            return ESIMNotification(sequenceNumber: number, operation: operation(event.value),
                                    address: SMSText.clean(text, singleLine: true),
                                    iccid: fields.first(where: { $0.tag == 0x5A }).flatMap { iccid($0.value) })
        }.sorted { $0.sequenceNumber < $1.sequenceNumber }
    }

    /// RetrieveNotificationsListResponse for one sequence number: the one
    /// PendingNotification in it, as it is sent to the server.
    public static func payload(_ response: [UInt8]) -> Data? {
        guard let body = body(response, tag: 0xBF2B), body.count == 1, body[0].tag == 0xA0,
              let entries = body[0].children, entries.count == 1 else { return nil }
        return Data(entries[0].encoded)
    }

    /// NotificationSentResponse: true when the notification is gone now,
    /// also when it was not there (`nothingToDelete`).
    public static func removed(_ response: [UInt8]) -> Bool? {
        guard let body = body(response, tag: 0xBF30),
              let status = body.first(where: { $0.tag == 0x80 })?.unsigned else { return nil }
        return status == 0 || status == 1
    }
}

/// A logical channel with the ISD-R selected, for ES10 commands (SGP.22 5.7.1
/// and 5.7.2).
final class ISDRChannel {
    /// The ISD-R's application identifier, as pySim names it.
    static let aid = "A0000005591010FFFFFFFF8900000100"
    private static let timeout: TimeInterval = 10

    private let channel: ATChannel
    private let session: Int

    /// `AT+CCHO` answers `+CCHO: <sessionID>`; the syntax table of the AT
    /// manual shows the number alone.
    init(channel: ATChannel) throws {
        let answer = try channel.command("AT+CCHO=\"\(Self.aid)\"", timeout: Self.timeout)
        let line = answer.body.first.map { $0.hasPrefix("+CCHO:") ? String($0.dropFirst(6)) : $0 }
        guard answer.ok, let session = line.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
              session > 0 else {
            throw ModemError.rejected("The SIM did not open a channel to the eSIM's ISD-R: "
                + answer.lines.joined(separator: " "))
        }
        self.channel = channel
        self.session = session
    }

    func close() {
        _ = try? channel.command("AT+CCHC=\(session)", timeout: Self.timeout)
    }

    /// The class byte for the channel: the first four channels have their
    /// number in the low two bits, the others use the second coding.
    private func classByte(_ first: UInt8, _ further: UInt8) -> UInt8 {
        session < 4 ? first | UInt8(session) : further | UInt8((session - 4) & 0x0F)
    }

    private func transmit(_ apdu: [UInt8]) throws -> (data: [UInt8], status: UInt16) {
        let hex = Hex.string(apdu)
        let answer = try channel.command("AT+CGLA=\(session),\(hex.count),\"\(hex)\"", timeout: Self.timeout)
        guard answer.ok, let values = ATParser.parameters(of: "+CGLA:", in: answer.body), values.count >= 2,
              let bytes = Hex.bytes(values[1]), bytes.count >= 2 else {
            throw ModemError.rejected("The SIM did not take a command for the eSIM: "
                + answer.lines.joined(separator: " "))
        }
        return (Array(bytes.dropLast(2)),
                UInt16(bytes[bytes.count - 2]) << 8 | UInt16(bytes[bytes.count - 1]))
    }

    /// Send one ES10 request with STORE DATA and collect the response, which
    /// the eSIM hands out in pieces (status `61xx`, then GET RESPONSE).
    func exchange(_ request: [UInt8]) throws -> [UInt8] {
        guard request.count <= 255 else { throw ModemError.rejected("The eSIM command is too long.") }
        // P1 '91': last block, BER-TLV, a response is expected.
        let command = [classByte(0x80, 0xC0), 0xE2, 0x91, 0x00, UInt8(request.count)] + request
        var (data, status) = try transmit(command + [0x00])
        if status == 0x6700 {
            // Wrong length: this SIM wants the command without the Le byte.
            (data, status) = try transmit(command)
        }
        var response = data
        while status >> 8 == 0x61 {
            guard response.count < 65536 else { throw ModemError.rejected("The eSIM's answer is too long.") }
            (data, status) = try transmit([classByte(0x00, 0x40), 0xC0, 0x00, 0x00, UInt8(status & 0xFF)])
            response += data
        }
        // '91xx' is success with a command for the modem waiting (REFRESH).
        guard status == 0x9000 || status >> 8 == 0x91 else {
            throw ModemError.rejected("The eSIM answered with status " + String(format: "%04X", status) + ".")
        }
        return response
    }
}

extension Modem {
    private func withISDR<T>(_ work: (ISDRChannel) throws -> T) throws -> T {
        let isdr = try ISDRChannel(channel: channel)
        defer { isdr.close() }
        return try work(isdr)
    }

    /// The notifications waiting on the eSIM, oldest first; with their
    /// payload when it is asked for. A notification whose payload cannot be
    /// read is left out.
    public func esimNotifications(withPayload: Bool = false) throws -> [ESIMNotification] {
        try withISDR { isdr in
            guard let list = ESIMNotificationParser.list(try isdr.exchange(ESIMNotificationParser.listRequest)) else {
                throw ModemError.rejected("The eSIM did not list its notifications.")
            }
            guard withPayload else { return list }
            return try list.compactMap { entry -> ESIMNotification? in
                let request = ESIMNotificationParser.retrieveRequest(entry.sequenceNumber)
                guard let payload = ESIMNotificationParser.payload(try isdr.exchange(request)) else { return nil }
                var filled = entry
                filled.payload = payload
                return filled
            }
        }
    }

    /// Remove these notifications from the eSIM. Returns how many are gone.
    @discardableResult
    public func removeESIMNotifications(_ sequenceNumbers: [Int]) throws -> Int {
        guard !sequenceNumbers.isEmpty else { return 0 }
        return try withISDR { isdr in
            try sequenceNumbers.filter { number in
                ESIMNotificationParser.removed(
                    try isdr.exchange(ESIMNotificationParser.removeRequest(number))) == true
            }.count
        }
    }
}

/// ES9+ HandleNotification (SGP.22 5.6.4, 6.2, 6.3 and 6.5.2.9).
public enum ES9 {
    /// The address comes from the profile. Only a plain host name is taken:
    /// letters, digits, hyphens and dots, with a name as the last label, so
    /// no port, path, user or IP address.
    public static func isValidAddress(_ address: String) -> Bool {
        let labels = address.split(separator: ".", omittingEmptySubsequences: false)
        guard address.utf8.count <= 253, labels.count >= 2 else { return false }
        for label in labels {
            guard (1...63).contains(label.utf8.count), !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.utf8.allSatisfy({ byte in
                      (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte)
                          || (0x61...0x7A).contains(byte) || byte == 0x2D
                  }) else { return false }
        }
        return labels.last?.utf8.contains { !(0x30...0x39).contains($0) } == true
    }

    /// The HTTPS request for a notification, nil when its address is not a
    /// host name or it has no payload.
    public static func request(for notification: ESIMNotification) -> URLRequest? {
        guard isValidAddress(notification.address), !notification.payload.isEmpty,
              let url = URL(string: "https://\(notification.address.lowercased())/gsma/rsp2/es9plus/handleNotification"),
              // Base64 has "/" in it, and only what must be escaped may be (6.5).
              let body = try? JSONSerialization.data(withJSONObject: [
                  "pendingNotification": notification.payload.base64EncodedString(),
              ], options: [.withoutEscapingSlashes]) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("gsma-rsp-lpad", forHTTPHeaderField: "User-Agent")
        request.setValue("gsma/rsp/v2.1.0", forHTTPHeaderField: "X-Admin-Protocol")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// Refuses redirects, and accepts a server certificate under a root
    /// that macOS trusts or under one of the eSIM roots.
    private final class Delegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            if ES9.isTrusted(trust) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
    }

    /// The trust object already has the policy for the server's name.
    static func isTrusted(_ trust: SecTrust) -> Bool {
        if SecTrustEvaluateWithError(trust, nil) { return true }
        guard SecTrustSetAnchorCertificates(trust, ESIMRoots.certificates as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// Send one notification and wait for the answer. The server confirms
    /// with status 204; anything else is a failure.
    public static func send(_ notification: ESIMNotification) throws {
        guard var request = request(for: notification) else {
            throw ModemError.rejected("The notification has no usable server address.")
        }
        request.timeoutInterval = 20
        let session = URLSession(configuration: .ephemeral, delegate: Delegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        var status: Int?
        var failure: Error?
        session.dataTask(with: request) { _, response, error in
            status = (response as? HTTPURLResponse)?.statusCode
            failure = error
            done.signal()
        }.resume()
        done.wait()
        if let failure { throw ModemError.io(failure.localizedDescription) }
        guard status == 204 else {
            throw ModemError.rejected("The server answered with HTTP status \(status ?? 0).")
        }
    }
}

public enum ESIMNotifier {
    public struct Outcome {
        public var sent: [ESIMNotification] = []
        public var failed: [(notification: ESIMNotification, reason: String)] = []
    }

    /// Send the notifications one at a time, oldest first (SGP.22 3.5).
    /// Those in `sent` were confirmed by their server and can be removed.
    public static func send(_ notifications: [ESIMNotification],
                            using post: (ESIMNotification) throws -> Void = ES9.send) -> Outcome {
        var outcome = Outcome()
        for notification in notifications.sorted(by: { $0.sequenceNumber < $1.sequenceNumber }) {
            do {
                try post(notification)
                outcome.sent.append(notification)
            } catch {
                outcome.failed.append((notification, error.localizedDescription))
            }
        }
        return outcome
    }
}

extension Modem {
    /// Send every pending notification and remove the confirmed ones.
    public func deliverESIMNotifications(
        using post: (ESIMNotification) throws -> Void = ES9.send) throws -> ESIMNotifier.Outcome {
        let outcome = ESIMNotifier.send(try esimNotifications(withPayload: true), using: post)
        try removeESIMNotifications(outcome.sent.map { $0.sequenceNumber })
        return outcome
    }
}
