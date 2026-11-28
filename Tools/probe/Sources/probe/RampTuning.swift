import Foundation

// `probe ramp`의 간격과 구간 기준. 숫자를 한곳에 모았다. (#88)

/// 레벨·cap 읽기 간격. macOS가 8ms(120Hz)마다 바꿔도 놓치지 않으려고 그 절반이다. 목표값이라 실제 간격은 요약에 나온다.
let rampLevelInterval: DispatchTimeInterval = .milliseconds(4)
/// 슬라이더 읽기 간격(메인 스레드). 슬라이더는 바로 뛰는 값이라 표시용으로 충분하다.
let rampSliderInterval: DispatchTimeInterval = .milliseconds(20)

/// 변화 구간이 시작되려면 그 앞에 레벨이 이만큼(ms) 넘게 그대로여야 한다.
let rampQuietBefore: Double = 150
/// 레벨이 이만큼(ms) 넘게 그대로면 변화 구간이 끝난다.
let rampQuietAfter: Double = 100
/// 구간 안에서 이만큼(ms) 넘게 안 바뀐 곳을 "멈춤"으로 센다.
let rampPauseThreshold: Double = 50
/// 구간 시작 전 이 시간(ms) 안의 키 눌림·슬라이더 변화를 그 구간에 붙인다.
let rampLookback: Double = 500
/// 키를 누른 뒤 이 시간(ms) 안에 레벨이 안 바뀌면 "변화 없음".
let rampKeyDelayLimit: Double = 500
/// 레벨 읽기 간격이 이 값(ms)을 넘은 표본은 따로 센다. 8ms 변화를 놓쳤을 수 있다.
let rampTrustedInterval: Double = 8
