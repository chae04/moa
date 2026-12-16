// [역할] 화면이 데이터를 읽고 쓰는 "약속"(인터페이스) 모음
// - 화면은 이 인터페이스만 알고, 실제 저장 방법(폰 안 drift DB)은 모른다.
// - 구현: data/local/ 의 Local*Repository (규칙은 server/의 Java Service를 Dart로 옮긴 것)
// - Spring에서 Service가 Repository "인터페이스"에 의존하고, 구현(JPA)은 갈아끼울 수 있는 것과 같은 구조
//   → 테스트에서 메모리 DB를 넣거나, 나중에 동기화 저장소로 바꿀 때 화면을 고치지 않아도 됨
// - abstract interface class: 메서드 목록만 있고 구현은 없는 클래스. 구현 쪽은 `implements`로 모든 메서드를 반드시 채워야 함

import 'package:moa/models/asset_model.dart';
import 'package:moa/models/budget_category_model.dart';
import 'package:moa/models/budget_model.dart';
import 'package:moa/models/entry_category_model.dart';
import 'package:moa/models/home_model.dart';
import 'package:moa/models/stats_model.dart';
import 'package:moa/models/transaction_model.dart';

// 예산 카테고리
abstract interface class CategoryRepository {
  // 삭제 제외, 표시 순서대로
  Future<List<BudgetCategoryModel>> getCategories();

  // 순서는 맨 뒤로. 홈 표시 최대 5개 초과면 실패
  Future<void> addCategory({
    required String name,
    required bool showOnHome,
    bool includeInDaily = false,
  });

  // 이름, 홈 표시, 일일 포함 수정
  Future<void> updateCategory(BudgetCategoryModel category);

  // 소프트 삭제. 최소 1개 유지, 현재·이후 비율에 남아 있으면 실패
  Future<void> deleteCategory(int id);

  // orderedIds 순서대로 표시 순서를 다시 매김 (삭제 안 된 카테고리 id가 빠짐없이 한 번씩 있어야 함)
  Future<void> reorderCategories(List<int> orderedIds);
}

// 예산 비율
abstract interface class RatioRepository {
  // month("2026-11")에 적용되는 묶음. 저장한 적이 없으면 applyFrom == null인 빈 묶음
  Future<BudgetModel> getRatios(String month);

  // budget.applyFrom 월부터 적용. 같은 월이면 교체. 합계 100이 아니거나 지난 달이면 실패
  Future<BudgetModel> saveRatios(BudgetModel budget);
}

// 거래
abstract interface class TransactionRepository {
  // 수입이면 비율대로 저축·투자 자동 거래도 생성
  Future<void> addTransaction(TransactionModel transaction);

  // 유형 변경, 수입 금액 변경, 자동 거래 수정은 실패. 수입 날짜를 바꾸면 자동 거래 날짜도 이동
  Future<void> updateTransaction(TransactionModel transaction);

  // 수입이면 자동 거래도 같이 삭제
  Future<void> deleteTransaction(int id);

  // 해당 월의 거래 (날짜 최신순)
  Future<List<TransactionModel>> getMonthlyTransactions(int year, int month);
}

// 홈 요약
abstract interface class HomeRepository {
  // 합계, 카테고리별 예산·사용액·잔액, 일일 추천 예산
  Future<HomeModel> getHome(int year, int month);

  // 봉투 하나의 그 달 내역: categoryId(예산 카테고리) 또는 envelope('저축'/'투자') 중 하나
  Future<EnvelopeDetail> getEnvelopeDetail(
    int year,
    int month, {
    int? categoryId,
    String? envelope,
  });
}

// 수입·지출 카테고리 (월급, 식비 등. 거래의 category 이름 목록)
abstract interface class EntryCategoryRepository {
  // kind = '수입' 또는 '지출'. 삭제 제외, 순서대로
  Future<List<EntryCategoryModel>> getCategories(String kind);

  // 이름 1~10자, 같은 종류 안에서 이름 중복 불가
  Future<void> addCategory(String kind, String name);

  // 이름만 변경. 지난 거래의 카테고리 이름은 그대로 (거래는 이름 문자열을 저장하므로)
  Future<void> renameCategory(int id, String name);

  // 소프트 삭제. 종류마다 최소 1개 유지
  Future<void> deleteCategory(int id);

