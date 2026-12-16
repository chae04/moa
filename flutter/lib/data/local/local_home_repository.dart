// [역할] 홈 요약의 로컬 구현 (서버 HomeService를 Dart로 옮김)
// - 유형별 합계, 카테고리별 예산·사용액·잔액, 일일 추천 예산을 계산한다.
// - 홈 카테고리 목록 = 아래 셋의 합집합 (예산은 비율 행이 없으면 0)
//   1) 그 달 비율 묶음에서 비율이 0보다 큰 카테고리
//   2) 그 달 사용액이 있는 카테고리 (삭제된 것 포함)
//   3) 그 달 말일까지 만들어진 활성 카테고리
// - 예산 = 수입 × 비율 (반올림). 사용액 = 그 카테고리를 출처로 한 거래 합 (자동 거래는 출처가 없어서 자연히 제외)
// - 저축·투자 봉투: 예산 = 수입 × 저축(투자) 비율, 사용 = 봉투를 출처로 한 거래 + 예전 자동 거래
// - (이월) 남은 돈 = 이번 달 예산 + 지난달까지 남은 돈 − 이번 달 사용액
//   - 지난달까지 남은 돈 = 기록을 시작한 달부터 지난달까지 매달 (예산 − 사용액)을 더한 값 (마이너스도 넘김, 계속 누적)
//   - 예산 카테고리와 저축·투자 봉투 모두. 하루 추천 금액도 이월이 포함된 남은 돈으로 계산
// - (채우기) 자산에서 꺼내 예산을 채운 돈은 그 달 그 예산에 더함: 남은 돈 = 예산 + 이월 + 채운 돈 − 사용액
// - (예산 반영 달) 사용액·채운 돈은 거래 날짜가 아니라 budgetMonthOf(날짜, 입력한 날)의 달에 들어감
//   → 미래 날짜로 미리 넣은 지출은 입력한 달 예산에서 빠짐. 합계(수입·지출·저축·투자)와 수입(예산 크기)은 날짜 기준
// - 저축 합계 = 저축 거래 합 − 저축 자산에서 꺼내 쓴 지출, 투자 합계 = 투자 거래 합 − 투자 계좌에서 꺼내 쓴 지출

import 'package:drift/drift.dart';
import 'package:moa/data/local/app_database.dart';
import 'package:moa/data/local/local_transaction_repository.dart';
import 'package:moa/data/repositories.dart';
import 'package:moa/models/asset_model.dart';
import 'package:moa/models/home_model.dart';
import 'package:moa/models/transaction_model.dart';

class LocalHomeRepository implements HomeRepository {
  final AppDatabase _db;
  final LocalTransactionRepository _transactions; // 월별 거래 조회 재사용
  LocalHomeRepository(this._db, this._transactions);

