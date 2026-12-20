import Foundation
import CryptoKit

// Noise_XX_25519_AESGCM_SHA256 手写实现（协议细节见 docs/protocol-channel.md）
// 特征：空 prologue 多一次 SHA256；mixKey 换新 CipherState 且 nonce 重置；
// nonce = 4 字节 0 + 8 字节大端计数器；无密钥时明文直通。
final class CipherState {
    private var key: SymmetricKey?
    private var nonce: UInt64 = 0
    init(key: Data?) { if let key { self.key = SymmetricKey(data: key) } }
    private func nonceData() -> AES.GCM.Nonce {
        var b = Data(count: 4)
        var n = nonce.bigEndian
        withUnsafeBytes(of: &n) { b.append(contentsOf: $0) }
        return try! AES.GCM.Nonce(data: b)
    }
    func encrypt(ad: Data, plaintext: Data) -> Data {
        guard let key else { return plaintext }
        let sealed = try! AES.GCM.seal(plaintext, using: key, nonce: nonceData(), authenticating: ad)
        nonce += 1
        return sealed.ciphertext + sealed.tag
    }
    func decrypt(ad: Data, ciphertext: Data) -> Data? {
        guard let key else { return ciphertext }
        guard ciphertext.count >= 16 else { return nil }
        let body = ciphertext.dropLast(16)
        let tag = ciphertext.suffix(16)
        // 失败不推进 nonce：一帧杂帧/半帧不该让后面所有帧都解不开
        guard let box = try? AES.GCM.SealedBox(nonce: nonceData(), ciphertext: body, tag: tag),
              let pt = try? AES.GCM.open(box, using: key, authenticating: ad) else { return nil }
        nonce += 1
        return pt
    }
}

final class NoiseHandshake {
    private var h: Data
    private var ck: Data
    private var cipher = CipherState(key: nil)
    private let ePriv = Curve25519.KeyAgreement.PrivateKey()
    private var sPriv: Curve25519.KeyAgreement.PrivateKey?
    private var rePub: Data?
    private(set) var sendCipher: CipherState?
    private(set) var recvCipher: CipherState?

    init() {
        var name = Data("Noise_XX_25519_AESGCM_SHA256".utf8)
        while name.count < 32 { name.append(0) }
        h = name; ck = name
        mixHash(Data())
    }
    private func sha(_ parts: Data...) -> Data {
        var hasher = SHA256()
        for p in parts { hasher.update(data: p) }
        return Data(hasher.finalize())
    }
    private func mixHash(_ d: Data) { h = sha(h, d) }
    private func hkdf2(salt: Data, ikm: Data) -> (Data, Data) {
        let temp = Data(HMAC<SHA256>.authenticationCode(for: ikm, using: SymmetricKey(data: salt)))
        let o1 = Data(HMAC<SHA256>.authenticationCode(for: Data([0x01]), using: SymmetricKey(data: temp)))
        var in2 = o1; in2.append(0x02)
        let o2 = Data(HMAC<SHA256>.authenticationCode(for: in2, using: SymmetricKey(data: temp)))
        return (o1, o2)
    }
    private func mixKey(_ ikm: Data) {
        let (nck, k) = hkdf2(salt: ck, ikm: ikm)
        ck = nck
        cipher = CipherState(key: k)
    }
    private func dh(_ priv: Curve25519.KeyAgreement.PrivateKey, _ pub: Data) -> Data {
        let pubKey = try! Curve25519.KeyAgreement.PublicKey(rawRepresentation: pub)
        let secret = try! priv.sharedSecretFromKeyAgreement(with: pubKey)
        return secret.withUnsafeBytes { Data($0) }
    }
    private func encryptAndHash(_ pt: Data) -> Data {
        let ct = cipher.encrypt(ad: h, plaintext: pt)
        mixHash(ct)
        return ct
    }
    private func decryptAndHash(_ ct: Data) -> Data? {
        guard let pt = cipher.decrypt(ad: h, ciphertext: ct) else { return nil }
        mixHash(ct)
        return pt
    }
    // msg1: e_pub || Enc(payload)（无密钥明文）；payload = protobuf field1 32字节随机
    func writeMessage1() -> Data {
        let ePub = ePriv.publicKey.rawRepresentation
        mixHash(ePub)
        var payload = Data([0x0A, 0x20])
        payload.append(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
        return ePub + encryptAndHash(payload)
    }
    // msg2: re_pub(32) || Enc(rs_pub)(48) || Enc(payload2)
    func readMessage2(_ msg: Data) -> Bool {
        guard msg.count >= 96 else { return false }
        let re = Data(msg.prefix(32)); rePub = re
        mixHash(re)
        mixKey(dh(ePriv, re))
        guard let rs = decryptAndHash(Data(msg[32..<80])) else { return false }
        mixKey(dh(ePriv, rs))
        return decryptAndHash(Data(msg.dropFirst(80))) != nil
    }
    // msg3: Enc(s_pub)(48) || Enc("")(16)，随后 split
    func writeMessage3() -> Data {
        let s = Curve25519.KeyAgreement.PrivateKey(); sPriv = s
        var out = encryptAndHash(s.publicKey.rawRepresentation)
        mixKey(dh(s, rePub ?? Data(count: 32)))
        out += encryptAndHash(Data())
        let (k1, k2) = hkdf2(salt: ck, ikm: Data())
        sendCipher = CipherState(key: k1)
        recvCipher = CipherState(key: k2)
        return out
    }
}
