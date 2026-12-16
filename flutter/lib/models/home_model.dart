// [역할] 홈 화면 데이터 모델
// - 합계, 카테고리별 예산·사용액, 일일 추천 예산을 LocalHomeRepository가 한 번에 계산해서 준다.

import 'package:moa/models/transaction_model.dart';

class HomeModel {
  final int totalIncome;
  final int totalExpense;
  final int totalSaving; // 이번 달 모은 돈: 저축 거래 합 − 자산에서 꺼내 쓴 지출
  final int totalInvest; // 투자 거래 합
  final List<CategorySummary> categories; // 그 달에 보여 줄 카테고리 (삭제·홈 숨김 포함)
  final EnvelopeSummary savingEnvelope; // 저축 봉투 (수입 × 저축 비율)
  final EnvelopeSummary investEnvelope; // 투자 봉투 (수입 × 투자 비율)
  final int? dailyBudget; // 지난달이거나 비율이 없으면 null
  // 오늘 기준 값. 이번 달이 아니면 null
  // - 이번 달의 dailyBudget은 "내일부터 남은 날의 하루 추천 금액" (오늘 넘게 쓰면 줄어듦, 마지막 날이면 null)
  final int? todayBudget; // 오늘 추천 = 오늘 아침 기준 잔액 ÷ 남은 일수(오늘 포함)
  final int? todaySpent; // 오늘 쓴 돈 (일일 예산에 포함된 카테고리를 출처로 한 오늘 거래 합)
  final int? todayRemaining; // 오늘 남은 돈 = 오늘 추천 - 오늘 쓴 돈 (음수면 초과)

  HomeModel({
    required this.totalIncome,
    required this.totalExpense,
    required this.totalSaving,
    required this.totalInvest,
    required this.categories,
    required this.savingEnvelope,
    required this.investEnvelope,
    this.dailyBudget, // nullable이라 required 아님
    this.todayBudget,
    this.todaySpent,
    this.todayRemaining,
  });
}

// 카테고리 하나의 예산·사용액·잔액
class CategorySummary {
  final int categoryId;
  final String name;
  final int budget; // 이번 달 예산 = 수입 × 비율 (비율 행이 없으면 0)
  final int carryover; // 지난달까지 남은 돈 (마이너스면 지난달까지 넘게 쓴 돈)
  final int filled; // 이번 달 자산에서 꺼내 채운 돈
  final int used; // 이 카테고리를 출처로 한 거래 합 (자동 거래 제외)
  final int remaining; // budget + carryover + filled - used (음수 가능 = 초과)
  final bool showOnHome;
  final bool includeInDaily;
  final bool deleted; // 삭제됐지만 그 달 사용액이 있어서 목록에 남은 카테고리

  CategorySummary({
    required this.categoryId,
    required this.name,
    required this.budget,
    this.carryover = 0,
    this.filled = 0,
    required this.used,
    required this.remaining,
    required this.showOnHome,
    required this.includeInDaily,
    required this.deleted,
  });
}

// 봉투 하나(예산 카테고리 또는 저축·투자 봉투)의 그 달 내역 (홈의 봉투 카드를 누르면)
// - transactions: 그 달 예산에서 빠진 거래 (예산 반영 달 기준, 날짜 최신순)
// - fills: 자산에서 꺼내 그 달 이 봉투를 채운 내역
class EnvelopeDetail {
  final List<TransactionModel> transactions;
  final List<EnvelopeFill> fills;

  const EnvelopeDetail({required this.transactions, required this.fills});
}

class EnvelopeFill {
  final DateTime date;
  final int amount; // 채운 돈 (+)
  final String assetName; // 꺼낸 자산
  final String? memo;

  const EnvelopeFill({
    required this.date,
    required this.amount,
    required this.assetName,
    this.memo,
  });
}

// 저축·투자 봉투: 예산 = 수입 × 비율, 이월 = 지난달까지 남은 돈, 사용 = 그 봉투에서 가져간 돈
// - 사용: 봉투를 출처로 한 저축·투자 거래(자산 탭의 입금 포함) + 봉투에서 꺼내 쓴 지출 + 예전 자동 거래
class EnvelopeSummary {
  final int budget; // 이번 달 예산
  final int carryover; // 지난달까지 남은 돈 (마이너스 가능)
  final int filled; // 이번 달 자산에서 꺼내 채운 돈
  final int used;

  const EnvelopeSummary({
    required this.budget,
    this.carryover = 0,
    this.filled = 0,
    required this.used,
  });

  int get remaining => budget + carryover + filled - used; // 음수면 초과
}