  @override
  Future<HomeModel> getHome(int year, int month) async {
    final transactions = await _transactions.getMonthlyTransactions(
      year,
      month,
    ); // 연월 검증도 여기서
    final yearMonth = '$year-${month.toString().padLeft(2, '0')}';

    // 1. 그 달 날짜의 거래로 유형별 합계
    var totalIncome = 0, totalExpense = 0, totalSaving = 0, totalInvest = 0;
    final categoryIds = <int>{}; // 목록에 넣을 카테고리 id (Set이라 중복 자동 제거)

    for (final t in transactions) {
      switch (t.type) {
        case LocalTransactionRepository.income:
          totalIncome += t.amount;
        case LocalTransactionRepository.expense:
          totalExpense += t.amount;
          // 자산에서 꺼내 쓴 지출은 이번 달 모은 돈에서 뺌 (음수 가능)
          // - 투자 계좌에서 꺼냈으면 투자 합계에서, 그 밖(예금·적금·파킹통장)은 저축 합계에서
          if (t.fundSource == LocalTransactionRepository.asset) {
            if (t.assetKind == AssetKind.invest) {
              totalInvest -= t.amount;
            } else {
              totalSaving -= t.amount;
            }
          }
        case LocalTransactionRepository.saving:
          totalSaving += t.amount;
        case LocalTransactionRepository.invest:
          totalInvest += t.amount;
      }
    }

    // 1-2. 이 달 예산에 반영되는 거래로 카테고리·봉투 사용액 (미래 날짜로 미리 넣은 거래 포함)
    final usage = _usage(await _budgetRows((m) => m == yearMonth));
    final usedByCategory = usage.byCategory;
    final savingUsed = usage.saving, investUsed = usage.invest;
    categoryIds.addAll(usedByCategory.keys); // 사용액이 있는 카테고리 (삭제된 것 포함)

    // 2. 그 달 비율 묶음에서 비율이 0보다 큰 카테고리
    final applyFrom = await _db.latestApplyFrom(yearMonth);
    final ratioByCategory = <int, int>{};
    if (applyFrom != null) {
      final items = await (_db.select(
        _db.ratioItems,
      )..where((i) => i.applyFrom.equals(applyFrom))).get();
      for (final item in items) {
        if (item.ratio > 0) {
          ratioByCategory[item.categoryId] = item.ratio;
          categoryIds.add(item.categoryId);
        }
      }
    }

    // 지난달까지 넘어온 돈 (카테고리별, 저축·투자 봉투)
    final carry = await _carryBefore(year, month);
    // 이번 달 자산에서 꺼내 채운 돈
    final filled = await _fills((m) => m == yearMonth);

    // 3. 그 달 말일까지 만들어진 활성 카테고리
    final nextMonthStart = DateTime(year, month + 1, 1);
    final active = await (_db.select(
      _db.budgetCategories,
    )..where((c) => c.isDeleted.equals(false))).get();
    for (final c in active) {
      if (c.createdAt.isBefore(nextMonthStart)) categoryIds.add(c.id);
    }

    // 목록에 들어갈 카테고리 행을 한 번에 읽고 표시 순서대로
    final categories = categoryIds.isEmpty
        ? <CategoryRow>[]
        : await (_db.select(_db.budgetCategories)
                ..where((c) => c.id.isIn(categoryIds))
                ..orderBy([(c) => OrderingTerm.asc(c.orderIndex)]))
              .get();

    final summaries = categories.map((c) {
      final ratio = ratioByCategory[c.id] ?? 0;
      final budget = (totalIncome * ratio / 100).round();
      final used = usedByCategory[c.id] ?? 0;
      final carryover = carry.byCategory[c.id] ?? 0;
      final fill = filled.byCategory[c.id] ?? 0;
      return CategorySummary(
        categoryId: c.id,
        name: c.name,
        budget: budget,
        carryover: carryover,
        filled: fill,
        used: used,
        remaining: budget + carryover + fill - used,
        showOnHome: c.showOnHome,
        includeInDaily: c.includeInDaily,
        deleted: c.isDeleted,
      );
    }).toList();

    final daily = _daily(year, month, applyFrom, summaries, transactions);

    // 4. 저축·투자 봉투: 그 달 비율 묶음의 저축·투자 비율 (비율이 없으면 예산 0)
    final set = applyFrom == null
        ? null
        : await (_db.select(
            _db.ratioSets,
          )..where((r) => r.applyFrom.equals(applyFrom))).getSingleOrNull();
    int envelopeBudget(int? ratio) => (totalIncome * (ratio ?? 0) / 100).round();

    return HomeModel(
      totalIncome: totalIncome,
      totalExpense: totalExpense,
      totalSaving: totalSaving,
      totalInvest: totalInvest,
      categories: summaries,
      savingEnvelope: EnvelopeSummary(
        budget: envelopeBudget(set?.savingRatio),
        carryover: carry.saving,
        filled: filled.saving,
        used: savingUsed,
      ),
      investEnvelope: EnvelopeSummary(
        budget: envelopeBudget(set?.investRatio),
        carryover: carry.invest,
        filled: filled.invest,
        used: investUsed,
      ),
      dailyBudget: daily?.perDay,
      todayBudget: daily?.todayBudget,
      todaySpent: daily?.todaySpent,
      todayRemaining: daily?.todayRemaining,
    );
  }