  // orderedIds 순서대로 표시 순서를 다시 매김 (그 종류의 삭제 안 된 카테고리 id가 빠짐없이 한 번씩)
  Future<void> reorderCategories(String kind, List<int> orderedIds);
}

// 통계
abstract interface class StatsRepository {
  // 그 달 카테고리별 지출 (금액 큰 순)
  Future<CategoryStatsModel> getCategoryStats(int year, int month);

  // 1~12월 수입·지출, 올해 모은 돈
  Future<YearlyStatsModel> getYearlyStats(int year);
}

// 내 자산 (예금, 적금, 파킹통장) + 입출금
abstract interface class AssetRepository {
  // 입출금 내역까지 담아서, 만기일 가까운 순 (만기 없는 자산은 뒤로)
  Future<List<AssetModel>> getAssets();

  // 하나만 다시 읽기 (상세 화면 새로고침)
  Future<AssetModel> getAsset(int id);

  // 이름 1~20자, 금리 0~100, 만기일은 개설일 이후
  // initialAmount(초기 금액): 등록할 때 이미 들어 있던 돈 → 예산에서 빼지 않는 초기 금액 내역으로 만듦
  // initialCount(적금만): 초기 금액을 몇 번에 나눠 넣었나 → 개설일부터 매달 똑같이 나눈 내역으로 기록
  //   (이자 계산이 실제와 비슷해지게). null이면 개설일부터 오늘까지 매달 넣은 것으로 봄
  Future<void> addAsset(AssetModel asset, {int initialAmount = 0, int? initialCount});

  // 정보 수정. initialAmount를 넘기면 초기 금액 내역도 새 값(새 개설일·횟수 기준)으로 다시 만듦
  // - 초기 금액을 줄여서 현재 금액이 0보다 작아지면 실패 (이미 뺀 돈보다 적게 할 수 없음)
  Future<void> updateAsset(AssetModel asset, {int? initialAmount, int? initialCount});

  // 입출금 내역도 같이 삭제. 입금하며 만든 저축 거래는 가계부 기록이라 남김
  Future<void> deleteAsset(int id);

  // 입금. 저축 봉투·예산 카테고리에서 가져오면 저축 거래도 같이 만듦
  Future<void> deposit({
    required int assetId,
    required int amount,
    required DateTime date,
    required DepositSource source,
    String? memo,
  });

  // 출금. expenseCategory가 있으면 "지출로 쓰기"(지출 거래도 만듦), null이면 예산 밖 출금
  // 현재 금액보다 많이 뺄 수 없음
  Future<void> withdraw({
    required int assetId,
    required int amount,
    required DateTime date,
    String? expenseCategory,
    String? memo,
  });

  // 다른 자산으로 옮기기: 보내는 자산 −, 받는 자산 + (거래는 만들지 않음. 예: 적금 만기 → 예금)
  // 같은 자산 불가, 보내는 자산의 현재 금액 이하, 두 자산의 개설일 이후
  Future<void> transfer({
    required int fromAssetId,
    required int toAssetId,
    required int amount,
    required DateTime date,
    String? memo,
  });

  // 예산 채우기: 자산에서 꺼내 그 달(date가 있는 달) 예산 카테고리 또는 저축·투자 봉투를 늘림
  // - categoryId와 envelope('저축'/'투자') 중 하나만. 거래는 만들지 않음 (수입·지출 합계와 통계에 영향 없음)
  // - 현재 금액보다 많이 채울 수 없음
  Future<void> fillBudget({
    required int assetId,
    required int amount,
    required DateTime date,
    int? categoryId,
    String? envelope,
    String? memo,
  });

  // 입출금 내역 삭제. 연결된 거래가 있으면 거래도, 옮기기면 짝 내역도 같이 삭제
  Future<void> deleteEntry(int entryId);

  // 입출금 내역 수정: 기존 내역(연결된 거래·옮기기 짝 포함)을 지우고 input대로 다시 저장
  // - 하나의 트랜잭션: 새 값이 규칙에 어긋나면 아무것도 바뀌지 않음
  // - 옮기기는 보내는 쪽 내역 id로 부름 (받는 쪽에서 고칠 때는 화면이 짝 id를 넘김)
  Future<void> updateEntry(int entryId, AssetEntryInput input);
}
