/// watch가 stderr에 이미 쓴 (소스, 이유) 조합. 조사 중에 새로 생긴 문제를 놓치지 않도록 조합마다 처음 한 번만 쓴다. (#8)
struct ReportedProblems {
    /// 소스 접두어 → 이미 쓴 이유. 소스마다 따로 센다.
    private var reasonsByPrefix: [String: Set<String>] = [:]

    /// problems 중 이 소스에서 처음 보는 이유만 들어온 순서대로 돌려주고, 쓴 것으로 기억한다.
    mutating func record(_ problems: [String], from prefix: String) -> [String] {
        problems.filter { reasonsByPrefix[prefix, default: []].insert($0).inserted }
    }
}