  // 지난달까지 넘어온 돈: 기록을 시작한 달부터 (year, month) 전달까지 매달 (예산 − 사용액)을 더함
  // - 시작한 달 = 가장 이른 거래의 달과 가장 이른 비율 적용 월 중 이른 쪽
  // - 매달: 예산 = 그 달 수입 × 그 달에 적용되는 비율, 사용액 = getHome과 같은 규칙
  // - 거래를 한 번에 읽고 달별로 나눠서 계산 (혼자 쓰는 가계부라 전체를 읽어도 가벼움)
  Future<({Map<int, int> byCategory, int saving, int invest})> _carryBefore(
    int year,
    int month,
  ) async {
    final monthStart = DateTime(year, month, 1);

    final thisMonth = monthOf(monthStart);

    // 지난달까지(예산 반영 달 기준) 자산에서 꺼내 채운 돈과 쓴 돈은 달마다 나눌 필요 없이 합만 있으면 됨
    final pastFills = await _fills((m) => m.compareTo(thisMonth) < 0);
    final pastUsage = _usage(await _budgetRows((m) => m.compareTo(thisMonth) < 0));
    final byCategory = {...pastFills.byCategory};
    pastUsage.byCategory.forEach(
      (id, used) => byCategory[id] = (byCategory[id] ?? 0) - used,
    );
    var saving = pastFills.saving - pastUsage.saving;
    var invest = pastFills.invest - pastUsage.invest;

    // 예산 크기를 정하는 수입은 날짜 기준
    final incomeRows =
        await (_db.select(_db.transactions)..where(
              (t) =>
                  t.date.isSmallerThanValue(monthStart) &
                  t.type.equals(LocalTransactionRepository.income),
            ))
            .get();
    final sets = await _db.select(_db.ratioSets).get();
    if (incomeRows.isEmpty && sets.isEmpty) {
      return (byCategory: byCategory, saving: saving, invest: invest);
    }
    final items = await _db.select(_db.ratioItems).get();

    // 달별 수입 ("2026-11" → 수입 합)
    final incomeByMonth = <String, int>{};
    for (final t in incomeRows) {
      incomeByMonth[monthOf(t.date)] = (incomeByMonth[monthOf(t.date)] ?? 0) + t.amount;
    }

    // 시작한 달: 가장 이른 수입 달과 가장 이른 비율 적용 월 중 이른 쪽 ("YYYY-MM"은 문자열 비교 = 월 비교)
    // (예산이 생기는 건 수입이 있는 달뿐이라 사용액만 있는 달은 위에서 이미 뺌)
    final candidates = [...incomeByMonth.keys, ...sets.map((s) => s.applyFrom)]..sort();
    var cursor = DateTime(
      int.parse(candidates.first.substring(0, 4)),
      int.parse(candidates.first.substring(5, 7)),
    );
    final sortedSets = [...sets]..sort((a, b) => a.applyFrom.compareTo(b.applyFrom));

    while (cursor.isBefore(monthStart)) {
      final key = monthOf(cursor);

      // 그 달 수입과 적용되는 비율 묶음 (그 달 이하 중 가장 최근)
      final income = incomeByMonth[key] ?? 0;
      RatioSetRow? set;
      for (final s in sortedSets) {
        if (s.applyFrom.compareTo(key) <= 0) set = s;
      }
      int budgetOf(int ratio) => (income * ratio / 100).round();

      // 예산 더하기
      if (set != null) {
        for (final item in items.where((i) => i.applyFrom == set!.applyFrom)) {
          byCategory[item.categoryId] =
              (byCategory[item.categoryId] ?? 0) + budgetOf(item.ratio);
        }
        saving += budgetOf(set.savingRatio);
        invest += budgetOf(set.investRatio);
      }

      cursor = DateTime(cursor.year, cursor.month + 1, 1);
    }
    return (byCategory: byCategory, saving: saving, invest: invest);
  }

