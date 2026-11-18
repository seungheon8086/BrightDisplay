import Foundation

/// 소스에서 읽은 값 하나. 변환하지 않은 원래 값이다. (#8)
enum ProbeValue: Equatable, Sendable {
    case bool(Bool)
    case integer(Int64)
    case real(Double)
    case string(String)
    case data(Data)
    case date(Date)

    /// 기록에 쓰는 글자. 소수는 원래 값으로 다시 읽을 수 있는 가장 짧은 자릿수, 데이터는 16진수.
    var text: String {
        switch self {
        case .bool(let value): value ? "true" : "false"
        case .integer(let value): String(value)
        case .real(let value): String(value)
        case .string(let value): value
        case .data(let value): hexString(value)
        case .date(let value): value.ISO8601Format()
        }
    }
}

private func hexString(_ data: Data) -> String {
    let digits = Array("0123456789abcdef")
    var result = ""
    result.reserveCapacity(data.count * 2)
    for byte in data {
        result.append(digits[Int(byte >> 4)])
        result.append(digits[Int(byte & 0x0f)])
    }
    return result
}

/// 소스를 읽지 못한 이유.
struct ProbeFailure: Error, Equatable, Sendable {
    let reason: String

    init(_ reason: String) {
        self.reason = reason
    }
}
