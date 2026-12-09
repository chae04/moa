// [역할] 이자 계산(utils/interest.dart) 확인
// - 만기일 기준 금액이 은행 공식과 같은지, 실제 입출금(거른 달, 출금), 세금, 날짜 도우미
// - 실행: flutter test test/interest_test.dart

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/utils/interest.dart';

void main() {
  final opened = DateTime(2026, 1, 10);
  final maturity = DateTime(2027, 1, 10); // 12개월

  // 입금 내역 만들기: 예금은 개설일에 한 번, 적금은 개설일부터 매달 같은 날 count번
  List<AssetEntryModel> lump(int amount) => [
    AssetEntryModel(date: opened, amount: amount),
  ];
  List<AssetEntryModel> monthly(int amount, int count) => [
    for (var i = 0; i < count; i++)
      AssetEntryModel(date: addMonths(opened, i), amount: amount),
  ];

  AssetModel asset({
    String kind = AssetKind.deposit,
    String interestType = InterestType.simple,
    String taxType = TaxType.free, // 공식 확인은 세금 없이
    double? rate = 4,
    List<AssetEntryModel>? entries,
    DateTime? maturityAt,
  }) => AssetModel(
    name: '테스트',
    kind: kind,
    openedAt: opened,
    maturityAt: maturityAt ?? maturity,
    interestRate: rate,
    interestType: interestType,
    taxType: taxType,
    entries: entries ?? lump(1000000),
  );

  group('만기일에는 은행 공식과 같음 (매달 같은 날 넣었을 때)', () {
    test('예금 단리: P × r × n/12', () {
      expect(accruedInterest(asset(), maturity)!.beforeTax, 40000); // 1,000,000 × 4% × 1년
    });

    test('예금 월복리: P × ((1 + r/12)^n − 1)', () {
      final expected = (1000000 * (math.pow(1 + 0.04 / 12, 12) - 1)).floor();
      expect(expected, 40741);
      expect(
        accruedInterest(asset(interestType: InterestType.compound), maturity)!.beforeTax,
        expected,
      );
    });

    test('적금 단리: M × r/12 × n(n+1)/2', () {
      final a = asset(kind: AssetKind.installment, entries: monthly(500000, 12));
      expect(accruedInterest(a, maturity)!.beforeTax, 130000); // 500,000 × 4%/12 × 78
    });

    test('적금 월복리: M × Σ((1 + r/12)^k − 1)', () {
      var sum = 0.0;
      for (var k = 1; k <= 12; k++) {
        sum += 500000 * (math.pow(1 + 0.04 / 12, k) - 1);
      }
      final a = asset(
        kind: AssetKind.installment,
        entries: monthly(500000, 12),
        interestType: InterestType.compound,
      );
      expect(accruedInterest(a, maturity)!.beforeTax, sum.floor());
      expect(sum.floor() > 130000, true); // 복리가 단리보다 큼
    });

    test('만기가 지나도 만기일까지만 계산, 만기 뒤 입금은 이자 없음', () {
      final a = asset(
        entries: [
          ...lump(1000000),
          AssetEntryModel(date: DateTime(2027, 3, 1), amount: 500000),
        ],
      );
      expect(accruedInterest(a, DateTime(2028, 6, 1))!.beforeTax, 40000);
    });
  });

  group('실제 입출금 내역대로', () {
    test('예금 단리 1개월 10일: 다 채운 개월은 월 단위, 남은 며칠은 일할', () {
      // 1,000,000 × 4% × (1/12 + 10/365) = 3,333.33 + 1,095.89
      expect(accruedInterest(asset(), DateTime(2026, 2, 20))!.beforeTax, 4429);
    });

    test('개설 당일은 0원, 입금 전 날짜도 0원', () {
      expect(accruedInterest(asset(), opened)!.beforeTax, 0);
      expect(accruedInterest(asset(), DateTime(2025, 12, 1))!.beforeTax, 0);
    });

    test('적금: 넣은 달만 계산 (3/10 기준 = 1/10분 2개월 + 2/10분 1개월 + 3/10분 0개월)', () {
      final a = asset(kind: AssetKind.installment, entries: monthly(100000, 3));
      expect(
        accruedInterest(a, DateTime(2026, 3, 10))!.beforeTax,
        1000,
      ); // 100,000 × 4%/12 × 3
    });

    test('적금: 한 달 거르면 그만큼 이자가 줄어듦', () {
      final full = asset(kind: AssetKind.installment, entries: monthly(500000, 12));
      final skipped = asset(
        kind: AssetKind.installment,
        entries: monthly(500000, 12)..removeAt(1), // 2월 거름
      );
      final fullInterest = accruedInterest(full, maturity)!.beforeTax;
      final skippedInterest = accruedInterest(skipped, maturity)!.beforeTax;
      // 2월분 500,000 × 4% × 11/12 = 18,333.33 (각 합계에서 원 미만을 버린 뒤 빼서 18,334)
      expect(fullInterest - skippedInterest, 18334);
    });

    test('출금하면 그날부터 그만큼 이자가 줄어듦', () {
      // 1,000,000 넣고 7/10에 400,000 출금 → 400,000은 6개월 덜 붙음
      final a = asset(
        entries: [
          ...lump(1000000),
          AssetEntryModel(date: DateTime(2026, 7, 10), amount: -400000),
        ],
      );
      expect(
        accruedInterest(a, maturity)!.beforeTax,
        40000 - 8000,
      ); // 400,000 × 4% × 6/12
    });
  });

  group('세금', () {
    test('일반과세 15.4%, 세금우대 9.5%, 비과세 0%', () {
      final normal = accruedInterest(asset(taxType: TaxType.normal), maturity)!;
      expect(normal.beforeTax, 40000);
      expect(normal.tax, 6160);
      expect(normal.afterTax, 33840);

      expect(accruedInterest(asset(taxType: TaxType.preferential), maturity)!.tax, 3800);
      expect(accruedInterest(asset(taxType: TaxType.free), maturity)!.tax, 0);
    });
  });

  group('계산하지 않는 경우와 파킹통장', () {
    test('금리 없음, 파킹통장은 쌓인 이자 null', () {
      expect(accruedInterest(asset(rate: null), maturity), isNull);
      expect(accruedInterest(asset(kind: AssetKind.parking), maturity), isNull);
    });

    test('파킹통장 한 달 예상 이자 = 현재 금액 × 금리 ÷ 12', () {
      final a = asset(kind: AssetKind.parking, entries: lump(3000000), rate: 2.5);
      expect(monthlyParkingInterest(a)!.beforeTax, 6250);
      expect(monthlyParkingInterest(asset(rate: null)), isNull);
    });
  });

  group('날짜 도우미', () {
    test('말일 처리: 1/31 + 1달 = 2/28, + 2달 = 3/31', () {
      expect(addMonths(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 28));
      expect(addMonths(DateTime(2026, 1, 31), 2), DateTime(2026, 3, 31));
      expect(addMonths(DateTime(2026, 11, 15), 3), DateTime(2027, 2, 15));
    });

    test('다 채운 개월 수', () {
      expect(fullMonthsBetween(DateTime(2026, 1, 10), DateTime(2026, 2, 9)), 0);
      expect(fullMonthsBetween(DateTime(2026, 1, 10), DateTime(2026, 2, 10)), 1);
      expect(fullMonthsBetween(DateTime(2026, 1, 31), DateTime(2026, 2, 28)), 1);
      expect(fullMonthsBetween(DateTime(2026, 1, 10), DateTime(2027, 1, 10)), 12);
    });
  });
}