  @override
  Future<EnvelopeDetail> getEnvelopeDetail(
    int year,
    int month, {
    int? categoryId,
    String? envelope,
  }) async {
    final yearMonth = monthOf(DateTime(year, month));
    // 이 봉투에서 나간 거래인지 (홈 사용액과 같은 규칙)
    bool fromThis(TransactionRow t) {
      if (categoryId != null) return t.budgetCategoryId == categoryId;
      final isAuto = t.sourceTransactionId != null;
      return t.fundSource == envelope || (isAuto && t.type == envelope);
    }

    final rows = await _budgetRows((m) => m == yearMonth);
    final transactions = await _transactions.getByIds([
      for (final t in rows)
        if (fromThis(t)) t.id,
    ]);

    // 이 봉투를 채운 자산 내역 (예산 반영 달 기준) + 자산 이름
    final query =
        _db.select(_db.assetEntries).join([
          innerJoin(_db.assets, _db.assets.id.equalsExp(_db.assetEntries.assetId)),
        ])..where(
          categoryId != null
              ? _db.assetEntries.fillCategoryId.equals(categoryId)
              : _db.assetEntries.fillEnvelope.equals(envelope ?? ''),
        );
    final fills = [
      for (final row in await query.get())
        if (budgetMonthOf(
              row.readTable(_db.assetEntries).date,
              row.readTable(_db.assetEntries).createdAt,
            ) ==
            yearMonth)
          EnvelopeFill(
            date: row.readTable(_db.assetEntries).date,
            amount: -row.readTable(_db.assetEntries).amount,
            assetName: row.readTable(_db.assets).name,
            memo: row.readTable(_db.assetEntries).memo,
          ),
    ]..sort((a, b) => b.date.compareTo(a.date));

    return EnvelopeDetail(transactions: transactions, fills: fills);
  }

  // 예산 반영 달이 include를 만족하는 거래 행 (사용액 계산용)
  // - 거래가 많지 않아 전체를 읽고 Dart에서 고름 (반영 달 = 날짜의 달과 입력한 달 중 이른 달)
  Future<List<TransactionRow>> _budgetRows(
    bool Function(String budgetMonth) include,
  ) async {
    final rows = await _db.select(_db.transactions).get();
    return rows.where((t) => include(budgetMonthOf(t.date, t.createdAt))).toList();
  }

  // 거래들의 카테고리·봉투 사용액
  // - 카테고리: 그 카테고리를 출처로 한 거래 합 (자동 거래는 출처가 없어서 자연히 제외)
  // - 봉투: 봉투를 출처로 한 거래 + 예전 자동 저축·투자
  static ({Map<int, int> byCategory, int saving, int invest}) _usage(
    List<TransactionRow> rows,
  ) {
    final byCategory = <int, int>{};
    var saving = 0, invest = 0;
    for (final t in rows) {
      final categoryId = t.budgetCategoryId;
      if (categoryId != null) {
        byCategory[categoryId] = (byCategory[categoryId] ?? 0) + t.amount;
      }
      final isAuto = t.sourceTransactionId != null;
      if (t.fundSource == LocalTransactionRepository.saving ||
          (isAuto && t.type == LocalTransactionRepository.saving)) {
        saving += t.amount;
      }
      if (t.fundSource == LocalTransactionRepository.invest ||
          (isAuto && t.type == LocalTransactionRepository.invest)) {
        invest += t.amount;
      }
    }
    return (byCategory: byCategory, saving: saving, invest: invest);
  }

