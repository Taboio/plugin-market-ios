import Foundation

// 手写 Protobuf 编解码（hatch.noise 帧，字段号见 docs/protocol-channel.md §4）
enum Proto {
    static func varint(_ v: UInt64) -> Data {
        var v = v; var out = Data()
        repeat {
            var b = UInt8(v & 0x7F); v >>= 7
            if v > 0 { b |= 0x80 }
            out.append(b)
        } while v > 0
        return out
    }
    static func tag(_ field: Int, _ wire: Int) -> Data { varint(UInt64(field << 3 | wire)) }
    static func int64Field(_ field: Int, _ v: Int64) -> Data {
        if v == 0 { return Data() }
        return tag(field, 0) + varint(UInt64(bitPattern: v))
    }
    static func uintField(_ field: Int, _ v: UInt64) -> Data {
        if v == 0 { return Data() }
        return tag(field, 0) + varint(v)
    }
    static func boolField(_ field: Int, _ v: Bool) -> Data {
        v ? tag(field, 0) + Data([1]) : Data()
    }
    static func bytesField(_ field: Int, _ d: Data) -> Data {
        if d.isEmpty { return Data() }
        return tag(field, 2) + varint(UInt64(d.count)) + d
    }
    static func stringField(_ field: Int, _ s: String) -> Data { bytesField(field, Data(s.utf8)) }

    struct Field { let num: Int; let wire: Int; let varint: UInt64; let bytes: Data }
    static func parse(_ data: Data) -> [Field] {
        var fields: [Field] = []
        var i = data.startIndex
        func readVarint() -> UInt64? {
            var result: UInt64 = 0; var shift: UInt64 = 0
            while i < data.endIndex {
                let b = data[i]; i += 1
                result |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { return result }
                shift += 7
                if shift >= 64 { return nil }
            }
            return nil
        }
        while i < data.endIndex {
            guard let t = readVarint() else { break }
            let num = Int(t >> 3); let wire = Int(t & 7)
            switch wire {
            case 0:
                guard let v = readVarint() else { return fields }
                fields.append(Field(num: num, wire: wire, varint: v, bytes: Data()))
            case 2:
                guard let len = readVarint(), i + Int(len) <= data.endIndex else { return fields }
                let slice = Data(data[i..<i+Int(len)]); i += Int(len)
                fields.append(Field(num: num, wire: wire, varint: 0, bytes: slice))
            case 1:
                guard i + 8 <= data.endIndex else { return fields }
                fields.append(Field(num: num, wire: wire, varint: 0, bytes: Data(data[i..<i+8]))); i += 8
            case 5:
                guard i + 4 <= data.endIndex else { return fields }
                fields.append(Field(num: num, wire: wire, varint: 0, bytes: Data(data[i..<i+4]))); i += 4
            default:
                return fields
            }
        }
        return fields
    }
}

// 隧道 RPC 帧组装/拆解
enum Frame {
    static func header(_ k: String, _ v: String) -> Data {
        Proto.stringField(1, k) + Proto.stringField(2, v)
    }
    static func request(streamId: Int64, verb: String, path: String, body: Data) -> Data {
        var app = Proto.stringField(1, verb) + Proto.stringField(2, path)
        app += Proto.bytesField(3, header("x-app-id", "hatch-web"))
        app += Proto.bytesField(3, header("x-request-id", UUID().uuidString))
        app += Proto.bytesField(3, header("Accept-Encoding", "identity"))
        if verb != "GET" { app += Proto.bytesField(3, header("Content-Type", "application/json")) }
        app += Proto.bytesField(4, body)
        app += Proto.boolField(5, true)
        // end_body=false 时 proto3 省略，服务端按缺省 false；单帧请求必须 true，上面已带
        let frame = Proto.int64Field(1, streamId) + Proto.bytesField(2, app)
        return frame
    }
    static func reset(streamId: Int64) -> Data {
        let reset = Proto.uintField(1, 1)
        return Proto.int64Field(1, streamId) + Proto.bytesField(5, reset)
    }
    static func serviceRequest(service: Int, frame: Data) -> Data {
        Proto.uintField(1, UInt64(service)) + Proto.bytesField(2, frame)
    }
    static func transportFrames(_ payload: Data) -> [Data] {
        let chunkSize = 65489
        let total = max(1, (payload.count + chunkSize - 1) / chunkSize)
        let chunkId = Int64.random(in: Int64.min...Int64.max)
        var out: [Data] = []
        for idx in 0..<total {
            let start = idx * chunkSize
            let end = min(payload.count, start + chunkSize)
            let slice = payload.isEmpty ? Data() : Data(payload[start..<end])
            var f = Proto.int64Field(1, chunkId)
            f += Proto.uintField(2, UInt64(idx))
            f += Proto.uintField(3, UInt64(total))
            f += Proto.bytesField(4, slice)
            out.append(f)
        }
        return out
    }
}

struct RPCResponse {
    var status: Int = 0
    var body: Data = Data()
    var endBody: Bool = false
}
enum FrameEvent {
    case response(streamId: Int64, status: Int, body: Data, endBody: Bool)
    case bodyChunk(streamId: Int64, data: Data, endBody: Bool)
    case reset(streamId: Int64, reason: String)
}
func decodeServiceResponse(_ payload: Data) -> FrameEvent? {
    // ServiceResponse{1: payload=ServiceFrame}
    guard let inner = Proto.parse(payload).first(where: { $0.num == 1 })?.bytes else { return nil }
    let fields = Proto.parse(inner)
    let streamId = Int64(bitPattern: fields.first(where: { $0.num == 1 })?.varint ?? 0)
    if let resp = fields.first(where: { $0.num == 3 })?.bytes {
        let rf = Proto.parse(resp)
        let status = Int(rf.first(where: { $0.num == 1 })?.varint ?? 0)
        let body = rf.first(where: { $0.num == 3 })?.bytes ?? Data()
        let end = (rf.first(where: { $0.num == 4 })?.varint ?? 0) != 0
        return .response(streamId: streamId, status: status, body: body, endBody: end)
    }
    if let chunk = fields.first(where: { $0.num == 4 })?.bytes {
        let cf = Proto.parse(chunk)
        let data = cf.first(where: { $0.num == 1 })?.bytes ?? Data()
        let end = (cf.first(where: { $0.num == 2 })?.varint ?? 0) != 0
        return .bodyChunk(streamId: streamId, data: data, endBody: end)
    }
    if let reset = fields.first(where: { $0.num == 5 })?.bytes {
        let rf = Proto.parse(reset)
        let reason = String(data: rf.first(where: { $0.num == 2 })?.bytes ?? Data(), encoding: .utf8) ?? ""
        return .reset(streamId: streamId, reason: reason)
    }
    return nil
}
