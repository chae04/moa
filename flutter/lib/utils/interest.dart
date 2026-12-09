// [역할] 자산의 이자 계산 (단리 / 월복리, 세금) — 대략 얼마인지 아는 용도
// - 화면·DB와 상관없는 순수 계산이라 테스트하기 쉽게 따로 둠 (test/interest_test.dart)
//
// [계산 방법] 넣은 돈 하나하나에 대해 "넣은 날부터 얼마나 지났나"로 계산해서 더한다
// - 넣은 돈 = 자산의 입출금 내역 (초기 금액, 입금은 +, 출금·옮기기는 −)
//   → 출금한 돈은 그날부터 이자가 안 붙음. 거른 달은 내역이 없으니 이자도 없음
// - 지난 기간 = 다 채운 개월 수(n) + 남은 며칠(d)   예) 1/10 → 2/20 = 1개월 10일
//   - 단리:   금액 × 연금리 × (n/12 + d/365)
//   - 월복리: 금액 × ((1 + 연금리/12)^n × (1 + 연금리 × d/365) − 1)   (덜 찬 달만 날짜로 나눠 적용)
//   → 은행 적금·예금 공식이 "개월 수" 기준이라, 매달 같은 날 넣었다면 만기일에는 은행 금액과 같아짐
//     (예금 단리 P×r×n/12, 예금 복리 P×((1+r/12)^n − 1), 적금 단리 M×r/12×n(n+1)/2, 적금 복리 M×Σ((1+r/12)^k − 1))
// - 만기가 지나면 만기일까지만 (만기 후 금리는 계산 안 함)
// - 원 미만은 버림. 세금 = 세전 이자 × 세율 (원 미만 버림)
//
// [보여 주는 값]
// - 지금까지 이자 (예금·적금): 오늘(만기가 지났으면 만기일)까지
// - 한 달 예상 이자 (파킹통장): 현재 금액 × 연금리 ÷ 12
//
// [은행과 다를 수 있는 점] 중도해지·만기 후 금리, 우대금리, 세금의 10원 단위 버림은 반영 안 함

import 'dart:math' as math;

import 'package:moa/models/asset_model.dart';

// 세전·세금·세후 이자
class InterestResult {
  final int beforeTax; // 세전 이자
  final int tax; // 떼는 세금

  const InterestResult({required this.beforeTax, required this.tax});

  int get afterTax => beforeTax - tax; // 세후 이자 (실제로 받는 돈)

  // 세전 이자에 과세 유형의 세율을 적용 (음수는 0으로)
  factory InterestResult.withTax(double interest, String taxType) {
    final beforeTax = math.max(interest, 0).floor(); // 원 미만 버림
    final tax = (beforeTax * TaxType.rateOf(taxType)).floor();
    return InterestResult(beforeTax: beforeTax, tax: tax);
  }
}

// 예금·적금: 지금까지 이자 (오늘, 만기가 지났으면 만기일까지). 파킹통장·금리 없음이면 null
InterestResult? accruedInterest(AssetModel asset, DateTime today) {
  if (!_hasTermInterest(asset)) return null;
  final maturity = _maturity(asset);
  final end = (maturity != null && maturity.isBefore(_day(today)))
      ? maturity
      : _day(today);
  return InterestResult.withTax(_sum(asset, _deposits(asset), end), asset.taxType);
}

// 파킹통장: 지금 금액 그대로 한 달 두면 받을 이자. 금리가 없으면 null
InterestResult? monthlyParkingInterest(AssetModel asset) {
  final ratePercent = asset.interestRate;
  if (ratePercent == null) return null;
  return InterestResult.withTax(
    math.max(asset.balance, 0) * ratePercent / 100 / 12,
    asset.taxType,
  );
}

// ---- 계산 도우미 ----

bool _hasTermInterest(AssetModel a) =>
    a.interestRate != null && a.kind != AssetKind.parking;

DateTime? _maturity(AssetModel a) => a.maturityAt == null ? null : _day(a.maturityAt!);

// 실제 입출금 내역: (날짜, 금액)
List<(DateTime, int)> _deposits(AssetModel a) => [
  for (final e in a.entries) (_day(e.date), e.amount),
];

// 넣은 돈들의 end까지 이자 합 (end 뒤에 넣은 돈은 빼고)
double _sum(AssetModel a, List<(DateTime, int)> deposits, DateTime end) {
  final r = a.interestRate! / 100; // 3.5% → 0.035
  final compound = a.interestType == InterestType.compound;
  var total = 0.0;
  for (final (date, amount) in deposits) {
    if (!date.isBefore(end)) continue; // 넣은 당일이거나 아직 안 온 날
    final months = fullMonthsBetween(date, end); // 다 채운 개월 수
    final days = _daysBetween(addMonths(date, months), end); // 남은 며칠
    total += compound
        ? amount * (math.pow(1 + r / 12, months) * (1 + r * days / 365) - 1)
        : amount * r * (months / 12 + days / 365);
  }
  return total;
}

// ---- 날짜 도우미 ----

// 몇 달 뒤 같은 날. 그 달에 그날이 없으면 말일 (1월 31일 + 1달 = 2월 28일)
// - 항상 시작일에서 바로 더함: 1/31 → 2/28 → 3/31 (2/28에서 한 달 더한 3/28이 아님)
DateTime addMonths(DateTime d, int months) {
  final lastDay = DateTime(d.year, d.month + months + 1, 0).day; // 다음 달 0일 = 그 달 말일
  return DateTime(d.year, d.month + months, math.min(d.day, lastDay));
}

// from부터 to까지 다 채운 개월 수 (1/10 → 2/9는 0개월, 2/10은 1개월)
int fullMonthsBetween(DateTime from, DateTime to) {
  var months = (to.year - from.year) * 12 + (to.month - from.month);
  if (addMonths(from, months).isAfter(to)) months--; // 이번 달 그날이 아직 안 됨
  return math.max(months, 0);
}

// 개설일부터 오늘까지 매달 같은 날(납입일)이 몇 번 있었나 = 적금을 넣을 수 있었던 최대 횟수 (최소 1)
// 예: 1/10 개설, 오늘 3/15 → 1/10·2/10·3/10 = 3번
int monthlyDueCount(DateTime openedAt, DateTime today) {
  final opened = _day(openedAt);
  final t = _day(today);
  if (opened.isAfter(t)) return 1;
  return fullMonthsBetween(opened, t) + 1;
}

// 날짜 차이 (일). 일광절약시간 영향이 없도록 UTC 날짜끼리
int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