  // 자산에서 꺼내 예산을 채운 돈 합 (예산 반영 달이 include를 만족하는 것만)
  Future<({Map<int, int> byCategory, int saving, int invest})> _fills(
    bool Function(String budgetMonth) include,
  ) async {
    final rows = await (_db.select(
      _db.assetEntries,
    )..where((e) => e.fillCategoryId.isNotNull() | e.fillEnvelope.isNotNull())).get();
    final byCategory = <int, int>{};
    var saving = 0, invest = 0;
    for (final e in rows.where((e) => include(budgetMonthOf(e.date, e.createdAt)))) {
      final amount = -e.amount; // 자산에서는 − 로 저장되어 있으므로 예산에는 + 로
      final categoryId = e.fillCategoryId;
      if (categoryId != null) {
        byCategory[categoryId] = (byCategory[categoryId] ?? 0) + amount;
      }
      if (e.fillEnvelope == LocalTransactionRepository.saving) saving += amount;
      if (e.fillEnvelope == LocalTransactionRepository.invest) invest += amount;
    }
    return (byCategory: byCategory, saving: saving, invest: invest);
  }

  // 하루 추천 금액, 오늘 추천, 오늘 남은 돈
  // - 오늘 아침 잔액 = 활성 includeInDaily 카테고리 잔액 합 + 오늘 쓴 돈 (오늘 지출 전으로 되돌린 값)
  // - 오늘 추천 = 오늘 아침 잔액 ÷ 남은 일수(오늘 포함). 오늘 지출을 넣어도 그날은 그대로
  // - 오늘 남은 돈 = 오늘 추천 - 오늘 쓴 돈 (음수면 초과)
  // - 하루 추천 금액(내일부터) = (오늘 아침 잔액 - max(오늘 추천, 오늘 쓴 돈)) ÷ (남은 일수 - 1)
  //   · 오늘 추천 안에서 쓰면 그대로, 넘게 써서 마이너스가 되면 넘은 만큼 남은 날에 나눠 줄어듦
  //   · 이달 마지막 날이면 내일이 없으므로 null
  // - 다음 달 이후: 그 달 전체 잔액 ÷ 그 달 일수 (오늘 값은 없음)
  // - 비율이 없거나 지난달이면 null, 잔액이 0 이하면 0
  ({int? perDay, int? todayBudget, int? todaySpent, int? todayRemaining})? _daily(
    int year,
    int month,
    String? applyFrom,
    List<CategorySummary> summaries,
    List<TransactionModel> transactions,
  ) {
    if (applyFrom == null) return null;

    final now = DateTime.now();
    final target = year * 12 + month; // 월을 숫자 하나로 바꿔서 비교
    final thisMonth = now.year * 12 + now.month;
    if (target < thisMonth) return null;

    final daysInMonth = DateTime(year, month + 1, 0).day; // 다음 달 0일 = 이번 달 말일
    final dailyCategories = summaries.where((s) => s.includeInDaily && !s.deleted);
    final remaining = dailyCategories.fold(0, (sum, s) => sum + s.remaining);
    int perDayOf(int amount, int days) => amount <= 0 ? 0 : (amount / days).round();

    // 다음 달 이후: 오늘이 없으므로 그 달 전체 기준
    if (target > thisMonth) {
      return (
        perDay: perDayOf(remaining, daysInMonth),
        todayBudget: null,
        todaySpent: null,
        todayRemaining: null,
      );
    }

    // 이번 달
    final remainingDays = daysInMonth - now.day + 1; // 오늘 포함
    final dailyIds = dailyCategories.map((s) => s.categoryId).toSet();
    final today = DateTime(now.year, now.month, now.day);
    final todaySpent = transactions
        .where((t) => t.date == today && dailyIds.contains(t.budgetCategoryId))
        .fold(0, (sum, t) => sum + t.amount);

    final startOfDay = remaining + todaySpent; // 오늘 아침 기준 잔액
    final todayBudget = perDayOf(startOfDay, remainingDays);
    final usedToday = todaySpent > todayBudget
        ? todaySpent
        : todayBudget; // 넘게 썼으면 실제로 쓴 만큼
    final perDay = remainingDays > 1
        ? perDayOf(startOfDay - usedToday, remainingDays - 1)
        : null;

    return (
      perDay: perDay,
      todayBudget: todayBudget,
      todaySpent: todaySpent,
      todayRemaining: todayBudget - todaySpent,
    );
  }
}
