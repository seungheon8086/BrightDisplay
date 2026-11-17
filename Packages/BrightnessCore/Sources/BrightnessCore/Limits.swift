import Foundation

/// SDR 밝기 상한 (P6, NFR-3). Core 안에서만 쓰고, 엔진은 자기 상수로 따로 확인한다.
let sdrNitsCap: Double = 1000

/// 밝기 위치의 최댓값. 1.0 = 100%(macOS 최대), 2.0 = 200%(1000nit).
let maxPosition: Double = 2.0
